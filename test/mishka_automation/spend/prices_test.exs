# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.PricesTest do
  @moduledoc """
  The models' price list refreshed from the public one (#37, `MishkaAutomation.Spend.Prices`): a
  price that changed holds from then on in a call's cost, its worst case and the models offered;
  one a person typed stays; the request names nothing of the site; and a refresh that fails, or a
  list that is wrong, changes no price and says when.
  """
  # The list is one setting of the node, read from the core's memory.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  import ExUnit.CaptureLog

  alias MishkaAutomation.AI.Provider
  alias MishkaAutomation.{PriceList, Spend}
  alias MishkaAutomation.Spend.Prices
  alias MishkaCmsCore.Settings

  setup do
    on_exit(fn -> Settings.put(Prices.key(), %{}) end)

    # A model the picker offers, with a price for what it reads from its cache.
    offered = Enum.find(Provider.catalog(:openai), &(&1.price_in > 0 and &1.price_cache_read > 0))
    {:ok, %{cost: listed}} = LLMDB.model(:openai, offered.id)
    %{site: create_site!(), model: offered.id, listed: listed}
  end

  defp list(ctx, cost), do: %{"openai" => %{"models" => %{ctx.model => %{"cost" => cost}}}}

  defp answers(list) do
    test = self()

    stub_net(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:asked, conn, body})
      Req.Test.json(conn, list)
    end)
  end

  # As if the last refresh was yesterday's, so the next one asks again.
  defp yesterday! do
    kept = Settings.get(Prices.key(), %{})
    at = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.to_iso8601()
    {:ok, _kept} = Settings.put(Prices.key(), %{kept | "at" => at})
  end

  test "a changed price holds in a call's cost, its listing and the models offered; the rest stay",
       ctx do
    answers(list(ctx, %{"input" => 1.5, "output" => ctx.listed.output, "cache_read" => 0.5}))
    ref = watch_telemetry([Prices.refreshed_event()])

    assert %{at: %DateTime{}, failed_at: nil} = Prices.refresh()
    assert_received {_event, ^ref, %{changed: 1}, %{outcome: :ok}}

    usage = usage!(ctx.site, provider: "openai", model: ctx.model, tokens_in: 1_000_000)
    assert Decimal.equal?(usage.cost, "1.5")
    assert usage.cost_from == :price_list

    %{cost: cost} = Spend.listing("openai:#{ctx.model}")
    assert Decimal.equal?(cost.input, "1.5")
    assert Decimal.equal?(cost.cache_read, "0.5")
    assert Decimal.equal?(cost.output, Decimal.from_float(ctx.listed.output / 1))

    offered = Enum.find(Provider.catalog(:openai), &(&1.id == ctx.model))
    assert %{price_in: 1.5, price_cache_read: 0.5} = offered
    assert offered.price_out == ctx.listed.output
  end

  test "the request is one GET of the whole list: no key, no site, no model", ctx do
    answers(list(ctx, %{"input" => 1.5}))
    Prices.refresh()

    assert_received {:asked, conn, ""}
    assert {conn.method, conn.host, conn.request_path} == {"GET", "models.dev", "/api.json"}
    assert conn.query_string == ""
    sent = inspect(conn.req_headers)
    refute Enum.any?(~w(authorization cookie x-api-key referer), &(sent =~ &1))
    refute sent =~ ctx.site.id
    refute_received {:asked, _conn, _body}
  end

  test "a price a person typed is left as it is", ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    opts = [actor: admin, tenant: ctx.site.id]

    model_provider!("openai", [ctx.model], opts)
    [row] = Ash.read!(MishkaAutomation.Model, opts)
    row = Ash.update!(row, %{price_in: "7", price_out: "9"}, [action: :update] ++ opts)

    answers(list(ctx, %{"input" => 1.5, "output" => 2.5}))
    Prices.refresh()

    kept = Ash.get!(MishkaAutomation.Model, row.id, opts)
    assert {kept.price_in, kept.price_out} == {row.price_in, row.price_out}
    assert Decimal.equal?(kept.price_in, 7)
  end

  test "a refresh that fails keeps the last good prices and says when it failed", ctx do
    answers(list(ctx, %{"input" => 1.5}))
    %{at: _now} = Prices.refresh()
    yesterday!()
    %{at: good} = Prices.state()

    stub_net(&(&1 |> Plug.Conn.put_status(503) |> Req.Test.json(%{"error" => "down"})))

    log =
      capture_log(fn ->
        assert %{at: ^good, failed_at: %DateTime{}} = Prices.refresh()
      end)

    assert log =~ "the price list was not refreshed: it answered 503"
    usage = usage!(ctx.site, provider: "openai", model: ctx.model, tokens_in: 1_000_000)
    assert Decimal.equal?(usage.cost, "1.5")
  end

  @tag :capture_log
  test "a list of nothing this install knows is a failed refresh, not an empty one" do
    answers(%{"someone" => %{"models" => %{"x" => %{"cost" => %{"input" => 1}}}}})
    assert %{at: nil, failed_at: %DateTime{}} = Prices.refresh()
  end

  test "a price that is no number, below zero or free for a priced model is not taken", ctx do
    answers(list(ctx, %{"input" => 0, "output" => "2", "cache_read" => -1, "cache_write" => 3}))
    assert %{failed_at: nil} = Prices.refresh()

    %{cost: cost} = Spend.listing("openai:#{ctx.model}")
    assert Decimal.equal?(cost.input, Decimal.from_float(ctx.listed.input / 1))
    assert Decimal.equal?(cost.output, Decimal.from_float(ctx.listed.output / 1))
    assert Decimal.equal?(cost.cache_read, Decimal.from_float(ctx.listed.cache_read / 1))
    assert Decimal.equal?(cost.cache_write, 3)
  end

  test "pressed again within a minute it asks nothing", ctx do
    answers(list(ctx, %{"input" => 1.5}))
    first = Prices.refresh()
    assert_received {:asked, _conn, _body}
    assert Prices.refresh() == first
    refute_received {:asked, _conn, _body}
  end

  test "the day's job refreshes it; only a reader of the spend runs it by hand", ctx do
    answers(list(ctx, %{"input" => 1.5}))

    assert %{success: 1} =
             AshOban.Test.schedule_and_run_triggers({PriceList, :refresh},
               scheduled_actions?: true
             )

    assert %{at: %DateTime{}} = Prices.state()

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

    assert {:ok, %{failed_at: nil}} = MishkaAutomation.refresh_prices(actor: reader)

    outsider = create_user_with_permissions!(["admin:dashboard:blog:*"], site_id: ctx.site.id)
    assert {:error, %Ash.Error.Forbidden{}} = MishkaAutomation.refresh_prices(actor: outsider)
    assert {:error, %Ash.Error.Forbidden{}} = MishkaAutomation.refresh_prices()
  end

  test "an install with no list to read refreshes nothing and reports no failure", ctx do
    Application.put_env(:mishka_automation, Prices, url: false)
    on_exit(fn -> Application.delete_env(:mishka_automation, Prices) end)
    answers(list(ctx, %{"input" => 1.5}))

    assert Prices.refresh() == :off
    assert Prices.state() == %{at: nil, failed_at: nil}
    refute_received {:asked, _conn, _body}
  end
end
