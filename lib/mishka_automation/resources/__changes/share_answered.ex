# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ShareAnswered do
  @moduledoc """
  What answering a share card does (#235, `MishkaAutomation.Knowledge.ShareCard`), in the
  answer's own transaction, as the person who answered (who may answer is the card's audience,
  `MishkaAutomation.Decisions.Audience`, and nothing else):

    * approved: the note goes to the place the answer picks (`"to"`, the place asked when none),
      which must be one the request offers, never wider than asked
      (`MishkaAutomation.Knowledge.Share.options/5`; a project of whoever asked is a move to its
      memory), fresh, with its pieces
      (`MishkaAutomation.KnowledgeNote :reach`), so search follows at once; the request keeps the
      place, the note for the log (`"note"`) and when to look at it again (`"again"`: `"never"`,
      `"90"` (the default) or `"365"`; never for a held note of a notebook, kept its owner's);
      A lesson that takes the place of one marks that one old, when it reaches as far (`replaced/3`);
    * rejected, "Keep narrow": the note stays where the request found it (back there when its
      look-again date brought an approved one back), and the request keeps the reason. Of a note
      that is not there any more it closes the card, and its request when one is still open.

  Either way the person who asked hears it in the bell, with the reason of a Keep narrow
  (`automation:knowledge:share_answered`, a switch on Settings, `MishkaAutomation.Hooks.NoticeSettings`),
  and `"knowledge:share:decided"` is told (`MishkaAutomation.Knowledge.Share.decided/2`).

  Asking for changes or answering it as a question is refused. Any other card is left alone.
  Queries: the request, the note, its memory, the site's memory or the one asked when they
  differ, then the note's and the request's updates.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Knowledge.Share
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, KnowledgeShareRequest}
  alias MishkaAutomation.Resources.Changes.{Helpers, KnowledgeShareOpen}
  alias MishkaCmsCore.Notify

  @notice "automation:knowledge:share_answered"

  @doc ~s(The notice the asker hears: `"automation:knowledge:share_answered"`.)
  @spec notice() :: String.t()
  def notice, do: @notice

  @impl true
  def change(%{data: %{purpose: :share}} = changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, wait ->
      decide(wait, context.actor)
    end)
  end

  def change(changeset, _opts, _context), do: changeset

  defp decide(%{answer_kind: kind} = wait, actor) when kind in [:approved, :rejected] do
    case asked(wait) do
      {:ok, request, note} -> decide(kind, wait, request, note, actor)
      {:gone, request} when kind == :rejected -> closed(wait, request)
      {:gone, _request} -> Helpers.refuse_answer(gettext("Its note is not here any more."))
      {:error, error} -> {:error, error}
    end
  end

  defp decide(_wait, _actor),
    do: Helpers.refuse_answer(gettext("A share request is approved or kept narrow."))

  defp decide(kind, wait, request, note, actor) do
    with {:ok, decided} <- answered(kind, request, note, wait.answer || %{}, actor) do
      answer = if kind == :approved, do: :approved, else: :kept_narrow
      tell(decided, note, answer, actor)
      Share.decided(decided, answer)
      {:ok, wait}
    end
  end

  # The open request of the card with its note. A note deleted for good took its request along.
  defp asked(%{id: card_id, site_id: site_id}) do
    KnowledgeShareRequest
    |> Ash.Query.filter(card_id == ^card_id)
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{state: :open} = request} ->
        case Ash.get(KnowledgeNote, request.note_id, tenant: site_id, authorize?: false) do
          {:ok, note} -> {:ok, request, note}
          _gone -> {:gone, request}
        end

      {:ok, nil} ->
        {:gone, nil}

      {:ok, _decided} ->
        Helpers.refuse_answer(gettext("This request was decided already."))

      {:error, error} ->
        {:error, error}
    end
  end

  defp closed(wait, nil), do: {:ok, wait}

  defp closed(wait, request) do
    request
    |> Ash.Changeset.for_update(:close, %{}, tenant: request.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _closed} -> {:ok, wait}
      {:error, error} -> {:error, error}
    end
  end

  defp answered(:approved, request, note, answer, actor) do
    memory = Ash.get!(KnowledgeMemory, note.memory_id, tenant: note.site_id, authorize?: false)
    site_memory_id = KnowledgeShareOpen.site_memory_id(memory, note.site_id)

    case request
         |> Share.options(note, memory, site_memory_id, fn ->
           KnowledgeShareOpen.asker_projects(request, note)
         end)
         |> Share.offered?(answer["to"] || request.to_scope) do
      nil ->
        Helpers.refuse_answer(gettext("It can be shared narrower than asked, never wider."))

      target ->
        to_memory = target_memory(target, memory, note.site_id)

        with {:ok, reached} <- reach(note, Share.reach(note, target, to_memory), actor),
             {:ok, _old} <- replaced(reached, actor) do
          decided(request, actor, %{
            answer: :approved,
            decided_scope: target.scope,
            decided_memory_id: target.memory_id,
            answer_reason: reason(answer),
            look_again_at: look_again_at(target, answer)
          })
        end
    end
  end

  defp answered(:rejected, request, note, answer, actor) do
    with {:ok, _note} <- narrow(request, note, actor) do
      decided(request, actor, %{answer: :kept_narrow, answer_reason: reason(answer)})
    end
  end

  # A note its yes put wider goes back to where the first request found it. One that is somewhere else,
  # where it was all along or a person moved it, stays: a No lets nobody read more.
  defp narrow(request, note, actor) do
    case Share.there?(note, Share.asked(request)) do
      true -> back(note, Share.restore(request.from), actor)
      false -> {:ok, note}
    end
  end

  # A note kept its owner's alone is shared with nobody, so it never ages under a person's eye.
  defp look_again_at(%{scope: :personal}, _answer), do: nil

  defp look_again_at(_target, answer),
    do: Share.look_again_at(answer["again"], DateTime.utc_now())

  defp target_memory(%{memory_id: id}, %{id: id} = memory, _site_id), do: memory

  defp target_memory(%{memory_id: id}, _memory, site_id),
    do: Ash.get!(KnowledgeMemory, id, tenant: site_id, authorize?: false)

  # The lesson it takes the place of is read no more. One that reaches further than this one stays: it is
  # still right elsewhere, and the narrower is told first.
  defp replaced(%{kind: :lesson, replaces_id: id} = note, actor) when is_binary(id) do
    with {:ok, %{kind: :lesson, state: :fresh} = old} <- of(id, note),
         true <- covers?(note.scope, old.scope) do
      old
      |> Ash.Changeset.new()
      |> Ash.Changeset.set_context(%{replaced_by: note.id})
      |> Ash.Changeset.for_update(
        :make_old,
        %{why: plain("default", gettext_noop("Another lesson took its place."), [])},
        actor: actor,
        tenant: note.site_id,
        authorize?: false
      )
      |> Ash.update()
    else
      _stays -> {:ok, nil}
    end
  end

  defp replaced(_note, _actor), do: {:ok, nil}

  defp covers?(scope, scope), do: true
  defp covers?(:site, _narrower), do: true
  defp covers?(:project, old), do: old != :site
  defp covers?(:workflow, old), do: old == :step
  defp covers?(_narrow, _old), do: false

  defp of(id, note), do: Ash.get(KnowledgeNote, id, tenant: note.site_id, authorize?: false)

  @doc """
  Brings back, as `actor`, the lesson that the approval of `note` marked old; nil when it did not, and when a person did
  something with that lesson since.
  """
  @spec unreplaced(map(), map() | nil) :: {:ok, map() | nil} | {:error, term()}
  def unreplaced(%{kind: :lesson, id: by, replaces_id: id} = note, actor) when is_binary(id) do
    with {:ok, %{state: :old, history: history} = old} <- of(id, note),
         %{"replaced_by" => ^by} <- List.last(history) do
      old
      |> Ash.Changeset.for_update(:make_fresh, %{},
        actor: actor,
        tenant: note.site_id,
        authorize?: false
      )
      |> Ash.update()
    else
      _stays -> {:ok, nil}
    end
  end

  def unreplaced(_note, _actor), do: {:ok, nil}

  @doc """
  Puts `note` back at `from` (a request's `from`, restored) when it moved since, as `actor`; a
  note already there is left alone.
  """
  @spec back(map(), map(), map() | nil) :: {:ok, map()} | {:error, term()}
  def back(note, from, actor) do
    here = Map.take(note, Map.keys(from))

    case here == from do
      true -> {:ok, note}
      false -> reach(note, from, actor)
    end
  end

  defp reach(note, place, actor) do
    {state, place} = Map.pop(place, :state)

    note
    |> Ash.Changeset.for_update(:reach, Map.put(place, :state, state || :fresh),
      actor: actor,
      tenant: note.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  defp decided(request, actor, fields) do
    request
    |> Ash.Changeset.for_update(:decide, Map.put(fields, :decided_by_id, actor && actor.id),
      tenant: request.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  defp reason(answer) do
    case answer["note"] do
      note when is_binary(note) and note != "" -> String.slice(note, 0, 300)
      _none -> nil
    end
  end

  # The person who asked hears the answer, unless they answered it themselves.
  defp tell(%{asked_by_id: asker} = request, note, answer, actor)
       when is_binary(asker) do
    case asker == (actor && actor.id) do
      true -> :ok
      false -> deliver(request, note, answer, asker)
    end
  end

  defp tell(_request, _note, _answer, _actor), do: :ok

  defp deliver(request, note, answer, asker) do
    {title, severity, icon} = looks(answer)

    Notify.deliver(
      %{
        type: @notice,
        title: title,
        body: body(answer, request, note),
        icon: icon,
        severity: severity,
        link: MishkaAutomationWeb.Routes.knowledge_note_path(note.id, "sharing"),
        source: "mishka_automation",
        metadata: %{"request_id" => request.id, "note_id" => note.id, "kind" => to_string(answer)}
      },
      user: asker,
      site_id: request.site_id
    )

    :ok
  end

  defp looks(:approved),
    do: {gettext_noop("Your note was shared wider"), :success, "hero-user-group"}

  defp looks(:kept_narrow),
    do: {gettext_noop("Your note was kept narrow"), :info, "hero-lock-closed"}

  defp body(:approved, request, note),
    do:
      plain("default", gettext_noop("\"{$title}\" is {$shared}."),
        title: note.title,
        shared: Share.shared(request.decided_scope)
      )

  defp body(:kept_narrow, request, note) do
    stays = plain("default", gettext_noop("\"{$title}\" stays where it is."), title: note.title)

    case request.answer_reason do
      why when is_binary(why) ->
        stays <> " " <> plain("default", gettext_noop("Why: {$note}"), note: why)

      _none ->
        stays
    end
  end
end
