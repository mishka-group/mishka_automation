# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.RecordTest do
  use MishkaAutomation.Test.Case, async: false
  use ExUnitProperties

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.{Events, Spend, Usage, UsageDay}

  defmodule Heard do
    @moduledoc false
    def call(%{usage: usage} = data) do
      send(:persistent_term.get({__MODULE__, :test}), {:spend_heard, usage.id})
      {:reply, data}
    end
  end

  setup :automation_site

  defp lines(site), do: Ash.read!(UsageDay, tenant: site.id, authorize?: false)
  defp rows(site), do: Ash.read!(Usage, tenant: site.id, authorize?: false)

  test "digest/1 answers one for the same parts, another for the same letters cut elsewhere" do
    assert Spend.digest(["a", "b"]) == Spend.digest(["a", "b"])
    refute Spend.digest(["a", "b"]) in [Spend.digest(["ab"]), Spend.digest(["b", "a"])]
  end

  describe "record/1" do
    test "a call written twice by one key counts once, and its day line is right", ctx do
      call = [
        key: "run-1:fetch:1:0:0",
        provider: "openai",
        model: "gpt-5-mini",
        tokens_in: 1_000,
        tokens_out: 200,
        cost: "0.25"
      ]

      assert %Usage{} = first = usage!(ctx.site, call)
      assert :duplicate = usage!(ctx.site, call)
      assert :duplicate = usage!(ctx.site, Keyword.put(call, :cost, "9.00"))

      assert [%Usage{id: id}] = rows(ctx.site)
      assert id == first.id

      assert [line] = lines(ctx.site)
      assert line.calls == 1
      assert line.tokens_in == 1_000
      assert line.tokens_out == 200
      assert Decimal.equal?(line.cost, "0.25")
      assert line.day == Spend.today(ctx.site.id)
    end

    test "calls of one day, model and workflow add up on one line", ctx do
      workflow_id = Ecto.UUID.generate()

      for cost <- ["0.10", "0.20", "0.30"],
          do: usage!(ctx.site, workflow_id: workflow_id, model: "m", tokens_in: 10, cost: cost)

      usage!(ctx.site, workflow_id: workflow_id, model: "other", cost: "1.00")

      lines = ctx.site |> lines() |> Map.new(&{&1.model, &1})
      assert lines["m"].calls == 3
      assert lines["m"].tokens_in == 30
      assert Decimal.equal?(lines["m"].cost, "0.60")
      assert lines["other"].calls == 1
    end

    test "one write is two queries, the row and its day line; a cost adds the gate's one read of the budgets",
         ctx do
      written = ["mishka_automation_usages", "mishka_automation_usage_days"]

      for {cost, read} <- [{"0", []}, {"0.01", ["mishka_automation_budgets"]}] do
        {%Usage{}, tables} = queries(fn -> usage!(ctx.site, cost: cost) end)
        assert Enum.reject(tables, &is_nil/1) == written ++ read
      end
    end

    test "the day is the site's day, and a day of its own is kept", ctx do
      at = ~U[2026-11-30 23:30:00Z]
      assert %Usage{day: day} = usage!(ctx.site, at: at)
      assert day == Spend.today(ctx.site.id, at)

      assert %Usage{day: ~D[2026-10-01]} = usage!(ctx.site, day: ~D[2026-10-01])
    end

    test "with no cost given, the model's price list prices the tokens", ctx do
      {:ok, model} = LLMDB.model("openai:gpt-4o-mini")

      usage =
        usage!(ctx.site,
          provider: "openai",
          model: "gpt-4o-mini",
          tokens_in: 1_000_000,
          tokens_out: 1_000_000
        )

      assert usage.cost_from == :price_list

      want =
        Decimal.add(
          Decimal.from_float(model.cost.input / 1),
          Decimal.from_float(model.cost.output / 1)
        )

      assert Decimal.equal?(Decimal.round(usage.cost, 6), Decimal.round(want, 6))
    end

    test "a kind of token the price list has no price for leaves the priced ones counted", ctx do
      {:ok, %{cost: prices}} = LLMDB.model("openai:gpt-4o-mini")
      refute Map.has_key?(prices, :cache_write)

      usage =
        usage!(ctx.site,
          provider: "openai",
          model: "gpt-4o-mini",
          tokens_in: 1_000_000,
          cache_read: 1_000_000,
          cache_write: 1_000
        )

      assert usage.cost_from == :partial
      want = Decimal.from_float((prices.input + prices.cache_read) / 1)
      assert Decimal.equal?(Decimal.round(usage.cost, 6), Decimal.round(want, 6))
      assert_spent(ctx.site, :site, :day, usage.cost)
    end

    test "what is written to the cache for an hour has its own price, and the row holds all of it",
         ctx do
      {:ok, %{cost: prices}} = LLMDB.model("anthropic:claude-haiku-5-5")
      million = 1_000_000
      written = [provider: "anthropic", model: "claude-haiku-5-5", cache_write: 2 * million]

      usage = usage!(ctx.site, [{:cache_write_hour, million} | written])
      want = Decimal.from_float(prices.cache_write + 2.0 * prices.input)
      assert usage.cost_from == :price_list and usage.cache_write == 2 * million
      assert Decimal.equal?(Decimal.round(usage.cost, 6), Decimal.round(want, 6))
    end

    test "a cost that is not a number is refused, like a negative one, and nothing is kept",
         ctx do
      for cost <- ["abc", "1.5x", "-1"] do
        assert {:error, %Ash.Error.Invalid{}} =
                 Spend.record(%{
                   site_id: ctx.site.id,
                   key: "bad-#{cost}",
                   kind: :model,
                   cost: cost
                 })
      end

      assert rows(ctx.site) == []
      assert lines(ctx.site) == []

      assert {:ok, %Usage{}} =
               Spend.record(%{site_id: ctx.site.id, key: "ok", kind: :model, cost: "0.25"})
    end

    test "a model the price list does not know costs nothing, and says so", ctx do
      usage = usage!(ctx.site, provider: "nowhere", model: "unknown-model", tokens_in: 500)
      assert Decimal.equal?(usage.cost, 0)
      assert usage.cost_from == :none
    end

    test "the person a call counts against is who started its run", ctx do
      person = ctx.admin.id
      assert usage!(ctx.site, started_by_kind: :person, started_by_id: person).person_id == person
      assert usage!(ctx.site, started_by_kind: :bot, started_by_id: person).person_id == nil
    end

    test "each kept row is told once: the topic, telemetry and the plugin event", ctx do
      :persistent_term.put({Heard, :test}, self())
      on_exit(fn -> :persistent_term.erase({Heard, :test}) end)
      plug_in(Events.spend_recorded(), Heard)
      ref = watch_telemetry([Spend.recorded_event()])
      follow_spend(ctx.site)

      usage = usage!(ctx.site, key: "told", cost: "0.50", tokens_in: 7)
      id = usage.id
      site_id = ctx.site.id

      assert %Usage{id: ^id} = assert_spend(ctx.site)

      assert_receive {[:mishka_cms, :automation_spend, :recorded], ^ref,
                      %{cost: 0.5, tokens_in: 7}, %{usage_id: ^id, site_id: ^site_id}}

      assert_receive {:spend_heard, ^id}

      assert :duplicate = usage!(ctx.site, key: "told", cost: "0.50")
      [topic] = MishkaAutomation.Topics.spend(site_id)
      refute_received %Phoenix.Socket.Broadcast{topic: ^topic}
      refute_received {[:mishka_cms, :automation_spend, :recorded], ^ref, _, _}
      refute_received {:spend_heard, _}
    end

    test "a person never writes a usage row", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Usage
               |> Ash.Changeset.for_create(
                 :record,
                 %{key: "k", kind: :model, day: Date.utc_today()},
                 opts(ctx)
               )
               |> Ash.create()
    end

    property "a day line is the sum of its rows" do
      check all(
              costs <- list_of(integer(0..10_000), min_length: 1, max_length: 12),
              max_runs: 15
            ) do
        site = create_site!()

        for cents <- costs,
            do:
              usage!(site,
                model: "m",
                tokens_in: cents,
                cost: Decimal.new(cents) |> Decimal.div(100)
              )

        assert [line] = lines(site)

        {calls, total} =
          Enum.reduce(costs, {0, 0}, fn cents, {n, sum} -> {n + 1, sum + cents} end)

        assert line.calls == calls
        assert line.tokens_in == total
        assert Decimal.equal?(line.cost, Decimal.div(Decimal.new(total), 100))
      end
    end
  end

  describe "spent/3" do
    test "a scope's spend in a month, a day and a range is one read", ctx do
      workflow_id = Ecto.UUID.generate()
      month!(ctx.site, until: ~D[2026-11-30], cost: "2.00", workflow_id: workflow_id)
      usage!(ctx.site, day: ~D[2026-11-30], cost: "5.00")
      usage!(ctx.site, day: ~D[2026-12-01], cost: "7.00", workflow_id: workflow_id)

      {spent, tables} =
        queries(fn ->
          Spend.spent(ctx.site.id, {:workflow, workflow_id}, {:month, ~D[2026-11-12]})
        end)

      assert Decimal.equal?(spent, "60.00")
      assert tables == ["mishka_automation_usage_days"]

      assert_spent(ctx.site, :site, {:month, ~D[2026-11-01]}, "65.00")
      assert_spent(ctx.site, :site, {:day, ~D[2026-11-30]}, "7.00")

      assert_spent(
        ctx.site,
        {:workflow, workflow_id},
        Date.range(~D[2026-11-30], ~D[2026-12-01]),
        "9.00"
      )

      assert_spent(ctx.site, {:person, Ecto.UUID.generate()}, {:month, ~D[2026-11-01]}, 0)
    end

    test "another site's spend is never counted", ctx do
      other = create_site!()
      usage!(other, cost: "3.00")
      usage!(ctx.site, cost: "1.00")

      assert_spent(ctx.site, :site, :day, "1.00")
      assert_spent(other, :site, :day, "3.00")
    end
  end

  describe "state/2 and projection/2" do
    test "a month's budget is On track, Near limit and Held at its lines", ctx do
      budget = budget!(ctx.site, actor: ctx.admin, cap: 100)

      assert Spend.state(budget, Decimal.new("79.99")) == :on_track
      assert Spend.state(budget, Decimal.new(80)) == :near_limit
      assert Spend.state(budget, Decimal.new("99.99")) == :near_limit
      assert Spend.state(budget, Decimal.new(100)) == :held
      assert Spend.state(budget, Decimal.new(140)) == :held
    end

    test "a day's budget stands by what its day spent", ctx do
      budget = budget!(ctx.site, actor: ctx.admin, period: :day, cap: 10, warn_at: 50)
      usage!(ctx.site, day: ~D[2026-11-11], cost: "9.00")
      usage!(ctx.site, day: ~D[2026-11-12], cost: "4.00")

      assert Spend.state(budget, Spend.spent(ctx.site.id, :site, {:day, ~D[2026-11-12]})) ==
               :on_track

      assert Spend.state(budget, Spend.spent(ctx.site.id, :site, {:day, ~D[2026-11-11]})) ==
               :near_limit

      usage!(ctx.site, day: ~D[2026-11-11], cost: "1.00")
      assert Spend.state(budget, Spend.spent(ctx.site.id, :site, {:day, ~D[2026-11-11]})) == :held
    end

    test "the month's projection keeps the pace so far" do
      assert Decimal.equal?(Spend.projection(Decimal.new(10), ~D[2026-11-01]), "300.00")
      assert Decimal.equal?(Spend.projection(Decimal.new(200), ~D[2026-11-12]), "500.00")
      assert Decimal.equal?(Spend.projection(Decimal.new(10), ~D[2026-11-30]), "10.00")
      assert Decimal.equal?(Spend.projection(Decimal.new(0), ~D[2026-02-14]), "0.00")
    end
  end
end
