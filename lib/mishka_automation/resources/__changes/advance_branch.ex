# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AdvanceBranch do
  @moduledoc """
  The body of a branch's `:advance` job: `MishkaAutomation.Engine.Branches.advance/2` walks its
  cursor. Every move it makes (start, progress, park, finish) is its own guarded action, so this
  one writes nothing itself. A job whose site already runs its "steps at once" (or its "model calls at once")
  walks nothing and snoozes (`MishkaAutomation.Engine.Limits.room/1`), and so does one whose server stops
  (`MishkaAutomation.Engine.Restart`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.{Advance, Branches, Lane, Limits, Restart}

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      branch = changeset.data

      job = %{
        site_id: branch.site_id,
        run_id: branch.run_id,
        branch_id: branch.id,
        lane: changeset.context |> Lane.queue() |> Lane.of_queue()
      }

      with :ok <- Limits.room(job),
           {:ok, _answer} <- advance(changeset, context.actor) do
        changeset
      else
        {:error, snooze} -> Ash.Changeset.add_error(changeset, snooze)
      end
    end)
  end

  defp advance(%{data: branch} = changeset, actor) do
    opts = [actor: actor, tenant: branch.site_id, context: %{private: %{ash_oban?: true}}]

    Restart.run(
      changeset.context,
      &Advance.server_stopped(branch.run_id, branch.id, &1, opts),
      fn -> Branches.advance(branch, actor, Lane.queue(changeset.context)) end
    )
  end
end
