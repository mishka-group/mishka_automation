# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutTriggerStart do
  @moduledoc """
  A run a trigger starts (`MishkaAutomation.Resources.Actions.Fire`) says what started it: the trigger's
  type's `started_by`, the trigger's title and the key of the start it fires (`start_key`, the
  row's own; none for a row added on the Triggers tab, which starts the main line), which
  `MishkaAutomation.start_run` is handed in its `automation_trigger` context. It runs after the action's own changes, so it wins over `:start`'s
  "a person", and before the checks before a start, which then treat it as a trigger's start. A
  fire over the workflow's `max_parallel_runs` or the site's runs at once (`hold: :workflow` or
  `hold: :site`, `MishkaAutomation.Resources.Actions.Fire.hold/1`) makes the run `held`, keeping
  which limit held it in `held_for`. A run a "Send a signal" step started keeps its place in that
  chain of signals (`signal_depth`, `MishkaAutomation.StepType.Signal`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context[:automation_trigger] do
      %{started_by: kind, label: label} = given when is_atom(kind) ->
        Changeset.force_change_attributes(changeset, %{
          started_by_kind: kind,
          started_by_label: label && String.slice(label, 0, 120),
          start_key: given[:start_key] || MishkaAutomation.Workflow.Trigger.main_key(),
          state: state(given),
          held_for: given[:hold],
          signal_depth: given[:signal_depth] || 0
        })

      _by_hand ->
        changeset
    end
  end

  defp state(%{hold: hold}) when hold in [:workflow, :site], do: :held
  defp state(_given), do: :queued
end
