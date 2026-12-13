# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRealTest do
  @moduledoc """
  What the MCP hub's pages say is read from where the hub keeps it, never typed: how long the log
  keeps a call, the limits of a server's kind and how often the hub asks it; the Clients card's
  tabs Connected now and All, each at most four clients, counted, with a link on the same filter.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.{HubCall, HubServer}

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
    |> String.replace(~r/\s+/, " ")
  end

  defp call!(ctx, attrs \\ %{}) do
    Ash.Seed.seed!(
      HubCall,
      Map.merge(
        %{
          site_id: ctx.site.id,
          client_id: ctx.key.id,
          group: "read",
          tool: "blog:blog_post:read",
          outcome: :ok,
          ms: 12
        },
        attrs
      )
    )
  end

  defp server!(ctx, attrs \\ %{}) do
    Ash.Seed.seed!(
      HubServer,
      Map.merge(
        %{
          site_id: ctx.site.id,
          name: "Tracker #{System.unique_integer([:positive])}",
          url: "https://tracker.example.com/mcp",
          auth: "oauth",
          prefix: "tracker#{System.unique_integer([:positive])}",
          health: :healthy,
          tools: [%{"name" => "list"}]
        },
        attrs
      )
    )
  end

  describe "how long the log keeps a call" do
    test "the nightly forget drops a call older than the kept days and keeps a younger one",
         ctx do
      days = HubCall.keep_days()
      old = call!(ctx, %{inserted_at: DateTime.add(DateTime.utc_now(), -(days + 1), :day)})
      young = call!(ctx, %{inserted_at: DateTime.add(DateTime.utc_now(), -(days - 1), :day)})

      AshOban.Test.schedule_and_run_triggers({HubCall, :forget})

      kept = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false) |> Enum.map(& &1.id)
      assert young.id in kept
      refute old.id in kept
    end

    test "a call's drawer and a client's page say the same kept days and what the log holds",
         ctx do
      days = HubCall.keep_days()
      call = call!(ctx)

      {:ok, hub, _html} = open_hub(ctx.site_admin_conn)
      render_click(hub, "hub_call_open", %{"id" => call.id})
      drawer = text(hub, "[data-testid=hub-drawer-call]")
      assert drawer =~ "only short identifiers"
      assert drawer =~ "kept #{days} days"

      {:ok, client, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key)
      does = text(client, "[data-testid=hub-client-overview]")
      assert does =~ "Kept #{days} days, with short identifiers"
      refute does =~ "with inputs and answers"

      {:ok, calls, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "calls")
      assert text(calls, "[data-testid=hub-client-calls]") =~ "Kept #{days} days."
    end
  end

  describe "one outside server's page" do
    test "Limits and safety names its kind's largest answer and most tools", ctx do
      server = server!(ctx)
      limits = Servers.limits(server)
      assert is_integer(limits.max_bytes) and is_integer(limits.max_tools)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "safety")
      safety = text(view, "[data-testid=hub-server-safety]")

      assert safety =~ "Largest answer #{div(limits.max_bytes, 1_048_576)} MiB"
      assert safety =~ "Most tools it reads #{limits.max_tools} tools"
    end

    test "a kind that sets no limits shows none", ctx do
      assert Servers.limits(%{kind: "no-such-kind"}) == %{max_bytes: nil, max_tools: nil}
      server = server!(ctx, %{kind: "no-such-kind"})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "safety")
      refute text(view, "[data-testid=hub-server-safety]") =~ "Largest answer"
    end

    test "its checks say how often the hub asks it, as the check job runs", ctx do
      server = server!(ctx)
      minutes = HubServer.check_minutes()
      cron = AshOban.Info.oban_trigger(HubServer, :check).scheduler_cron
      assert cron == "*/#{minutes} * * * *"

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)
      checks = text(view, "[data-testid=hub-server-checks]")
      assert checks =~ ((minutes == 1 && "every minute") || "every #{minutes} minutes")

      {:ok, calls, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "calls")
      assert text(calls, "[data-testid=hub-server-calls]") =~ "Kept #{HubCall.keep_days()} days."
    end
  end

  describe "the hub's Clients card" do
    defp used!(client, attrs), do: Ash.Seed.update!(client, attrs)

    defp card_rows(view, table) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("##{table} [data-testid=hub-client-row]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked()))
    end

    defp named?(row, name), do: row =~ ~r/(^|\s)#{name}(\s|$)/

    test "Connected now holds at most four clients that call, counted, and its link keeps the filter",
         ctx do
      now = DateTime.utc_now()

      for n <- 1..5,
          do:
            ctx
            |> hub_key!(name: "on-#{n}")
            |> used!(%{last_used_at: DateTime.add(now, -n, :second)})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert text(view, "[data-testid=hub-clients-view-connected]") =~ "Connected now 5"
      assert text(view, "[data-testid=hub-clients-view-all]") =~ "All 6"

      rows = card_rows(view, "hub-clients-connected")
      assert length(rows) == 4
      refute Enum.any?(rows, &named?(&1, "ci-read"))

      link = element(view, "[data-testid=hub-clients-all]")
      assert render(link) =~ "clients?state=connected"
      assert text(view, "[data-testid=hub-clients-all]") =~ "See all 5 clients connected now"
    end

    test "All lists the keys that still work first, then the rest, at most four", ctx do
      now = DateTime.utc_now()

      ctx
      |> hub_key!(name: "works-old")
      |> used!(%{last_used_at: DateTime.add(now, -3600, :second)})

      ctx
      |> hub_key!(name: "revoked-new")
      |> used!(%{last_used_at: now, revoked_at: now, revoked_why: "lost"})

      ctx
      |> hub_key!(name: "ended-new")
      |> used!(%{
        last_used_at: DateTime.add(now, -1, :second),
        ends_at: DateTime.add(now, -60, :second)
      })

      ctx
      |> hub_key!(name: "ended-older")
      |> used!(%{
        last_used_at: DateTime.add(now, -2, :second),
        ends_at: DateTime.add(now, -60, :second)
      })

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, clients: "all")

      assert [first, second, third, fourth] = card_rows(view, "hub-clients-latest")
      assert named?(first, "works-old")
      assert named?(second, "ci-read")
      assert named?(third, "revoked-new")
      assert named?(fourth, "ended-new")

      assert text(view, "[data-testid=hub-clients-view-all]") =~ "All 5"
      refute render(element(view, "[data-testid=hub-clients-all]")) =~ "?state="
      assert text(view, "[data-testid=hub-clients-all]") =~ "See all 5 clients"
    end

    test "a press on a tab switches the list, and Connected now says so when none calls", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert text(view, "[data-testid=hub-clients]") =~ "No client connected now"
      refute has_element?(view, "[data-testid=hub-clients-all]")

      view |> element("[data-testid=hub-clients-view-all]") |> render_click()
      render_async(view)
      assert_patch(view, "/admin/dashboard/automation/hub?clients=all")
      assert [row] = card_rows(view, "hub-clients-latest")
      assert named?(row, "ci-read")
    end
  end
end
