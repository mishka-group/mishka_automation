# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.States do
  @moduledoc """
  What a person reads when a workflow's state refuses an action.

  Which action may move a workflow from which state to which is `MishkaAutomation.Workflow`'s
  `state_machine` (AshStateMachine): `draft`, `active`, `paused` and `archived`, and the
  transitions of publishing, pausing, resuming, archiving and bringing back, each with its master
  action. A refused move is an `AshStateMachine.Errors.NoMatchingTransition`, whose own message
  is for a developer; `message/1` says it as a sentence ("It is a draft, so it can't be paused.",
  or "It is archived already. Nothing was changed."), says a move another person made at the same
  moment (`Ash.Error.Changes.StaleRecord`) as one too, and hands every other error to
  mishka_gervaz's plain sentence.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.StaleRecord
  alias AshStateMachine.Errors.NoMatchingTransition

  @doc "The sentence a person reads for `error`, an action's refusal on a workflow."
  @spec message(term()) :: String.t()
  def message(%{errors: errors} = error) when is_list(errors) do
    case Enum.find(errors, &(is_struct(&1, NoMatchingTransition) or is_struct(&1, StaleRecord))) do
      nil -> MishkaGervaz.Errors.extract_error_message(error, MishkaAutomation.Workflow)
      refused -> message(refused)
    end
  end

  def message(%StaleRecord{}),
    do: gettext("It was changed somewhere else at the same moment, so nothing was done here.")

  def message(%NoMatchingTransition{old_state: state, action: action}) do
    if only_to?(action, state),
      do: gettext("It is {$state} already. Nothing was changed.", state: state_word(state)),
      else:
        gettext("It is {$state}, so it can't be {$done}.{$then}",
          state: state_word(state),
          done: done_word(action),
          then: then(state)
        )
  end

  def message(error),
    do: MishkaGervaz.Errors.extract_error_message(error, MishkaAutomation.Workflow)

  # Whether `state` is the one place `action` moves to: archive, pause and resume, not publish,
  # which keeps the state it finds.
  defp only_to?(action, state) do
    MishkaAutomation.Workflow
    |> AshStateMachine.Info.state_machine_transitions(action)
    |> Enum.any?(&(List.wrap(&1.to) == [state]))
  end

  defp state_word(:draft), do: gettext("a draft")
  defp state_word(:active), do: gettext("live")
  defp state_word(:paused), do: gettext("paused")
  defp state_word(:archived), do: gettext("archived")
  defp state_word(state), do: to_string(state)

  defp done_word(action) when is_atom(action), do: action |> to_string() |> done_word()
  defp done_word("master_" <> action), do: done_word(action)
  defp done_word("pause"), do: gettext("paused")
  defp done_word("resume"), do: gettext("resumed")
  defp done_word("archive"), do: gettext("archived")
  defp done_word("unarchive"), do: gettext("brought back")
  defp done_word("restore"), do: gettext("restored")
  defp done_word(_publish), do: gettext("published")

  defp then(:archived), do: " " <> gettext("Bring it back first.")
  defp then(_state), do: ""
end
