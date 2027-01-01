# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeShareUndo do
  @moduledoc """
  The steps of a `MishkaAutomation.KnowledgeShareRequest` after it opened, each in its own
  transaction:

    * `step: :take_back`, "Take it back": an open request ends `taken_back` and its card closes;
      the note stays where it is;
    * `step: :close`, the same when its note was archived;
    * `step: :undo`, Undo of the newest answer about a note, for the person who gave it and for
      `undo_seconds/0` after (an answer the note was asked about again since stays as it is,
      `asked_since` of the request): an approved note goes back where the request found it
      (`MishkaAutomation.Resources.Changes.ShareAnswered.back/3`), unless a person moved it since, and the
      lesson it took the place of is read again, so an
      Undo lets nobody read more than now, and the request and its card
      are open again (`MishkaAutomation.Knowledge.ShareCard.reopen/2`), so Decisions no longer
      lists the answer, as a level card's Undo leaves it; a card no longer there gets a new one;
    * `step: :again`, its look-again date came: an approved request is open again with a new
      card, asking for the place it was shared with; the note stays shared until a person keeps
      it narrow.

  Each tells `"knowledge:share:decided"` (`:taken_back`, `:undone`) or `"knowledge:share:asked"`
  (`:again`), `MishkaAutomation.Knowledge.Share`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{Share, ShareCard}
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Resources.Changes.ShareAnswered

  @undo_seconds 600
  @decided [
    :decided_scope,
    :decided_memory_id,
    :decided_by_id,
    :decided_at,
    :answer_reason,
    :look_again_at
  ]

  @doc "How long after an answer its person may take it back: ten minutes."
  @spec undo_seconds() :: pos_integer()
  def undo_seconds, do: @undo_seconds

  @doc """
  Whether `actor` may still take back the answer of `request`, read with its `asked_since`: their
  own, the newest about its note, and for `undo_seconds/0`.
  """
  @spec undoable?(map(), map() | nil) :: boolean()
  def undoable?(%{asked_since: false} = request, %{} = actor),
    do: refusal(request, actor, DateTime.utc_now()) == nil

  def undoable?(_request, _actor), do: false

  @impl true
  def change(changeset, opts, context) do
    step = Keyword.fetch!(opts, :step)
    stepped(changeset, step, context.actor)
  end

  defp stepped(changeset, step, _actor) when step in [:take_back, :close] do
    changeset
    |> AshStateMachine.transition_state(:taken_back)
    |> Changeset.after_action(fn _changeset, request ->
      ShareCard.close(request.card_id, request.site_id)
      Share.decided(request, :taken_back)
      {:ok, request}
    end)
  end

  defp stepped(changeset, :undo, actor) do
    request =
      Ash.load!(changeset.data, :asked_since, tenant: changeset.data.site_id, authorize?: false)

    case refusal(request, actor, DateTime.utc_now()) do
      nil ->
        changeset
        |> AshStateMachine.transition_state(:open)
        |> cleared()
        |> Changeset.before_action(&undone(&1, request, actor))
        |> Changeset.after_action(fn _changeset, request ->
          Share.decided(request, :undone)
          {:ok, request}
        end)

      message ->
        Changeset.add_error(changeset, field: :state, message: message)
    end
  end

  defp stepped(changeset, :again, _actor) do
    request = changeset.data

    changeset
    |> AshStateMachine.transition_state(:open)
    |> Changeset.force_change_attributes(%{
      again: request.again + 1,
      to_scope: request.decided_scope || request.to_scope,
      to_memory_id: request.decided_memory_id || request.to_memory_id
    })
    |> cleared()
    |> Changeset.before_action(&recarded(&1, request))
    |> Changeset.after_action(fn _changeset, request ->
      Share.opened(request, :again)
      {:ok, request}
    end)
  end

  defp cleared(changeset),
    do: Changeset.force_change_attributes(changeset, Map.new(@decided, &{&1, nil}))

  defp refusal(%{decided_at: nil}, _actor, _now),
    do: gettext("This request has no answer to take back.")

  defp refusal(%{decided_by_id: by}, %{id: id}, _now) when by != id,
    do: gettext("Only the person who answered it takes the answer back.")

  defp refusal(%{asked_since: true}, _actor, _now),
    do: gettext("This note was asked about again since, so this answer stays.")

  defp refusal(%{decided_at: at}, _actor, now) do
    case DateTime.diff(now, at, :second) > @undo_seconds do
      true -> gettext("It is too late to take this answer back. Ask again instead.")
      false -> nil
    end
  end

  defp undone(changeset, %{state: :approved} = request, actor) do
    given = %{scope: request.decided_scope, memory_id: request.decided_memory_id}

    with {:ok, note} <- note(request),
         {:there, true} <- {:there, Share.there?(note, given)},
         {:ok, _back} <- ShareAnswered.back(note, Share.restore(request.from), actor),
         {:ok, _old} <- ShareAnswered.unreplaced(note, actor) do
      reopened(changeset, request, note)
    else
      {:there, false} ->
        Changeset.add_error(changeset,
          field: :state,
          message: gettext("This note was moved since, so nothing was undone.")
        )

      _failed ->
        Changeset.add_error(changeset,
          field: :state,
          message: gettext("Its note is not here any more.")
        )
    end
  end

  defp undone(changeset, request, _actor) do
    case note(request) do
      {:ok, note} ->
        reopened(changeset, request, note)

      _gone ->
        Changeset.add_error(changeset,
          field: :state,
          message: gettext("Its note is not here any more.")
        )
    end
  end

  # The answered card waits again; a card no longer there gets a new one.
  defp reopened(changeset, request, note) do
    case ShareCard.reopen(request.card_id, request.site_id) do
      {:ok, _card} -> changeset
      :error -> recarded(changeset, request, note)
    end
  end

  defp recarded(changeset, request) do
    case note(request) do
      {:ok, note} ->
        recarded(changeset, request, note)

      _gone ->
        Changeset.add_error(changeset,
          field: :state,
          message: gettext("Its note is not here any more.")
        )
    end
  end

  defp recarded(changeset, request, note) do
    asked = %{
      id: request.id,
      to_scope: Changeset.get_attribute(changeset, :to_scope),
      decider_id: request.decider_id,
      why: request.why
    }

    case ShareCard.open(asked, note) do
      {:ok, card} -> Changeset.force_change_attribute(changeset, :card_id, card.id)
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  defp note(request),
    do: Ash.get(KnowledgeNote, request.note_id, tenant: request.site_id, authorize?: false)
end
