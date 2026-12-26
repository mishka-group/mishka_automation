# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.WakeRaceTest do
  @moduledoc """
  The end of a run, and what wakes a waiting one, at the worst moment: a server is lost right after it
  wrote a run's end, or while its run parks and the run it waits for has already ended; a person answers
  before Oban wrote down that the job which parked the run is done; two runs a group waits for end at
  the same instant; a group is met while one inside it opens; a server is lost as a run comes to wait
  for a person's look at a result. Each run goes on at once, and ends with its one last line.
  """
  use MishkaAutomation.Test.RealQueues, async: false

  require Ash.Query

  alias MishkaAutomation.{Branch, Repo, Run, RunEvent, StepRun, Topics}

  @moduletag :capture_log
  @done [:oban, :engine, :complete_job, :start]

  defp workflow!(ctx, name, steps, groups \\ [%{"key" => "main", "name" => "Main"}]) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => Enum.map(steps, &Map.put_new(&1, "group", "main"))
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  defp log(id),
    do: %{"id" => id, "type" => "flow.log", "name" => id, "settings" => %{"message" => id}}

  defp ask,
    do: %{
      "id" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
    }

  defp child_step(id, child),
    do: %{
      "id" => id,
      "type" => "flow.subflow",
      "name" => "Run the child",
      "settings" => %{"workflow_id" => child.id, "input" => %{}}
    }

  defp start!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(run.id))
    run
  end

  defp finishes!(id),
    do:
      assert_hears(%Phoenix.Socket.Broadcast{
        payload: %{data: %{kind: "run_finished", run_id: ^id}}
      })

  defp writes?(%{query: query, params: params}, state),
    do: query =~ ~s(UPDATE "mishka_automation_runs") and state in params

  # The first commit after a wait was opened, in the process that opened it.
  defp opened_wait?(%{query: ~s(INSERT INTO "mishka_automation_waits") <> _rest}) do
    Process.put(:opened_wait, true)
    false
  end

  defp opened_wait?(%{query: "commit"}), do: Process.get(:opened_wait, false)
  defp opened_wait?(_query), do: false

  # The first job of `worker` that parks a run ends its work, and Oban does not know it yet.
  defp holds_done!(worker) do
    test = self()
    name = "wake-race-#{System.unique_integer([:positive])}"
    once = :atomics.new(1, [])

    :telemetry.attach(
      name,
      @done,
      fn _event, _took, %{job: job}, _config ->
        if job.worker == inspect(worker) and :atomics.add_get(once, 1, 1) == 1 do
          send(test, {:done, self()})
          receive(do: (:go -> :ok))
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
  end

  for {what, worker, groups} <- [
        {"run", MishkaAutomation.Engine.Workers.Advance, [%{"key" => "main", "name" => "Main"}]},
        {"branch", MishkaAutomation.Engine.Workers.Branch,
         [%{"key" => "main", "name" => "Main", "mode" => "together"}]}
      ] do
    test "a #{what} answered before Oban knows its job is done goes on at once", ctx do
      steps = if unquote(what) == "run", do: [ask(), log("then")], else: [ask()]
      workflow = workflow!(ctx, "Asks", steps, unquote(Macro.escape(groups)))
      holds_done!(unquote(worker))
      %{id: id} = start!(ctx, workflow)

      assert {:done, job} = assert_hears({:done, _job})

      assert [card] =
               for(%{state: :open} = wait <- MishkaAutomation.list_waits!(ctx.opts), do: wait)

      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, ctx.opts)
      send(job, :go)

      finishes!(id)
    end
  end

  test "a server lost while its run parks for a run that has ended leaves no run waiting", ctx do
    child = workflow!(ctx, "Child", [log("said")])

    parent = workflow!(ctx, "Parent", [child_step("sub", child)])

    # The parent has started its child and not parked yet, while the child ends and tells it.
    holds!(1, &opened_wait?/1)
    told = :telemetry_test.attach_event_handlers(self(), [[:oban, :job, :stop]])
    %{id: id} = start!(ctx, parent)
    assert {:holds, job} = assert_hears({:holds, _job})

    assert_hears(
      {[:oban, :job, :stop], ref, _took, %{job: %{args: %{"listener" => "child_ended"}}}}
      when ref == told
    )

    :telemetry.detach(told)
    stand_after!(&writes?(&1, "waiting"))
    send(job, :go)
    assert_hears({:stands, _parks})

    kill_server!()
    start_server!()
    finishes!(id)
  end

  for {what, worker, group} <- [
        {"run", MishkaAutomation.Engine.Workers.Advance, %{"key" => "main", "name" => "Main"}},
        {"branch", MishkaAutomation.Engine.Workers.Branch,
         %{"key" => "main", "name" => "Main", "mode" => "together"}}
      ] do
    test "a server lost as a #{what} comes to wait for a look at a result still asks for it",
         ctx do
      steps = [Map.put(log("said"), "review", "result")]
      workflow = workflow!(ctx, "Looks", steps, [unquote(Macro.escape(group))])
      stand_after!(&(&1.query =~ "UPDATE" and inspect(&1.params) =~ "reviewing"))
      %{id: id} = start!(ctx, workflow)
      assert_hears({:stands, _written})

      kill_server!()
      holds_done!(unquote(worker))
      start_server!()
      assert {:done, job} = assert_hears({:done, _job})
      send(job, :go)

      assert [%{state: :open, purpose: :review} = card] = MishkaAutomation.list_waits!(ctx.opts)
      MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, ctx.opts)
      finishes!(id)
    end
  end

  test "a server lost right after it wrote a run's end says nothing, and the run ends once",
       ctx do
    workflow = workflow!(ctx, "Says", [log("said")])
    stand_after!(&writes?(&1, "succeeded"))

    %{id: id} = start!(ctx, workflow)
    assert_hears({:stands, _ends})
    refute_received %Phoenix.Socket.Broadcast{payload: %{data: %{kind: "run_finished"}}}

    kill_server!()
    start_server!()
    finishes!(id)

    assert [_once] =
             RunEvent
             |> Ash.Query.filter(run_id == ^id and kind == "run_finished")
             |> Ash.read!(ctx.opts)
  end

  test "two runs that end at the same instant bring on the group that waits for both", ctx do
    child = workflow!(ctx, "Child", [log("said")])
    group = [%{"key" => "main", "name" => "Main", "mode" => "together"}]
    parent = workflow!(ctx, "Parent", for(id <- ~w(one two), do: child_step(id, child)), group)

    # both wrote their end and hold their rows
    holds!(2, &writes?(&1, "succeeded"))
    %{id: id} = start!(ctx, parent)

    ending =
      for _child <- 1..2 do
        assert {:holds, job} = assert_hears({:holds, _job})
        job
      end

    Enum.each(ending, &send(&1, :go))
    finishes!(id)

    assert [%{state: :succeeded}, %{state: :succeeded}] =
             Run |> Ash.Query.filter(parent_run_id == ^id) |> Ash.read!(ctx.opts)

    # a deadlock would be an error of a job, and hidden by its next try
    assert %{rows: []} =
             Repo.query!(
               "SELECT worker, errors FROM oban_jobs WHERE queue LIKE 'automation%' AND errors <> '{}'"
             )
  end

  test "a group met while a group inside it opens leaves nothing of the inner one open", ctx do
    groups = [
      %{
        "key" => "main",
        "name" => "Main",
        "mode" => "together",
        "rules" => %{"join" => "count", "count" => 1}
      },
      %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "parent" => "main",
        "place" => 0,
        "rules" => %{"items" => "input.names", "lane" => "item"}
      }
    ]

    steps = [ask() |> Map.merge(%{"id" => "inner", "group" => "each"}), ask()]
    workflow = workflow!(ctx, "Groups", steps, groups)

    # The inner group is written and not committed yet, and the other branch waits at its card.
    holds!(1, &opens_group?/1)
    holds_done!(MishkaAutomation.Engine.Workers.Branch)

    %{id: id} =
      start_run!(%{workflow_id: workflow.id, input: %{"names" => ["a", "b"]}}, ctx.opts)

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.run_events(id))
    assert {:holds, opens} = assert_hears({:holds, _job})
    assert {:done, job} = assert_hears({:done, _job})
    send(job, :go)

    # Its answer meets the outer group, which closes in this very moment.
    told = :telemetry_test.attach_event_handlers(self(), [[:oban, :job, :stop]])
    holds!(1, &closes_group?/1)
    assert [card] = MishkaAutomation.list_waits!(ctx.opts)
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, ctx.opts)
    assert {:holds, closes} = assert_hears({:holds, _job})
    for held <- [closes, opens], do: send(held, :go)

    finishes!(id)

    assert_hears(
      {[:oban, :job, :stop], ref, _took, %{job: %{args: %{"listener" => "cancel_inner_gates"}}}}
      when ref == told
    )

    open = [:pending, :ready, :running, :waiting]
    branches = Branch |> Ash.Query.filter(run_id == ^id) |> Ash.read!(ctx.opts)

    assert Enum.frequencies_by(branches, &{&1.depth, &1.state in open}) ==
             %{{1, false} => 2, {2, false} => 2}

    assert [_outer, _inner] =
             gates =
             StepRun
             |> Ash.Query.filter(run_id == ^id and not is_nil(join_step_id))
             |> Ash.read!(ctx.opts)

    assert Enum.all?(gates, & &1.closed_at)
    assert [] = for(%{state: :open} = wait <- MishkaAutomation.list_waits!(ctx.opts), do: wait)
  end

  defp opens_group?(%{query: query, params: params}),
    do: query =~ ~s(INSERT INTO "mishka_automation_step_runs") and "for_each" in params

  defp closes_group?(%{query: query}),
    do: query =~ ~s(UPDATE "mishka_automation_step_runs") and query =~ ~s("closed_reason" =)

  # The first `many` processes that send a query `says` says yes to stand there, with their locks, until
  # each is told to go.
  defp holds!(many, says) do
    test = self()
    name = "wake-race-#{System.unique_integer([:positive])}"
    count = :atomics.new(1, [])

    :telemetry.attach(
      name,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, _took, query, _config ->
        if says.(query) and :atomics.add_get(count, 1, 1) <= many do
          send(test, {:holds, self()})
          receive(do: (:go -> :ok))
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
  end
end
