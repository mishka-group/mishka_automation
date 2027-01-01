# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteLife do
  @moduledoc """
  What a person does to a `MishkaAutomation.KnowledgeNote` besides editing it, on the Note page
  (#234): each one sets the note's state and appends one line to its `history` (what, why, who,
  when), in the note's own action, with no read but a move's one read of the memory it goes to.

    * `step: :old`, "Mark it old": the note turns old with the reason (`old_reason`, `old_at`);
    * `step: :fresh`, "Mark it fresh": an old note is fresh again, its reason cleared; one that
      waited for a person when it was marked old waits again, so nobody gets round their yes. So does a
      lesson that an agent or a run brings back, here and with `:back`: a person had put it away;
    * `step: :archived`, "Archive": the reason goes into the history (the archive itself is the
      destroy's `AshArchival`), and its open share request ends with its card;
    * `step: :back`, "Bring it back": an archived note returns to the state it had: old with its
      reason, waiting with its sentence, else fresh;
    * `step: :mine`, "Only me" (`:keep_mine`): a personal note that waits is found by its owner
      from now on. Nobody else ever finds it, so its owner's own choice is enough; an agent or a
      run acting as them cannot make it;
    * `step: :moved`, "Move": the note goes to `memory_id` with the reason
      (`MishkaAutomation.Knowledge.NoteMove` says where it may go and fits its scope); a wider
      memory opens a share request instead, and the history keeps nothing until its answer moves
      the note (`KnowledgeNoteReach`);
    * `step: :placed`, Capture's "The project" or "This workflow": a captured note leaves its
      capturer's notebook for a project's memory (`MishkaAutomation.Knowledge.NoteMove.placed/2`).

  `MishkaAutomation.Resources.Changes.KnowledgeNoteItem` then puts its pieces in or out of search.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.NoteMove
  alias MishkaAutomation.Resources.Changes.{KnowledgeNoteHeld, KnowledgeNoteSave}

  @impl true
  def change(changeset, opts, context) do
    step = Keyword.fetch!(opts, :step)

    changeset
    |> stepped(step, context.actor)
    |> logged(step, context.actor)
  end

  defp stepped(changeset, :old, _actor) do
    changeset
    |> AshStateMachine.transition_state(:old)
    |> Changeset.force_change_attribute(:old_reason, Changeset.get_argument(changeset, :why))
    |> Changeset.force_change_attribute(:old_at, DateTime.utc_now())
  end

  defp stepped(changeset, :fresh, _actor) do
    state = back_to(%{changeset.data | old_at: nil})

    changeset
    |> AshStateMachine.transition_state(by_whom(changeset, state))
    |> Changeset.force_change_attribute(:old_reason, nil)
    |> Changeset.force_change_attribute(:old_at, nil)
    |> waits(state)
  end

  defp stepped(changeset, :archived, _actor),
    do:
      Changeset.after_action(changeset, fn _changeset, note -> KnowledgeNoteHeld.close(note) end)

  defp stepped(changeset, :back, _actor) do
    state = back_to(changeset.data)

    changeset
    |> Changeset.force_change_attribute(:archived_at, nil)
    |> Changeset.force_change_attribute(:state, by_whom(changeset, state))
    |> waits(state)
  end

  defp stepped(changeset, :mine, actor) do
    note = changeset.data

    case note.scope == :personal and is_map(actor) and note.owner_id == actor.id and
           KnowledgeNoteSave.by_hand?(changeset) do
      true ->
        changeset
        |> AshStateMachine.transition_state(:fresh)
        |> Changeset.force_change_attribute(:held_reason, nil)

      false ->
        Changeset.add_error(changeset,
          field: :state,
          message: gettext("Only its owner, by hand, keeps a note for themselves.")
        )
    end
  end

  defp stepped(changeset, :moved, actor), do: NoteMove.moved(changeset, actor)
  defp stepped(changeset, :placed, actor), do: NoteMove.placed(changeset, actor)

  defp by_whom(%{data: %{kind: :lesson, scope: scope}} = changeset, :fresh)
       when scope != :personal,
       do: if(KnowledgeNoteSave.by_hand?(changeset), do: :fresh, else: :needs_approval)

  defp by_whom(_changeset, state), do: state

  defp waits(changeset, state) do
    case by_whom(changeset, state) do
      ^state ->
        changeset

      :needs_approval ->
        Changeset.force_change_attribute(
          changeset,
          :held_reason,
          gettext("A lesson waits for a person.")
        )
    end
  end

  defp back_to(%{old_at: %DateTime{}}), do: :old
  defp back_to(%{held_reason: reason}) when is_binary(reason), do: :needs_approval
  defp back_to(_note), do: :fresh

  @doc """
  Appends the line of `step`, done by `actor`, to the history of the note of `changeset`. A move's
  carries the memory it left (`from`) and the one it went to (`to`).
  """
  @spec logged(Changeset.t(), atom(), map() | nil) :: Changeset.t()
  def logged(%{valid?: false} = changeset, _step, _actor), do: changeset
  def logged(%{context: %{share_move: true}} = changeset, :moved, _actor), do: changeset

  def logged(changeset, step, actor) do
    line =
      %{
        "what" => Atom.to_string(step),
        "why" => Changeset.get_argument(changeset, :why),
        "replaced_by" => changeset.context[:replaced_by],
        "by_id" => actor && Map.get(actor, :id),
        "at" => DateTime.to_iso8601(DateTime.utc_now())
      }
      |> Map.merge(went(changeset, step))
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    Changeset.force_change_attribute(
      changeset,
      :history,
      (changeset.data.history || []) ++ [line]
    )
  end

  defp went(changeset, step) when step in [:moved, :placed],
    do: %{
      "from" => changeset.data.memory_id,
      "to" => Changeset.get_attribute(changeset, :memory_id)
    }

  defp went(_changeset, _step), do: %{}
end
