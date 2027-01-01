# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Advance do
  @moduledoc """
  The body of a run's `:advance` job: `MishkaAutomation.Engine.Advance.run/3` moves the run as far
  as it can go, before any transaction, then this action writes where it stopped. That write and
  all that follows from it are one transaction, so a server killed at any moment leaves either the
  whole end or a job that writes it again. Nothing in it leaves the database: no step, no plugin
  and no message; the notifiers tell after the commit. It locks the run, then a child run it waits for
  (ADR 0084). When the run opened a group, its ready branches' jobs are
  queued with it, so a branch that ends at once finds its run waiting; a job that yielded
  (`MishkaAutomation.Engine.Limits`) or hopped to the other lane (`MishkaAutomation.Engine.Lane`) queues its successor the same way, and one whose
  server stops is put back (`MishkaAutomation.Engine.Restart`). A run
  that ended here, or now waits, emits `:run_ended` (`MishkaAutomation.Engine.Signals`): a waiting
  run holds no place in its site's "Runs at once", so a held run of the site may start.

  That write lets a run alone that ended while the job worked (a person stopped it): the job is then
  cancelled quietly, and nothing after it happens. The journal's last line is written with the
  run's end, so it never says an end that lost, no run ends without it, and both are told after the
  commit.

  A job whose site already runs its "steps at once" (or its "model calls at once") walks nothing and snoozes
  (`MishkaAutomation.Engine.Door`); a sandbox run is never held back.

  A live run that ended and had a check queues one job more, `:teach`, which reads what was repaired once the run is
  over (`MishkaAutomation.Learning.RunRepairs`). Nothing of the run waits for it.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.{Advance, Door, Lane, Lines, Restart}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Ash.Changeset.before_transaction(fn changeset ->
      case room(changeset) do
        :ok -> advance(changeset, context)
        {:error, snooze} -> Ash.Changeset.add_error(changeset, snooze)
      end
    end)
    |> Ash.Changeset.after_action(fn changeset, run ->
      MishkaAutomation.Resources.Changes.EnqueueBranch.enqueue(
        changeset.context[:branches] || [],
        context.actor
      )

      if lane = changeset.context[:yield],
        do:
          MishkaAutomation.Resources.Changes.EnqueueAdvance.enqueue(run, context.actor,
            successor: true,
            lane: lane
          )

      if changeset.context[:teach], do: AshOban.run_trigger(run, :teach, tenant: run.site_id)

      :ok = told(run)
      with {:ok, run} <- ended(changeset, run), do: parked(run)
    end)
  end

  defp room(%{data: run, context: context}) do
    Door.enter(
      %{site_id: run.site_id, run_id: run.id, branch_id: nil, sandbox: run.sandbox},
      Lane.queue(context)
    )
  end

  defp advance(%{data: run} = changeset, context) do
    opts = [actor: context.actor, tenant: run.site_id, context: %{private: %{ash_oban?: true}}]

    changeset.context
    |> Restart.run(&Advance.server_stopped(run.id, nil, &1, opts), fn ->
      Advance.run(run, context.actor, Lane.queue(changeset.context))
    end)
    |> stopped_at(changeset)
  end

  defp stopped_at({:error, snooze}, changeset), do: Ash.Changeset.add_error(changeset, snooze)

  defp stopped_at({:ok, attributes}, changeset) do
    {branches, attributes} = Map.pop(attributes, :branches, [])
    {yield, attributes} = Map.pop(attributes, :yield)
    {teach, attributes} = Map.pop(attributes, :teach, false)

    changeset
    |> Ash.Changeset.put_context(:branches, branches)
    |> Ash.Changeset.put_context(:yield, yield)
    |> Ash.Changeset.put_context(:teach, teach)
    |> Ash.Changeset.force_change_attributes(attributes)
  end

  defp told(%{state: :cancelled} = run), do: Lines.run_stopped(run, run.error)

  defp told(%{state: state} = run) when state in [:succeeded, :failed],
    do: Lines.run_ended(run, run.error, run.warned)

  defp told(_run), do: :ok

  defp ended(changeset, %{state: state} = run)
       when state in [:waiting, :succeeded, :failed, :cancelled] do
    with :ok <-
           Ash.Signals.emit(changeset, MishkaAutomation.Engine.Signals, :run_ended, %{
             run_id: run.id,
             workflow_id: run.workflow_id
           }),
         do: {:ok, run}
  end

  defp ended(_changeset, run), do: {:ok, run}

  # A child run of a "Run another workflow" step may have ended while this job still walked; its
  # end found no parked run to wake, so the run has itself woken as it parks
  # (`MishkaAutomation.Engine.Subflow.wake_ended/3`).
  defp parked(%{state: :waiting} = run) do
    :ok = MishkaAutomation.Engine.Subflow.wake_ended(run.site_id, run.id, nil)
    {:ok, run}
  end

  defp parked(run), do: {:ok, run}
end
