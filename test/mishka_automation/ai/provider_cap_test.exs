# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ProviderCapTest do
  @moduledoc """
  A model provider's own monthly cap (#272), against two stand-in providers: a call that would pass
  it moves to the job's fallback when that is on a provider with room, else it stops; `stop` and
  `ask` stop it at once; the budgets are asked first; only the provider's own spend counts, not
  another's of its kind; those who set up the providers hear it once a month; two queries more for
  a provider with a cap and none for one without; calls at once never pass it together.
  """
  # The stand-in's kinds and the telemetry are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.{ModelJob, ModelProvider, Spend, Usage}
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaCmsCore.Notify.Notification

  require Ash.Query

  setup :automation_site

  setup ctx do
    first = AI.stand_in!()
    second = AI.stand_in!()
    prices = %{"one" => {"0", "10000"}, "two" => {"0", "10000"}}
    base = [actor: ctx.admin, tenant: ctx.site.id, prices: prices]

    %{provider: other, models: %{"two" => two}} =
      AI.provider!(second, base ++ [models: ["two"], job: "writing"])

    %{provider: provider} = AI.provider!(first, base ++ [models: ["one"]])
    checked = watch_telemetry([BudgetGate.checked_event()])
    %{first: first, second: second, provider: provider, other: other, two: two, checked: checked}
  end

  defp limits!(ctx, provider, limits),
    do:
      ModelProvider
      |> Ash.get!(provider.id, tenant: ctx.site.id, authorize?: false)
      |> Ash.Changeset.for_update(:update, %{limits: limits}, opts(ctx))
      |> Ash.update!()

  defp fallback!(ctx) do
    ModelJob
    |> Ash.Query.filter(job == "default")
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ecto.Changeset.change(fallback_id: ctx.two.id)
    |> MishkaAutomation.Repo.update!()
  end

  defp spent!(ctx, provider, cost),
    do: usage!(ctx.site, provider: provider.kind, provider_id: provider.id, cost: cost)

  # A call whose worst case is $1: no price in, 100 tokens out at $10,000 a million.
  defp ask(ctx, attrs \\ %{}),
    do:
      Map.merge(
        %{
          site_id: ctx.site.id,
          job: "default",
          messages: [%{role: "user", content: "Two words for hello."}],
          max_tokens: 100
        },
        attrs
      )

  defp answer(text), do: {:text, text, usage: %{in: 10, out: 100}}

  defp decision(ctx) do
    site_id = ctx.site.id
    ref = ctx.checked

    assert_receive {[:mishka_cms, :automation_budget, :checked], ^ref, _measured,
                    %{site_id: ^site_id, decision: decision}}

    decision
  end

  defp refute_asked(%{port: port}), do: refute_received({:ai_stand_in, ^port, _seen})

  test "at its cap a call goes on the job's fallback at another provider, and says so", ctx do
    fallback!(ctx)
    limits!(ctx, ctx.provider, %{"cap" => 5})
    spent!(ctx, ctx.provider, "4.50")
    AI.expect_call(ctx.second, answer("Hi"))

    assert {:ok, answer} = Call.text(ask(ctx))
    assert answer.model == "two"

    assert answer.fell_back == %{
             from: "one",
             why: :provider_cap,
             said:
               "The fallback model was used: #{ctx.provider.name}'s cap of the month is reached."
           }

    assert decision(ctx) == :moved
    refute_asked(ctx.first)

    # The call counts at the provider that answered it.
    ids = [ctx.provider.id, ctx.other.id]
    spent = Spend.spent_by_providers(ctx.site.id, ids)
    assert Enum.map(ids, &Decimal.to_string(Decimal.round(spent[&1], 2))) == ["4.50", "1.00"]
  end

  test "it stops when the fallback's provider is at its cap too, or there is none", ctx do
    held =
      "Held: #{ctx.provider.name}'s cap of the month is reached. Raise the cap in the provider's Limits, or wait for the next month."

    limits!(ctx, ctx.provider, %{"cap" => 5})
    spent!(ctx, ctx.provider, "4.50")
    assert {:error, ^held} = Call.text(ask(ctx))
    assert decision(ctx) == :capped

    fallback!(ctx)
    limits!(ctx, ctx.other, %{"cap" => 3})
    spent!(ctx, ctx.other, "2.50")
    assert {:error, ^held} = Call.text(ask(ctx))
    assert decision(ctx) == :capped
    Enum.each([ctx.first, ctx.second], &refute_asked/1)
  end

  test "at a cap that stops or asks, a call stops though the job has a fallback", ctx do
    fallback!(ctx)
    spent!(ctx, ctx.provider, "4.50")

    for at_cap <- ["stop", "ask"] do
      limits!(ctx, ctx.provider, %{"cap" => 5, "at_cap" => at_cap})
      assert {:error, "Held: " <> _said} = Call.text(ask(ctx))
      assert decision(ctx) == :capped
    end

    Enum.each([ctx.first, ctx.second], &refute_asked/1)
  end

  test "a step of a run may wait for room only at a cap that asks", ctx do
    spent!(ctx, ctx.provider, "4.50")
    %{id: id} = ctx.provider
    step = %{step_run_id: Ecto.UUID.generate()}

    limits!(ctx, ctx.provider, %{"cap" => 5, "at_cap" => "ask"})

    assert {:held, %{id: ^id, amount: amount, said: "Held: " <> _said}} =
             Call.text(ask(ctx, step))

    assert Decimal.equal?(amount, 1)

    for at_cap <- ["stop", "fallback"] do
      limits!(ctx, ctx.provider, %{"cap" => 5, "at_cap" => at_cap})
      assert {:error, "Held: " <> _said} = Call.text(ask(ctx, step))
    end

    limits!(ctx, ctx.provider, %{"cap" => 5, "at_cap" => "ask"})
    assert {:error, "Stopped: " <> _why} = Call.text(ask(ctx, Map.put(step, :max_tokens, 501)))
    refute_asked(ctx.first)
  end

  test "another provider's spend of the same kind and last month's do not count", ctx do
    limits!(ctx, ctx.provider, %{"cap" => 5, "at_cap" => "stop"})
    spent!(ctx, ctx.other, "50.00")
    before = ctx.site.id |> Spend.days(:month) |> then(&Date.add(&1.first, -1))

    usage!(ctx.site,
      provider: ctx.provider.kind,
      provider_id: ctx.provider.id,
      cost: "50",
      day: before
    )

    AI.expect_call(ctx.first, answer("Hi"))
    assert {:ok, %{model: "one"}} = Call.text(ask(ctx))
    provider_id = ctx.provider.id

    assert [%{provider_id: ^provider_id}] =
             Usage
             |> Ash.Query.filter(model == "one")
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "the budgets are asked first", ctx do
    fallback!(ctx)
    limits!(ctx, ctx.provider, %{"cap" => 5})
    spent!(ctx, ctx.provider, "4.50")
    budget!(ctx.site, cap: 5)

    assert {:error, "Held: the site's budget of the month is spent."} = Call.text(ask(ctx))
    assert decision(ctx) == :stop
  end

  test "those who set up the providers hear it once a month, and again of a new cap", ctx do
    ref = watch_telemetry([BudgetGate.capped_event()])
    limits!(ctx, ctx.provider, %{"cap" => 5, "at_cap" => "stop"})
    spent!(ctx, ctx.provider, "5.00")
    for _call <- 1..2, do: Call.text(ask(ctx))

    provider_id = ctx.provider.id
    assert_received {_event, ^ref, _measured, %{provider_id: ^provider_id, at_cap: :stop}}
    refute_received {[:mishka_cms, :automation_provider, :capped], ^ref, _measured, _meta}

    heard = fn ->
      Notification
      |> Ash.Query.filter(user_id == ^ctx.admin.id and type == "automation:provider:capped")
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.map(& &1.body)
    end

    said =
      "#{ctx.provider.name}: its cap of $5 a month is reached. Calls to it stop until the cap is raised or the month ends."

    assert heard.() == [said]

    limits!(ctx, ctx.provider, %{"cap" => 4, "at_cap" => "stop"})
    Call.text(ask(ctx))
    assert length(heard.()) == 2
  end

  test "two queries more with a cap, none without", ctx do
    data = fn ->
      {:ok, chosen} = MishkaAutomation.AI.Models.for_job(ctx.site.id, "default")
      {:ok, request} = Call.Request.builder(ask(ctx))

      Map.merge(Map.take(chosen, [:provider, :model, :fallback]), %{
        request: request,
        site_id: ctx.site.id,
        job: "default",
        fall_back: nil,
        stop: nil
      })
    end

    gate = fn ->
      given = data.()
      {{:reply, _same}, tables} = queries(fn -> BudgetGate.call(given) end)
      Enum.reject(tables, &is_nil/1)
    end

    assert gate.() == ["mishka_automation_budgets"]
    limits!(ctx, ctx.provider, %{"cap" => 100})

    assert gate.() == [
             "mishka_automation_budgets",
             "mishka_automation_model_providers",
             "mishka_automation_spend_holds",
             "mishka_automation_usage_days",
             "mishka_automation_spend_holds"
           ]
  end

  test "calls at once never pass it together", ctx do
    limits!(ctx, ctx.provider, %{"cap" => 10, "at_cap" => "stop"})
    spent!(ctx, ctx.provider, "7.00")
    AIStandIn.add!(ctx.first, for(_call <- 1..6, do: {:hold, answer("Hi")}))
    port = ctx.first.port
    tasks = for _call <- 1..6, do: Task.async(fn -> Call.text(ask(ctx)) end)

    decisions = for _call <- 1..6, do: decision(ctx)
    assert Enum.frequencies(decisions) == %{go: 3, capped: 3}

    for _call <- 1..3 do
      assert_receive {:ai_stand_in_held, ^port, pid}
      AIStandIn.release(pid)
    end

    results = Task.await_many(tasks)
    assert Enum.count(results, &match?({:ok, _answer}, &1)) == 3
    spent = Spend.spent_by_providers(ctx.site.id, [ctx.provider.id])
    assert Decimal.equal?(spent[ctx.provider.id], 10)
  end
end
