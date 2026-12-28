# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bulk.Walk do
  @moduledoc """
  The job of a bulk work (`MishkaAutomation.BulkWork`, #143): one workflow after the other, until
  none waits, the work is stopped, or the job has worked for its slice (`engine.slice_seconds`) and
  hands the work to the next one.

  ## One row

  The person who asked is read again, with the permissions they hold now. Then, in one transaction:
  the work counts the row, which holds the work and does nothing once it is stopped; the row is
  marked `done`, which does nothing when it is not waiting any more; and the action runs as that
  person. Whatever refuses it takes the whole row back, and a second transaction marks it `left` with
  the refusal's sentence. One that was live and that an Undo can't bring back live is brought back
  paused, with that sentence. So a server that stops anywhere leaves the row either done and counted, or
  waiting.

  A row that breaks the job itself is tried three times, then left out, so the rest goes on.

  Per row: the person and their permissions, the work, the row, and what the action itself reads and
  writes.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Error.Changes.{InvalidChanges, StaleRecord}
  alias MishkaAutomation.{Bulk, BulkRow, BulkWork, Run, Scope, Workflow}
  alias MishkaAutomation.Engine.{Actor, Limits}
  alias MishkaAutomation.Workflow.{PutBack, States}

  @engine %{private: %{ash_oban?: true}}
  @row [:mishka_cms, :automation_bulk, :row]
  @finished [:mishka_cms, :automation_bulk, :finished]
  @batch 50
  @tries 3
  @tell_ms 500
  @told [:live_again, :stays_paused]

  @doc "The telemetry events of a row done or left, and of a work that ended."
  @spec events() :: %{row: [atom()], finished: [atom()]}
  def events, do: %{row: @row, finished: @finished}

  @doc "Does the rows of `work`, claimed by its job (`:go`), and answers it as it stands."
  @spec run(BulkWork.t()) :: BulkWork.t()
  def run(work) do
    until = System.monotonic_time(:millisecond) + :timer.seconds(Limits.get().slice)

    work
    |> leave_out_broken()
    |> walk(%{until: until, told: 0})
  end

  defp walk(%BulkWork{} = work, times) do
    case waiting(work) do
      [] -> finish(work)
      rows -> rows |> Enum.reduce_while({work, times}, &next/2) |> after_rows()
    end
  end

  defp after_rows({:rest, work}), do: rest(work)
  defp after_rows({:ended, work}), do: work
  defp after_rows({work, times}), do: walk(work, times)

  defp next(row, {work, times}) do
    case {one(work, row), System.monotonic_time(:millisecond)} do
      {{:ok, moved}, now} when now >= times.until -> {:halt, {:rest, moved}}
      {{:ok, moved}, now} -> {:cont, {moved, tell(moved, times, now)}}
      {:ended, _now} -> {:halt, {:ended, work}}
    end
  end

  defp tell(work, %{told: told} = times, now) when now - told >= @tell_ms do
    Bulk.moved(work)
    %{times | told: now}
  end

  defp tell(_work, times, _now), do: times

  defp waiting(work) do
    BulkRow
    |> Ash.Query.filter(work_id == ^work.id and state == :waiting)
    |> Ash.Query.sort(position: :asc)
    |> Ash.Query.limit(@batch)
    |> Ash.read!(context: @engine)
  end

  ## One row

  defp one(work, row) do
    case Actor.lookup(%{"id" => work.user_id}) do
      {:ok, %{} = person} -> attempt(work, row, person, nil)
      _nobody -> :ended
    end
  end

  defp attempt(work, row, person, not_live) do
    [BulkWork, BulkRow, Workflow, Run]
    |> Ash.transact(fn -> done(work, row, person, not_live) end)
    |> outcome(work, row, person, not_live)
  end

  defp done(work, row, person, not_live) do
    with {:ok, moved} <- write(work, :row_done, %{}),
         {:ok, workflow} <- workflow(row, person),
         {:ok, _row} <- write(row, :mark, mark(work, workflow, not_live)),
         {:ok, _acted} <- act(work, workflow, person, not_live),
         do: moved
  end

  # The Undo of an archive says which workflows are live again, and why one that was live is not.
  defp mark(%{kind: :unarchive, undo_of_id: undone}, workflow, not_live) when is_binary(undone) do
    case PutBack.was_live?(workflow) do
      true -> %{state: :done, live_again: is_nil(not_live), why: not_live}
      false -> %{state: :done}
    end
  end

  defp mark(_work, _workflow, _not_live), do: %{state: :done}

  defp outcome({:ok, work}, _work, row, _person, _not_live), do: told(work, row, :done)

  defp outcome({:error, error}, work, row, person, not_live) do
    case {refusal(error), not_live} do
      {:ended, _not_live} -> :ended
      {:taken, _not_live} -> {:ok, work}
      {why, nil} -> refused(work, row, person, why)
      {why, _not_live} -> leave(work, row, why)
    end
  end

  # What an Undo can't put back as it was is tried once more, paused.
  defp refused(%{kind: :unarchive, undo_of_id: undone} = work, row, person, why)
       when is_binary(undone),
       do: attempt(work, row, person, why)

  defp refused(work, row, _person, why), do: leave(work, row, why)

  defp leave(work, row, why) do
    [BulkWork, BulkRow]
    |> Ash.transact(fn ->
      with {:ok, moved} <- write(work, :row_left, %{}),
           {:ok, _row} <- write(row, :mark, %{state: :left, why: why}),
           do: moved
    end)
    |> case do
      {:ok, moved} -> told(moved, row, :left)
      {:error, error} -> if(refusal(error) == :taken, do: {:ok, work}, else: :ended)
    end
  end

  # The work's own write is held to one that works, the row's to one that waits; any other refusal
  # is the workflow's, as a sentence.
  defp refusal(error) do
    case stale(error) do
      BulkWork -> :ended
      BulkRow -> :taken
      _the_workflow -> States.message(error)
    end
  end

  defp stale(%{errors: errors}) when is_list(errors), do: Enum.find_value(errors, &stale/1)
  defp stale(%StaleRecord{resource: resource}), do: resource
  defp stale(_error), do: nil

  defp told(work, row, outcome) do
    :telemetry.execute(@row, %{count: 1}, %{
      work_id: work.id,
      workflow_id: row.workflow_id,
      kind: work.kind,
      outcome: outcome
    })

    {:ok, work}
  end

  defp write(record, action, params) do
    record
    |> Ash.Changeset.for_update(action, params, tenant: record.site_id, context: @engine)
    |> Ash.update()
  end

  ## What is done to a workflow

  defp workflow(row, person) do
    case Ash.get(Workflow, row.workflow_id, action: :read_any, actor: person) do
      {:ok, workflow} -> {:ok, workflow}
      {:error, _gone} -> refuse(gettext("It is not here any more, or you may not open it."))
    end
  end

  defp act(%{kind: :unarchive, undo_of_id: undone}, workflow, person, nil)
       when is_binary(undone),
       do: PutBack.as_before(workflow, person)

  defp act(work, workflow, person, _not_live), do: do_to(work.kind, work.params, workflow, person)

  defp do_to(:run_now, _params, workflow, person),
    do:
      MishkaAutomation.start_run(%{workflow_id: workflow.id},
        actor: person,
        tenant: workflow.site_id
      )

  defp do_to(:lower_level, %{"level" => level}, %{level: at}, _person) when at <= level,
    do:
      "default"
      |> plain(gettext_noop("It is at level {$level} already. Nothing was changed."), level: at)
      |> refuse()

  defp do_to(:move, %{"project_id" => id}, %{project_id: id}, _person),
    do: refuse(gettext("It is in that project already. Nothing was changed."))

  defp do_to(:archive, params, workflow, person), do: Scope.archive(workflow, params, person)

  defp do_to(kind, params, workflow, person),
    do: Scope.update(workflow, kind, Map.delete(params, "project"), person)

  defp refuse(why), do: {:error, InvalidChanges.exception(message: why)}

  ## The end of a job

  # A row that ended its job three times is left out, so the next job goes on after it.
  defp leave_out_broken(%{tries: tries} = work) when tries > @tries do
    with [row | _later] <- waiting(work),
         {:ok, moved} <- leave(work, row, gettext("It broke three times, so it was left out.")) do
      moved
    else
      _none -> work
    end
  end

  defp leave_out_broken(work), do: work

  defp rest(work) do
    {:ok, rested} = write(work, :rest, %{})
    AshOban.run_trigger(rested, :go, tenant: rested.site_id)
    Bulk.moved(rested)
    rested
  end

  defp finish(work) do
    case write(work, :finish, %{}) do
      {:ok, finished} -> finished |> Ash.load!(@told, context: @engine) |> finished()
      {:error, _stopped} -> work
    end
  end

  @doc "Says that `work` ended: to who follows it, and in the bell of its person when it was not stopped."
  @spec finished(BulkWork.t()) :: BulkWork.t()
  def finished(work) do
    :telemetry.execute(@finished, Map.take(work, [:total, :done, :left]), %{
      work_id: work.id,
      kind: work.kind,
      state: work.state,
      site_id: work.site_id,
      user_id: work.user_id
    })

    Bulk.moved(work)
    if work.state == :done, do: bell(work)
    work
  end

  defp bell(work) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:bulk:finished",
        title: Bulk.Words.done(work),
        body: Bulk.Words.left(work),
        icon: "hero-queue-list",
        link: MishkaAutomationWeb.Routes.workflows_path(),
        source: "mishka_automation"
      },
      user: work.user_id,
      site_id: work.site_id
    )
  end
end
