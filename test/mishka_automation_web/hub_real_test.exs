# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRealTest do
  @moduledoc """
  What the MCP hub's pages say is read from where the hub keeps it, never typed: how long the log
  keeps a call, the limits of a server's kind and how often the hub asks it.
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
end
