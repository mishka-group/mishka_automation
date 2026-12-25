# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.BudgetGateNodesTest do
  @moduledoc """
  The budget gate across connections (#272), as several nodes use it: each call runs in a process
  with a real connection of its own, outside the suite's sandbox, so the locks and the commits
  are PostgreSQL's. However many calls come at once, on however many budgets, none passes a cap,
  none waits for ever, and a budget is told of once.
  """
  # Its rows are committed, so it runs alone and deletes its site at the end.
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Factory, only: [create_site!: 0]

  alias Ecto.Adapters.SQL.Sandbox
  alias MishkaAutomation.AI.Call.Request
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.{Budget, ModelProvider, Repo, Spend, SpendHold}
  alias MishkaAutomation.Spend.{GroupCap, InFlight, Told}

  setup do
    site = Sandbox.unboxed_run(Repo, &create_site!/0)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Repo.query!("DELETE FROM sites WHERE id = $1", [Ecto.UUID.dump!(site.id)])
      end)
    end)

    %{site: site}
  end

  # A call whose worst case is $1: no price in, 100 tokens out at $10,000 a million.
  defp call(site, attrs \\ %{}) do
    {:ok, request} =
      %{
        site_id: site.id,
        job: "default",
        messages: [%{role: "user", content: "Two words for hello."}],
        max_tokens: 100
      }
      |> Map.merge(attrs)
      |> Request.builder()

    %{
      kind: :text,
      request: request,
      site_id: site.id,
      job: "default",
      provider: %ModelProvider{id: Ecto.UUID.generate(), kind: "none", wire: :anthropic},
      model: %{
        model_id: "one",
        price_in: Decimal.new(0),
        price_out: Decimal.new(10_000),
        price_cache_write: nil
      },
      effort: nil,
      fallback: nil,
      fall_back: nil,
      stop: nil
    }
  end

  # The gate reads only the workflow's id, so no workflow is made; `:set` would look for it.
  defp workflow_budget!(site, id, cap) do
    Ash.Seed.seed!(Budget, %{
      site_id: site.id,
      scope: :workflow,
      scope_id: id,
      cap: Decimal.new(cap)
    })
  end

  # Runs `fun` for each of `items` at once, each in a process with a connection of its own.
  defp at_once(items, fun) do
    tasks = Enum.map(items, &Task.async(fn -> on_go(&1, fun) end))
    Enum.each(tasks, &send(&1.pid, :go))
    Task.await_many(tasks, 60_000)
  end

  defp on_go(item, fun) do
    receive do
      :go -> Sandbox.unboxed_run(Repo, fn -> fun.(item) end)
    end
  end

  defp gated(call) do
    case BudgetGate.call(call) do
      {:reply, :halt, %{stop: "Held: " <> _budget}} -> :stop
      {:reply, :halt, %{stop: "Stopped: " <> _group}} -> :stop
      {:reply, %{stop: nil}} -> :go
    end
  end

  test "calls at once on many connections: as many go as fit each budget, no more", ctx do
    [first, second] = for _workflow <- 1..2, do: Ecto.UUID.generate()

    Sandbox.unboxed_run(Repo, fn ->
      budget!(ctx.site, cap: 10)
      budget!(ctx.site, period: :day, cap: 12)
      workflow_budget!(ctx.site, first, 4)
      workflow_budget!(ctx.site, second, 20)
    end)

    ref = :telemetry_test.attach_event_handlers(self(), [Told.event(:held)])
    on_exit(fn -> :telemetry.detach(ref) end)

    decisions =
      at_once(
        Enum.shuffle(for n <- 1..60, do: if(rem(n, 2) == 0, do: first, else: second)),
        fn id ->
          {id, gated(call(ctx.site, %{workflow_id: id}))}
        end
      )

    assert Enum.count(decisions, &match?({_id, :go}, &1)) == 10
    assert Enum.count(decisions, &(&1 == {first, :go})) <= 4

    held = Sandbox.unboxed_run(Repo, fn -> InFlight.held(ctx.site.id) end)
    assert Decimal.equal?(InFlight.against(held, %{scope: :site}), 10)

    told = told(ref, ctx.site.id)
    assert told != []
    assert told == Enum.uniq(told)
  end

  test "calls that end while others start never spend past the cap", ctx do
    Sandbox.unboxed_run(Repo, fn -> budget!(ctx.site, cap: 10) end)

    decisions =
      1..12
      |> at_once(fn _caller ->
        for _call <- 1..5 do
          case gated(call(ctx.site)) do
            :go ->
              usage!(ctx.site, cost: "1.00")
              :go

            :stop ->
              :stop
          end
        end
      end)
      |> List.flatten()

    assert Enum.count(decisions, &(&1 == :go)) == 10

    Sandbox.unboxed_run(Repo, fn ->
      assert_spent(ctx.site, :site, :month, "10.00")
      assert [] = InFlight.held(ctx.site.id)
      assert Spend.today(ctx.site.id)
    end)
  end

  test "steps side by side and items at once never pass the budget of their group together",
       ctx do
    [run, other] = for _run <- 1..2, do: Ecto.UUID.generate()
    outer = %{"group" => "outer", "name" => "Outer", "cap" => 5}
    inner = %{"group" => "inner", "name" => "Inner", "cap" => 3}

    decisions =
      for(n <- 1..40, do: {if(rem(n, 4) == 0, do: other, else: run), n})
      |> at_once(fn {run_id, n} ->
        budgets = if rem(n, 2) == 0, do: [outer], else: [inner, outer]
        {run_id, budgets, gated(call(ctx.site, %{run_id: run_id, group_budgets: budgets}))}
      end)

    go = for {run_id, budgets, :go} <- decisions, do: {run_id, budgets}
    assert Enum.count(go, &match?({^run, _budgets}, &1)) == 5
    assert Enum.count(go, &match?({^run, [_inner, _outer]}, &1)) <= 3
    assert Enum.count(go, &match?({^other, _budgets}, &1)) == 5, "each run has its own"
  end

  test "calls of one run at once never pass the most it may spend together", ctx do
    run = Ecto.UUID.generate()
    budgets = [GroupCap.run(4)]

    decisions =
      at_once(1..20, fn _call ->
        gated(call(ctx.site, %{run_id: run, group_budgets: budgets}))
      end)

    assert Enum.count(decisions, &(&1 == :go)) == 4
  end

  test "a killed call's hold counts on every connection until its time is over", ctx do
    Sandbox.unboxed_run(Repo, fn -> budget!(ctx.site, cap: 1) end)
    test = self()

    {pid, ref} =
      spawn_monitor(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          send(test, {:gated, gated(call(ctx.site))})
          Process.exit(self(), :kill)
        end)
      end)

    assert_receive {:gated, :go}
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}
    assert at_once(1..3, fn _call -> gated(call(ctx.site)) end) == [:stop, :stop, :stop]

    Sandbox.unboxed_run(Repo, fn ->
      Repo.query!("UPDATE mishka_automation_spend_holds SET until = now() WHERE site_id = $1", [
        Ecto.UUID.dump!(ctx.site.id)
      ])
    end)

    assert at_once(1..3, fn _call -> gated(call(ctx.site)) end) |> Enum.sort() == [
             :go,
             :stop,
             :stop
           ]

    holds =
      Sandbox.unboxed_run(Repo, fn ->
        SpendHold |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> length()
      end)

    assert holds == 2
  end

  defp told(ref, site_id) do
    receive do
      {_event, ^ref, _measured, %{site_id: ^site_id, budget_id: id}} -> [id | told(ref, site_id)]
    after
      0 -> []
    end
  end
end
