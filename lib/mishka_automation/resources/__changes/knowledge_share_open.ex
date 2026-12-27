# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeShareOpen do
  @moduledoc """
  Opens a `MishkaAutomation.KnowledgeShareRequest`, in its own transaction or the note's:

    * on `:ask` (`:master_ask`), the Note page's "Ask to share it wider": reads the note as the
      person (its own policy decides they may see it), keeps where it is now (`from`), and takes
      only a place wider than that which the note can reach
      (`MishkaAutomation.Knowledge.Share.targets/3`); a person picked to decide must be of the
      note's site and may share notes. Asking lets the people who decide read the note, so one that
      is the person's own is asked by their own hand, on its page, and by no agent or run
      (`owner_asked`);
    * on `:open_for`, the note's own (kept narrow, held, a capture for the whole site, a move):
      given its place by the caller, with the note in the context (`note`), so it reads nothing;
    * then, either way, opens its decision card (`MishkaAutomation.Knowledge.ShareCard`) and tells
      `"knowledge:share:asked"` (`MishkaAutomation.Knowledge.Share.asked/2`).

  A note with an open request refuses another ("It already asks to be shared."), but one its
  owner had not asked for by hand, which nobody else reads: their own ask closes it. Queries on
  `:ask`: the note, its memory, the site's memory and the person picked, then the card.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{Share, ShareCard}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, KnowledgeShareRequest}
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteSave
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.force_change_attribute(:id, Ash.UUIDv7.generate())
    |> Changeset.before_action(&opened(&1, context.actor))
    |> Changeset.after_action(fn _changeset, request ->
      Share.opened(request)
      {:ok, request}
    end)
  end

  defp opened(%{action: %{name: :open_for}} = changeset, _actor),
    do: changeset |> one_open() |> card(changeset.context[:note])

  defp opened(changeset, actor) do
    tenant = changeset.tenant || Changeset.get_attribute(changeset, :site_id)
    note_id = Changeset.get_attribute(changeset, :note_id)

    with {:ok, note} <- note(note_id, actor, tenant),
         :ok <- by_owner(changeset, note, actor),
         {:ok, memory} <- memory(note, tenant),
         {:ok, target} <- target(changeset, note, memory, tenant),
         :ok <- decider(changeset, tenant) do
      changeset
      |> Changeset.force_change_attributes(%{
        from: Share.place(note),
        to_memory_id: target.memory_id,
        asked_by_id: actor && Map.get(actor, :id),
        asked_through: :person,
        owner_asked: Share.own?(note)
      })
      |> unasked_closed(note)
      |> one_open()
      |> card(note)
    else
      {:error, field, message} -> Changeset.add_error(changeset, field: field, message: message)
    end
  end

  defp note(nil, _actor, _tenant), do: {:error, :note_id, gettext("Pick a note.")}

  defp note(note_id, actor, tenant) do
    KnowledgeNote
    |> Ash.Query.filter(id == ^note_id)
    |> Ash.read_one(actor: actor, tenant: tenant)
    |> case do
      {:ok, %KnowledgeNote{state: state} = note} when state in [:fresh, :needs_approval] ->
        {:ok, note}

      {:ok, %KnowledgeNote{}} ->
        {:error, :note_id, gettext("Only a fresh note asks to be shared wider.")}

      _none ->
        {:error, :note_id, gettext("This note is not here.")}
    end
  end

  defp by_owner(changeset, %{owner_id: owner_id} = note, actor) do
    case Share.own?(note) do
      false ->
        :ok

      true ->
        if match?(%{id: ^owner_id}, actor) and KnowledgeNoteSave.by_hand?(changeset),
          do: :ok,
          else:
            {:error, :note_id,
             gettext(
               "This note is one person's own. Only they ask to share it, by hand on its page: the people who decide will read it."
             )}
    end
  end

  # The owner's own ask takes the place of a request that waited for it.
  defp unasked_closed(changeset, %{id: note_id} = note) do
    case Share.own?(note) do
      false ->
        changeset

      true ->
        KnowledgeShareRequest
        |> Ash.Query.filter(note_id == ^note_id and state == :open and owner_asked == false)
        |> Ash.bulk_update!(:close, %{},
          tenant: note.site_id,
          authorize?: false,
          strategy: [:stream],
          return_errors?: true
        )

        changeset
    end
  end

  defp memory(note, tenant) do
    case Ash.get(KnowledgeMemory, note.memory_id, tenant: tenant, authorize?: false) do
      {:ok, memory} -> {:ok, memory}
      _gone -> {:error, :note_id, gettext("This note is not here.")}
    end
  end

  defp target(changeset, note, memory, tenant) do
    scope = Changeset.get_attribute(changeset, :to_scope)

    note
    |> Share.targets(memory, site_memory_id(memory, tenant))
    |> Share.offered?(scope)
    |> case do
      nil when scope == nil ->
        {:error, :to_scope, gettext("Pick how far it reaches.")}

      nil ->
        {:error, :to_scope,
         gettext("It can ask only for a place wider than where it is, which it can reach.")}

      target ->
        {:ok, target}
    end
  end

  @doc "The site's own memory, for \"The whole site\" from a memory that is not shared."
  @spec site_memory_id(map(), String.t()) :: String.t() | nil
  def site_memory_id(%{kind: :shared, id: id}, _tenant), do: id

  def site_memory_id(_memory, tenant) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :site)
    |> Ash.Query.select([:id])
    |> Ash.read_one(tenant: tenant, authorize?: false)
    |> case do
      {:ok, %{id: id}} -> id
      _none -> nil
    end
  end

  @doc """
  The memories of the projects whoever asked `request` (else the note's owner) belongs to, on the
  note's site, by name: the narrower places a request for the whole site also offers
  (`MishkaAutomation.Knowledge.Share.options/5`). One read; none when nobody asked.
  """
  @spec asker_projects(map(), map()) :: [map()]
  def asker_projects(request, note) do
    case Map.get(request, :asked_by_id) || Map.get(note, :owner_id) do
      nil ->
        []

      person ->
        KnowledgeMemory
        |> Ash.Query.filter(origin == :project and exists(project.members, user_id == ^person))
        |> Ash.Query.select([:id, :name, :project_id])
        |> Ash.Query.sort(name: :asc, id: :asc)
        |> Ash.read!(tenant: note.site_id, authorize?: false)
    end
  end

  defp decider(changeset, tenant) do
    case Changeset.get_attribute(changeset, :decider_id) do
      nil ->
        :ok

      id ->
        MishkaCmsCore.Accounts.User
        |> Ash.Query.filter(id == ^id and (site_id == ^tenant or is_nil(site_id)))
        |> Ash.read_one(authorize?: false, tenant: nil)
        |> decider_may_share()
    end
  end

  defp decider_may_share({:ok, %{} = user}) do
    if user |> AccessPermissions.with_permissions() |> Share.may_share?(),
      do: :ok,
      else: {:error, :decider_id, gettext("This person may not share notes.")}
  end

  defp decider_may_share(_none), do: {:error, :decider_id, gettext("Pick a person of this site.")}

  defp one_open(changeset) do
    note_id = Changeset.get_attribute(changeset, :note_id)

    KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note_id and state == :open)
    |> Ash.exists?(tenant: changeset.tenant, authorize?: false)
    |> case do
      true ->
        Changeset.add_error(changeset,
          field: :note_id,
          message: gettext("It already asks to be shared.")
        )

      false ->
        changeset
    end
  end

  defp card(%{valid?: false} = changeset, _note), do: changeset

  defp card(changeset, nil) do
    note_id = Changeset.get_attribute(changeset, :note_id)

    case Ash.get(KnowledgeNote, note_id,
           action: :engine_read,
           tenant: changeset.tenant,
           authorize?: false
         ) do
      {:ok, note} ->
        card(changeset, note)

      _gone ->
        Changeset.add_error(changeset,
          field: :note_id,
          message: gettext("This note is not here.")
        )
    end
  end

  defp card(changeset, note) do
    request = %{
      id: Changeset.get_attribute(changeset, :id),
      to_scope: Changeset.get_attribute(changeset, :to_scope),
      decider_id: Changeset.get_attribute(changeset, :decider_id),
      why: Changeset.get_attribute(changeset, :why)
    }

    case ShareCard.open(request, note) do
      {:ok, card} -> Changeset.force_change_attribute(changeset, :card_id, card.id)
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end
end
