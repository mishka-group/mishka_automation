# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartWaiting do
  @moduledoc """
  The job of a workflow whose starts wait for their minute (`MishkaAutomation.Workflow
  :start_waiting`, `MishkaAutomation.Triggers.Waiting`): it ends the starts that waited too long,
  says what was turned away, and lets begin what the minute allows, oldest first
  (`MishkaAutomation.Resources.Actions.ReleaseHeld`), which queues this job again while more wait.
  The events its triggers gathered meanwhile go on too (`MishkaAutomation.Triggers.Gather.wake/2`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Resources.Actions.ReleaseHeld
  alias MishkaAutomation.Triggers.{Gather, Waiting}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn %{data: workflow} = changeset ->
      :ok = Waiting.settle(workflow.id, workflow.site_id)
      :ok = Gather.wake(workflow.site_id, workflow.id)

      case ReleaseHeld.release(workflow.site_id, net?: true) do
        :ok -> changeset
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
