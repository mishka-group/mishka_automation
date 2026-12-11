# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AdvanceBranch do
  @moduledoc """
  The body of a branch's `:advance` job: `MishkaAutomation.Engine.Branches.advance/2` walks its
  cursor. Every move it makes (start, progress, park, finish) is its own guarded action, so this
  one writes nothing itself. A job whose site already runs its "steps at once" walks nothing and
  snoozes (`MishkaAutomation.Engine.Limits.steps_room/1`).
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      branch = changeset.data
      job = %{site_id: branch.site_id, run_id: branch.run_id, branch_id: branch.id}

      case MishkaAutomation.Engine.Limits.steps_room(job) do
        :ok ->
          _answer = MishkaAutomation.Engine.Branches.advance(branch, context.actor)
          changeset

        {:error, snooze} ->
          Ash.Changeset.add_error(changeset, snooze)
      end
    end)
  end
end
