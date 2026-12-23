# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.EndWork do
  @moduledoc """
  `MishkaAutomation.Run`'s `:end_work` (a run was stopped, `:run_cancelled`, delivered by
  `AshOban.Signals` after commit): the work its steps still do ends where it can.

    * The jobs that run it now, its own `:advance` and those of its branches, are cancelled
      (`Oban.cancel_all_jobs/2`): the queue that runs one, on whichever node, ends its process, and
      with it the step and the request it holds open. An outside service may have got that request
      already; nothing takes it back.
    * A step run still said to be running is stopped (`MishkaAutomation.StepRun :stop`): one
      recorded in the same moment as the stop, which the stop could not see yet, or one of a branch.
    * What its model calls hold of the budgets is given back
      (`MishkaAutomation.Spend.InFlight.release_run/2`), since a call that is ended releases nothing.

  Nothing depends on it to keep the run stopped: what a step brings back is refused by the write
  itself (`MishkaAutomation.Engine.Walk.settle/3`), also when its node is gone or this job is late.

  ## Telemetry

  `[:mishka_cms, :automation_run, :work_ended]` (`ended_event/0`) once done, with `:site_id` and
  `:run_id`; measurement `:jobs`, how many were running.
  """

  use Ash.Resource.Actions.Implementation

  import Ecto.Query, only: [from: 2]

  require Ash.Query

  alias MishkaAutomation.{Branch, StepRun}
  alias MishkaAutomation.Engine.Workers
  alias MishkaAutomation.Spend.InFlight

  @ended [:mishka_cms, :automation_run, :work_ended]

  @doc "The event sent once the work of a stopped run was ended."
  @spec ended_event() :: [atom()]
  def ended_event, do: @ended

  @impl Ash.Resource.Actions.Implementation
  def run(%{arguments: %{signal: %{run_id: run_id}}, tenant: site_id}, _opts, _context)
      when is_binary(run_id) and is_binary(site_id) do
    {:ok, jobs} = run_id |> at_work() |> Oban.cancel_all_jobs()
    :ok = close_step_runs(site_id, run_id)
    :ok = InFlight.release_run(site_id, run_id)
    :telemetry.execute(@ended, %{jobs: jobs}, %{site_id: site_id, run_id: run_id})
  end

  def run(_input, _opts, _context), do: :ok

  # A gate is closed by `:cancel_gate`, which skips its branches.
  defp close_step_runs(site_id, run_id) do
    %Ash.BulkResult{status: :success} =
      StepRun
      |> Ash.Query.filter(run_id == ^run_id and state == :running and branches_total == 0)
      |> Ash.bulk_update(:stop, %{},
        tenant: site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    :ok
  end

  # A job names its record in its arguments. A job of another record of the site is never one of them.
  defp at_work(run_id) do
    branches = from(b in Branch, where: b.run_id == ^run_id, select: fragment("?::text", b.id))

    from(j in Oban.Job,
      where:
        j.state == "executing" and
          ((j.worker == ^inspect(Workers.Advance) and
              fragment("? -> 'primary_key' ->> 'id'", j.args) == ^run_id) or
             (j.worker == ^inspect(Workers.Branch) and
                fragment("? -> 'primary_key' ->> 'id'", j.args) in subquery(branches)))
    )
  end
end
