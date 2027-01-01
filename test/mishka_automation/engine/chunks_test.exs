# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ChunksTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Test.Work

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    Work.reset()
  end

  setup :automation_site

  defp work(id, attempts),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => "each",
      "retry" => %{"max_attempts" => attempts}
    }

  defp run!(ctx, rules, steps, items) do
    draft = %{
      "meta" => %{"name" => "Chunks"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => Map.put(rules, "items", "input.items")
        }
        | for(%{"group" => "after"} <- steps, do: %{"key" => "after", "name" => "After"})
      ],
      "pipes" => for(%{"group" => "after"} <- steps, do: %{"from" => "each", "to" => "after"}),
      "steps" => steps
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

    run =
      start_run!(
        %{workflow_id: workflow.id, input: %{"items" => items}},
        opts(ctx)
      )

    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp branches(ctx, run),
    do: ctx |> opts() |> MishkaAutomation.list_branches!() |> Enum.filter(&(&1.run_id == run.id))

  defp merged(ctx, run),
    do: Data.merged(run.data["steps"]["each__join"]["output"]["$branches"], opts(ctx))

  test "the journal gets one line per step of a chunk, never one per item", ctx do
    run = run!(ctx, %{}, [work("get", 1), work("save", 1)], Enum.to_list(1..120))

    lines =
      run.id
      |> MishkaAutomation.run_journal!(opts(ctx))
      |> Enum.filter(&(&1.kind == "chunk_step"))

    assert length(lines) == 6
    assert Enum.sum_by(lines, & &1.meta["items"]) == 240
  end

  test "a body that cannot wait runs in chunks of 50: one branch and one Durable map per step each",
       ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_chunk, :step]])
    run = run!(ctx, %{}, [work("get", 1), work("save", 1)], Enum.to_list(1..120))

    assert run.state == :succeeded
    assert run.steps_done == 1 + 240 + 1

    assert ctx |> branches(run) |> Enum.map(&{&1.key, &1.chunk}) |> Enum.sort() == [
             {"c0", true},
             {"c1", true},
             {"c2", true}
           ]

    entries = merged(ctx, run)
    assert length(entries) == 120
    assert Enum.all?(entries, &(&1["status"] == "ok"))
    assert Enum.at(entries, 119)["output"]["item"] == 120
    assert Work.effects()["#{run.id}:g1:c2:119:save:1"] == 1
    assert map_size(Work.effects()) == 240

    run_id = run.id

    assert_received {[:mishka_cms, :automation_chunk, :step], ^ref, %{items: 50},
                     %{run_id: ^run_id}}
  end

  test "a list of 1,000 items, the items limit, goes through, and the run goes on after it",
       ctx do
    after_it = %{work("tell", 1) | "group" => "after"}
    run = run!(ctx, %{}, [work("get", 1), after_it], Enum.to_list(1..1_000))

    assert %{state: :succeeded, error: nil, steps_done: 1_003} = run
    assert Work.effects()["#{run.id}:tell:1"] == 1
  end

  test "carry on hands a failed item on, in its place", ctx do
    items = [1, %{"fail" => true}, 3]
    run = run!(ctx, %{"on_failure" => "continue"}, [work("get", 1)], items)

    assert run.state == :succeeded
    assert Enum.map(merged(ctx, run), & &1["status"]) == ["ok", "failed", "ok"]
  end

  test "a failed item's error names its step by the name the builder gave it", ctx do
    named = Map.put(work("get", 1), "name", "Get the order")
    run = run!(ctx, %{"on_failure" => "continue"}, [named], [1, %{"fail" => true}])

    assert [nil, error] = Enum.map(merged(ctx, run), & &1["error"])
    assert error =~ "Get the order failed: "
    refute error =~ "get failed"
  end

  test "a rule added while a chunk runs stops its next step for every item", ctx do
    handler = "blocks-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms, :automation_chunk, :step],
        &__MODULE__.block_after_get/4,
        opts(ctx)
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    run = run!(ctx, %{"on_failure" => "continue"}, [work("get", 1), work("save", 1)], [1, 2, 3])

    assert run.state == :succeeded
    assert Enum.map(merged(ctx, run), & &1["status"]) == ["failed", "failed", "failed"]
    assert Enum.all?(merged(ctx, run), &(&1["error"] =~ "Work is done by a person"))
    assert Work.effects() |> Map.keys() |> Enum.all?(&(&1 =~ ":get:"))
    assert map_size(Work.effects()) == 3

    assert %{"get" => {gate, nil}, "save" => {:blocked, "test.*"}} =
             run
             |> step_runs(opts(ctx))
             |> Map.new(&{&1.step_id, {&1.level_gate, &1.blocked_by}})

    refute gate == :blocked
  end

  @doc false
  def block_after_get(_event, _items, %{step_id: "get"}, opts),
    do: {:ok, _rule} = MishkaAutomation.block_step("test.*", "Work is done by a person.", opts)

  def block_after_get(_event, _items, _meta, _opts), do: :ok

  test "a level lowered while a chunk runs stops its next step for every item, with why", ctx do
    handler = "lowers-#{inspect(self())}"

    :ok =
      :telemetry.attach(
        handler,
        [:mishka_cms, :automation_chunk, :step],
        &__MODULE__.lower_after_get/4,
        ctx.site.id
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    run = run!(ctx, %{"on_failure" => "continue"}, [work("get", 1), work("save", 1)], [1, 2, 3])

    assert run.state == :succeeded
    assert Enum.map(merged(ctx, run), & &1["status"]) == ["failed", "failed", "failed"]
    assert Enum.all?(merged(ctx, run), &(&1["error"] =~ "level of its workflow was lowered"))
    assert Work.effects() |> Map.keys() |> Enum.all?(&(&1 =~ ":get:"))
    assert map_size(Work.effects()) == 3
  end

  @doc false
  def lower_after_get(_event, _items, %{step_id: "get", run_id: run_id}, site_id) do
    MishkaAutomation.Run
    |> Ash.get!(run_id, tenant: site_id, authorize?: false)
    |> Ash.load!(:workflow, tenant: site_id, authorize?: false)
    |> Map.fetch!(:workflow)
    |> at_level!(1)
  end

  def lower_after_get(_event, _items, _meta, _site_id), do: :ok

  test "under stop a failed item fails the group", ctx do
    run = run!(ctx, %{}, [work("get", 1)], [1, %{"fail" => true}])
    assert run.state == :failed
  end

  test "a body with retries runs one branch per item", ctx do
    run = run!(ctx, %{}, [work("get", 3)], [1, 2, 3])
    assert run.state == :succeeded
    assert ctx |> branches(run) |> Enum.map(& &1.chunk) == [false, false, false]
  end

  test "a body with a step that must not repeat runs one branch per item, each held to one call",
       ctx do
    MishkaCmsCore.Test.Installer.register!(
      MishkaAutomation.Test.Hooks.Tools,
      MishkaCmsCore.Agent.Operation.event()
    )

    read = %{
      "type" => "cms.tool_call",
      "settings" => %{"tool" => "automation_test:project:read", "args" => %{}}
    }

    run = run!(ctx, %{}, ["read" |> work(1) |> Map.merge(read)], [1, 2])
    assert run.state == :succeeded, inspect(run.error)
    assert ctx |> branches(run) |> Enum.map(& &1.chunk) == [false, false]

    rows =
      MishkaAutomation.StepRun
      |> Ash.read!(opts(ctx))
      |> Enum.filter(&(&1.run_id == run.id and &1.step_id == "read"))

    assert [one, two] = rows
    assert {one.called_piece, two.called_piece} == {one.execution_id, two.execution_id}
    refute one.called_piece == two.called_piece
  end
end
