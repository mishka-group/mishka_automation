# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.ReleaseBudgetHeldTest do
  @moduledoc """
  Who lets the runs that wait for room in a budget go on (#287): every minute's pass, the oldest
  run first and only as many as fit, all of them once nothing holds them, and at once after a
  budget, a provider's limits or the site's switch changed. The runs wait at a test step that asks
  for room without a model call.
  """
  # A step type is plugged in on a global event, and its calls are counted in a named table.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.{ModelProvider, Repo, Run, Scope, SpendHold, Wait}
  alias MishkaAutomation.Resources.Actions.ReleaseBudgetHeld
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.{AI, Held}

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.HeldSteps)
    Held.reset()
  end

  setup :automation_site

  setup ctx do
    draft = %{
      "meta" => %{"name" => "Holds"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [%{"id" => "ask", "group" => "main", "type" => "test.held", "name" => "Ask"}]
    }

    %{workflow: published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))}
  end

  # Runs that wait for room in what `id` names, the oldest first, one for each of `amounts`.
  defp held!(ctx, id, amounts) do
    runs =
      for amount <- amounts do
        input = %{"held_by" => id, "amount" => amount, "holds" => 1}
        start_run!(%{workflow_id: ctx.workflow.id, input: input}, opts(ctx))
      end

    drain()
    assert Enum.all?(states(ctx, runs), &(&1 == :waiting))
    runs
  end

  defp states(ctx, runs), do: Enum.map(runs, &Ash.get!(Run, &1.id, opts(ctx)).state)

  defp pass do
    Wait
    |> Ash.ActionInput.for_action(:release_held, %{},
      context: %{private: %{ash_oban?: true}},
      authorize?: true
    )
    |> Ash.run_action!()
  end

  defp change!(budget, attrs, ctx),
    do: budget |> Ash.Changeset.for_update(:change, attrs, opts(ctx)) |> Ash.update!()

  defp zone!(ctx, zone),
    do: MishkaCmsCore.Settings.put("automation.triggers.timezone", zone, site_id: ctx.site.id)

  defp queued,
    do:
      Oban.Job
      |> Repo.all()
      |> Enum.count(&(&1.worker == inspect(MishkaAutomation.Engine.Workers.ReleaseBudgetHeld)))

  test "with nothing waiting it asks the runs and the bots once, and only its job may run it",
       ctx do
    assert {0, ["mishka_automation_waits", "mishka_automation_bot_items"]} = queries(&pass/0)

    assert {:error, %Ash.Error.Forbidden{}} =
             Wait |> Ash.ActionInput.for_action(:release_held, %{}, opts(ctx)) |> Ash.run_action()
  end

  test "the oldest runs go first, as many as fit, and one too big for the room is passed over",
       ctx do
    budget = budget!(ctx.site, cap: 10)
    usage!(ctx.site, cost: "9.00")
    runs = held!(ctx, budget.id, ["2.00", "9.00", "1.50", "1.00", "0.50"])
    ref = watch_telemetry([ReleaseBudgetHeld.released_event()])

    assert pass() == 1
    drain()
    assert states(ctx, runs) == [:waiting, :waiting, :waiting, :succeeded, :waiting]

    {%{id: id}, %{id: site_id}} = {budget, ctx.site}
    assert_received {_event, ^ref, %{runs: 1}, %{site_id: ^site_id, held_by_id: ^id, why: :room}}

    # Raised by a person: the pass is queued with the change.
    change!(budget, %{cap: 13}, ctx)
    drain()
    assert states(ctx, runs) == [:succeeded, :waiting, :succeeded, :succeeded, :succeeded]
  end

  test "a budget deleted by a site admin or a master lets its runs go at once", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    for person <- [ctx.admin, master] do
      budget = budget!(ctx.site, cap: 1)
      runs = held!(ctx, budget.id, ["2.00", "0.50"])
      assert :ok = Scope.destroy(budget, :remove, person)
      drain()
      assert states(ctx, runs) == [:succeeded, :succeeded]
    end
  end

  test "what the calls in flight hold is no room, and it is once they end", ctx do
    budget = budget!(ctx.site, cap: 10)
    [run] = held!(ctx, budget.id, ["2.00"])

    hold =
      Ash.Seed.seed!(SpendHold, %{
        site_id: ctx.site.id,
        amount: Decimal.new("8.50"),
        until: DateTime.add(DateTime.utc_now(), 60)
      })

    assert pass() == 0
    Ash.Seed.update!(hold, %{until: DateTime.add(DateTime.utc_now(), -1)})
    assert pass() == 1
    drain()
    assert states(ctx, [run]) == [:succeeded]
  end

  test "a call that no period has room for any more goes, for the gate to say so", ctx do
    budget = budget!(ctx.site, cap: 10)
    [big, small] = held!(ctx, budget.id, ["6.00", "4.50"])
    change!(budget, %{cap: 5}, ctx)
    drain()
    assert states(ctx, [big, small]) == [:succeeded, :succeeded]
  end

  test "all go once Budget is off for the site, and another site's keep waiting", ctx do
    other = automation_site(%{})
    budget = budget!(ctx.site, cap: 1)
    usage!(ctx.site, cost: "1.00")
    runs = held!(ctx, budget.id, ["1.00", "1.00"])

    {:ok, _off} = Installed.set(other.admin, other.site.id, Installed.budget(), false, "Not now")
    drain()
    assert states(ctx, runs) == [:waiting, :waiting]

    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Installed.budget(), false, "Not now")
    drain()
    assert states(ctx, runs) == [:succeeded, :succeeded]
  end

  test "all go once what held them is gone", ctx do
    runs = held!(ctx, Ash.UUIDv7.generate(), ["1.00", "1.00"])
    ref = watch_telemetry([ReleaseBudgetHeld.released_event()])
    assert pass() == 2
    site_id = ctx.site.id
    assert_received {_event, ^ref, %{runs: 2}, %{site_id: ^site_id, why: :gone}}
    drain()
    assert states(ctx, runs) == [:succeeded, :succeeded]
  end

  test "a day's budget has room again after the site's midnight", ctx do
    zone!(ctx, "Etc/GMT+12")
    budget = budget!(ctx.site, period: :day, cap: 2)
    usage!(ctx.site, cost: "1.50")
    [run] = held!(ctx, budget.id, ["1.00"])
    assert pass() == 0

    # Its day is another one there, always ahead: the clock is not moved.
    zone!(ctx, "Pacific/Kiritimati")
    assert pass() == 1
    drain()
    assert states(ctx, [run]) == [:succeeded]
  end

  describe "a provider's cap" do
    setup ctx do
      %{provider: provider} =
        AI.provider!(AI.stand_in!(), actor: ctx.admin, tenant: ctx.site.id)

      %{provider: limits!(ctx, provider, %{"cap" => 5, "at_cap" => "ask"})}
    end

    defp limits!(ctx, %{id: id}, limits),
      do:
        ModelProvider
        |> Ash.get!(id, tenant: ctx.site.id, authorize?: false)
        |> Ash.Changeset.for_update(:update, %{limits: limits}, opts(ctx))
        |> Ash.update!()

    test "raised, its runs go on as far as it reaches", ctx do
      usage!(ctx.site,
        provider: ctx.provider.kind,
        provider_id: ctx.provider.id,
        cost: "4.50"
      )

      runs = held!(ctx, ctx.provider.id, ["1.00", "1.00"])
      assert pass() == 0

      limits!(ctx, ctx.provider, %{"cap" => 6, "at_cap" => "ask"})
      drain()
      assert states(ctx, runs) == [:succeeded, :waiting]

      # A cap that moves its calls to the fallback holds none.
      limits!(ctx, ctx.provider, %{"cap" => 6, "at_cap" => "fallback"})
      drain()
      assert states(ctx, runs) == [:succeeded, :succeeded]
    end

    test "a change that leaves its limits queues no pass", ctx do
      before = queued()

      ctx.provider
      |> Ash.Changeset.for_update(:update, %{name: "Another name"}, opts(ctx))
      |> Ash.update!()

      assert queued() == before
    end
  end

  test "at most fifty of a site go in one pass, the rest in the next", ctx do
    id = Ash.UUIDv7.generate()
    [run] = held!(ctx, id, ["1.00"])
    [wait] = Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))

    for n <- 1..51 do
      Ash.Seed.seed!(Wait, %{
        site_id: ctx.site.id,
        run_id: parked!(ctx, run.number + n).id,
        step_id: "ask",
        kind: :timer,
        purpose: :budget,
        key: "#{wait.key}:#{n}",
        held_by_id: id,
        held_amount: Decimal.new(1)
      })
    end

    assert pass() == 50
    assert pass() == 2
    assert pass() == 0
  end

  defp parked!(ctx, number),
    do:
      Ash.Seed.seed!(Run, %{
        site_id: ctx.site.id,
        workflow_id: ctx.workflow.id,
        number: number,
        state: :waiting,
        current_step_id: "ask"
      })

  test "a run its job has not parked yet waits for the next pass", ctx do
    id = Ash.UUIDv7.generate()
    [run] = held!(ctx, id, ["1.00"])
    Repo.query!("UPDATE mishka_automation_runs SET state = 'running' WHERE id = $1", [dump(run)])
    assert pass() == 0
    Repo.query!("UPDATE mishka_automation_runs SET state = 'waiting' WHERE id = $1", [dump(run)])
    assert pass() == 1
  end

  test "it asks the budgets, the holds and the waits once each", ctx do
    first = budget!(ctx.site, cap: 10)
    second = budget!(ctx.site, period: :day, cap: 10)
    usage!(ctx.site, cost: "10.00")
    held!(ctx, first.id, ["1.00"])
    held!(ctx, second.id, ["1.00"])

    assert {0,
            [
              "mishka_automation_waits",
              "mishka_automation_spend_holds",
              "mishka_automation_budgets",
              "mishka_automation_bot_items"
            ]} = queries(&pass/0)
  end

  defp dump(%{id: id}), do: Ecto.UUID.dump!(id)
end
