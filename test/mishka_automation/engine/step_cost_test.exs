# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepCostTest do
  @moduledoc """
  What one step costs in database queries (#141): a run of one step and a run of six, the same
  step type, each drained to its end; the difference over five is one step's cost. Every query of
  the repo counts, in any process, since a Durable piece writes from Jido's processes; the module
  is sync, so no other test's queries mix in. It prints the count by table.

  Tagged `:bench`: it runs on CI (`CI` set) and is left out locally unless asked:

      mix test test/mishka_automation/engine/step_cost_test.exs --include bench
  """
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  @moduletag :bench

  @url "http://93.184.215.14/hook"
  @durable "mishka_automation_durable_records"

  setup :set_req_test_to_shared
  setup :automation_site

  setup do
    :ok = MishkaAutomation.Engine.ensure_started()
    stub_net(&Req.Test.json(&1, %{"ok" => true}))
    :ok
  end

  defp log(id),
    do: %{
      "id" => id,
      "type" => "flow.log",
      "name" => id,
      "settings" => %{"message" => "Step #{id}"}
    }

  defp post(id),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => id,
      "settings" => %{"url" => @url, "method" => "POST"},
      "retry" => %{"max_attempts" => 1}
    }

  defp tell(id, to),
    do: %{
      "id" => id,
      "type" => "cms.notify",
      "name" => id,
      "settings" => %{"to" => [to], "title" => "Step #{id}", "text" => "Done."}
    }

  defp workflow!(ctx, steps) do
    pipes =
      steps
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)

    draft = %{
      "meta" => %{"name" => "Cost"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
    |> at_level!(4)
  end

  # Every query of the repo while `fun` runs, by table.
  defp counted(fun) do
    test = self()
    handler = "step-cost-#{inspect(test)}"
    table = :ets.new(:step_cost, [:public, :duplicate_bag])
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    :ok =
      :telemetry.attach(
        handler,
        repo.config()[:telemetry_prefix] ++ [:query],
        fn _event, _measurements, metadata, table ->
          :ets.insert(table, {metadata[:source] || "other"})
        end,
        table
      )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end

    table |> :ets.tab2list() |> Enum.frequencies_by(&elem(&1, 0))
  end

  defp run_cost(ctx, steps) do
    workflow = workflow!(ctx, steps)

    by_table =
      counted(fn ->
        run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
        drain()
        assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
      end)

    {Enum.sum(Map.values(by_table)), by_table}
  end

  defp step_cost(ctx, make) do
    {one, _} = run_cost(ctx, [make.("s1")])
    {six, by_table} = run_cost(ctx, for(n <- 1..6, do: make.("s#{n}")))
    {(six - one) / 5, one, six, by_table}
  end

  defp report(name, {per_step, one, six, by_table}) do
    tables =
      by_table
      |> Enum.sort_by(fn {_table, count} -> -count end)
      |> Enum.map_join(", ", fn {table, count} -> "#{table} #{count}" end)

    IO.puts(
      "\n#{name}: #{per_step} queries per step (1 step: #{one}, 6 steps: #{six}); 6 steps by table: #{tables}"
    )
  end

  test "a pure step costs at most 10 queries and no Durable one, an effectful step at most 110, one whose effects are ours at most 25 and no Durable one",
       ctx do
    pure = step_cost(ctx, &log/1)
    effectful = step_cost(ctx, &post/1)
    ours = step_cost(ctx, &tell(&1, "user:" <> ctx.admin.id))
    report("flow.log", pure)
    report("http POST", effectful)
    report("cms.notify", ours)

    {pure_per_step, _one, _six, pure_tables} = pure
    {effectful_per_step, _one, _six, _tables} = effectful
    {ours_per_step, _one, _six, ours_tables} = ours

    assert Map.get(pure_tables, @durable, 0) == 0
    assert pure_per_step <= 10
    assert effectful_per_step <= 110
    assert Map.get(ours_tables, @durable, 0) == 0
    assert ours_per_step <= 25
  end
end
