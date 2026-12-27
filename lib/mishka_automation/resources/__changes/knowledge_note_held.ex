# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteHeld do
  @moduledoc """
  Keeps a held `MishkaAutomation.KnowledgeNote` and its open
  `MishkaAutomation.KnowledgeShareRequest` together, on every create and update of the resource and
  in the action's own transaction, so no way in leaves a note that waits with nobody told:

    * a note that waits for a person (`:needs_approval`) once the action is written has an open
      request: the one the action asks for (`share_asked` in its context: a lesson, a note kept
      narrow), else one for the place the note is in, with its `held_reason`;
    * a held note that is one person's own opens none: nobody decides about it but its owner, who
      is told once unless they held it by their own hand (`KnowledgeNoteSave.open_for/3`);
    * a held note that went to another place asks for that place: its old request ends;
    * a held note its owner or a person who may share notes lets be found by hand (`:approve`,
      `:keep_mine`, `:place`) has its request ended, as nobody has to decide any more.

  Two actions are left alone. `:reach` is a share request's own answer, which ends or opens that
  request itself. A note its capture holds while it asks "Where does it belong?" (`capture_asks`
  in the context, `MishkaAutomation.Knowledge.Capture`) asks its owner alone: a request there
  would show the title of a text that looks private to people the owner may answer "Only me" to.

  A request a person answered "Keep narrow", or its asker took back, stays ended: the note's page
  then offers the choice again.

  Queries: none for a note that is not held and was not; for a held one, one to see its request
  and the request's own.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.KnowledgeShareRequest
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteSave

  @impl true
  def change(%{action: %{name: :reach}} = changeset, _opts, _context), do: changeset

  def change(changeset, _opts, context),
    do: Changeset.after_action(changeset, &settled(&1, &2, context.actor))

  defp settled(%{context: %{capture_asks: true}}, %{state: :needs_approval} = note, _actor),
    do: {:ok, note}

  defp settled(%{context: %{share_asked: asked}}, note, actor), do: opened(note, asked, actor)

  defp settled(changeset, %{state: :needs_approval} = note, actor) do
    with {:ok, note} <- if(went?(changeset, note), do: close(note), else: {:ok, note}),
         do: opened(note, Map.put(held(note), :seen, seen?(changeset, note, actor)), actor)
  end

  defp settled(%{data: %{state: :needs_approval}} = changeset, %{state: :fresh} = note, _actor) do
    case changeset.action.name in [:keep_mine, :master_keep_mine] do
      true -> close(note)
      false -> close(note, [:held])
    end
  end

  defp settled(_changeset, note, _actor), do: {:ok, note}

  defp seen?(changeset, %{owner_id: owner_id}, %{id: owner_id}),
    do: KnowledgeNoteSave.by_hand?(changeset)

  defp seen?(_changeset, _note, _actor), do: false

  defp went?(%{action_type: :update, data: data}, note),
    do: {data.memory_id, data.scope} != {note.memory_id, note.scope}

  defp went?(_changeset, _note), do: false

  defp held(note),
    do: %{
      origin: :held,
      to_scope: note.scope,
      to_memory_id: note.memory_id,
      why: note.held_reason
    }

  @doc """
  Opens the request of `note`, held in its place (or `asked`), as `actor`, unless it has an open
  one.
  """
  @spec opened(map(), map() | nil, map() | nil) :: {:ok, map()} | {:error, term()}
  def opened(note, asked \\ nil, actor) do
    KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note.id and state == :open)
    |> Ash.exists?(tenant: note.site_id, authorize?: false)
    |> case do
      true -> {:ok, note}
      false -> KnowledgeNoteSave.open_for(note, asked || held(note), actor)
    end
  end

  @doc "Ends the open request of `note` with its card, or only one of `origins`."
  @spec close(map(), [atom()] | nil) :: {:ok, map()} | {:error, term()}
  def close(note, origins \\ nil) do
    KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note.id and state == :open)
    |> then(&if(origins, do: Ash.Query.filter(&1, origin in ^origins), else: &1))
    |> Ash.bulk_update(:close, %{},
      tenant: note.site_id,
      authorize?: false,
      strategy: [:stream],
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> {:ok, note}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
