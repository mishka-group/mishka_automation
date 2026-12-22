# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StillThere do
  @moduledoc """
  Holds every move of a state machine (`MishkaAutomation.Workflow`, `MishkaAutomation.KnowledgeNote`)
  to the states it may start from, in its own `UPDATE`: of two people who archive the workflow they
  both read, the database takes the first, and the second changes nothing, neither its reason nor
  its time. The state machine itself checks only the record as it was read. The states are the
  transitions' own, so no action names them again, and no query is added.

  The second one is refused as a stale record (`Ash.Error.Changes.StaleRecord`), which
  `MishkaAutomation.Workflow.States.message/1` says in a sentence. An action with no transition is
  left as it is.
  """

  use Ash.Resource.Change

  import Ash.Expr

  @impl true
  def change(%{resource: resource, action: %{name: name}} = changeset, _opts, _context) do
    case AshStateMachine.Info.state_machine_transitions(resource, name) do
      [] ->
        changeset

      transitions ->
        state = AshStateMachine.Info.state_machine_state_attribute!(resource)
        from = Enum.flat_map(transitions, &List.wrap(&1.from))
        Ash.Changeset.filter(changeset, expr(^ref(state) in ^from))
    end
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
