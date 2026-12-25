# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubServerTabsTest do
  @moduledoc """
  What the tabs of one server of the hub do (#66): the Calls tab's filter and its counts, the call
  drawer, Change the limits, who added the server, the kind of a local program behind a bridge,
  what an agent may do with each tool; and an inside server's own page, which has nothing to edit.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{Catalog, Servers}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, HubServer}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaCmsCore.Accounts.AdminSite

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
          tools: [%{"name" => "list"}, %{"name" => "close"}]
        },
        attrs
      )
    )
  end

  defp call!(site_id, tool, outcome, attrs \\ %{}) do
    Ash.Seed.seed!(
      HubCall,
      Map.merge(%{site_id: site_id, group: "all", tool: tool, outcome: outcome, ms: 40}, attrs)
    )
  end

  defp rows(view),
    do:
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("[data-testid=hub-call-row]")
      |> Enum.count()

  defp pick(view, tab, word) do
    view |> element("[data-testid=#{tab}-view-#{word}]") |> render_click()
    render_async(view)
  end

  defp count(view, tab, word),
    do: view |> element("[data-testid=#{tab}-view-#{word}]") |> render() |> digits()

  defp digits(html) do
    text = html |> LazyHTML.from_fragment() |> LazyHTML.text()
    [number] = Regex.run(~r/\d+/, text)
    String.to_integer(number)
  end

  describe "the Calls tab" do
    test "keeps to the server's calls, and each filter shows as many as its count says", ctx do
      server = server!(ctx)
      tool = "outside:" <> server.prefix <> ":list"
      for _n <- 1..3, do: call!(ctx.site.id, tool, :ok)
      call!(ctx.site.id, tool, :refused, %{reason: "never"})
      call!(ctx.site.id, tool, :failed)
      call!(ctx.site.id, "blog:blog_post:read", :ok)

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, view, _html} = open_hub(conn, :server, server, tab: "calls")
        assert rows(view) == 5

        for {word, shown} <- [{"ok", 3}, {"asked", 0}, {"not_done", 2}, {"all", 5}] do
          pick(view, "hub-server-calls", word)
          assert {word, rows(view)} == {word, shown}
          assert {word, count(view, "hub-server-calls", word)} == {word, shown}
        end
      end
    end

    test "on All sites it leaves out another site's server of the same prefix", ctx do
      server = server!(ctx)
      other = create_site!()
      twin = server!(%{site: other}, %{prefix: server.prefix})
      tool = "outside:" <> server.prefix <> ":list"
      call!(ctx.site.id, tool, :ok)
      for _n <- 1..2, do: call!(other.id, tool, :ok)

      :ok = AdminSite.keep(ctx.master, AdminSite.all())

      for {row, shown} <- [{server, 1}, {twin, 2}] do
        {:ok, view, _html} = open_hub(ctx.master_conn, :server, row, tab: "calls")
        assert rows(view) == shown
        assert count(view, "hub-server-calls", "all") == shown
      end
    end

    test "says a call's time in the site's zone, with the day of an earlier one", ctx do
      {:ok, _saved} =
        MishkaCmsCore.Settings.put("automation.triggers.timezone", "Asia/Tokyo",
          site_id: ctx.site.id
        )

      server = server!(ctx)
      tool = "outside:" <> server.prefix <> ":list"
      today = DateTime.now!("Asia/Tokyo") |> DateTime.to_date()
      earlier = DateTime.new!(Date.add(today, -3), ~T[00:30:00.000000], "Asia/Tokyo")
      at = DateTime.shift_zone!(earlier, "Etc/UTC")
      old = call!(ctx.site.id, tool, :ok, %{inserted_at: at})

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, view, _html} = open_hub(conn, :server, server, tab: "calls")
        said = Calendar.strftime(earlier, "%-d %b 00:30")
        assert has_element?(view, "[data-testid=hub-call-time]", said)
        assert has_element?(view, "[data-testid=hub-server-calls-zone]", "Asia/Tokyo")

        render_click(view, "hub_call_open", %{"id" => old.id})
        said = Calendar.strftime(earlier, "%-d %b %Y, 00:30:00")
        assert has_element?(view, "[data-testid=hub-drawer-call]", said)
      end

      now = Cells.time_text(%{inserted_at: DateTime.utc_now()}, "Asia/Tokyo")
      assert now =~ ~r/^\d\d:\d\d:\d\d$/
    end

    test "a press on a call opens it in the drawer", ctx do
      server = server!(ctx)
      call = call!(ctx.site.id, "outside:" <> server.prefix <> ":list", :ok)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "calls")

      render_click(view, "hub_call_open", %{"id" => call.id})
      assert has_element?(view, "[data-testid=hub-drawer-call]", "list")
    end
  end

  describe "how it stands" do
    test "failures the hub still calls through are said in the badge as in the band", ctx do
      server = server!(ctx, %{failures: 2})

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, view, _html} = open_hub(conn, :server, server)

        assert has_element?(
                 view,
                 "[data-testid=hub-server-health][data-health=failing]",
                 "2 failures in a row"
               )

        assert has_element?(view, "[data-testid=hub-server-banner][data-tone=failing]")

        {:ok, hub, _html} = open_hub(conn)

        assert has_element?(
                 hub,
                 "[data-testid=hub-outside-row] [data-testid=hub-server-health]",
                 "2 failures in a row"
               )
      end
    end

    test "a pause with no reason says none, and Turn it on takes its Undo away", ctx do
      server = server!(ctx)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)

      view |> element("[data-testid=hub-server-head-pause]") |> render_click()
      render_submit(view, "question_confirm", %{})
      assert has_element?(view, "[data-testid=hub-server-banner][data-tone=paused]")
      refute has_element?(view, "[data-testid=hub-server-banner-why]")
      assert has_element?(view, "[data-role=gervaz-toast-undo]")

      view |> element("[data-testid=hub-server-turn-on]") |> render_click()
      refute has_element?(view, "[data-role=gervaz-toast-undo]")
    end
  end

  describe "Change the limits" do
    test "saves only the limits, and the tools are not read again", ctx do
      server = server!(ctx, %{tools_read_at: DateTime.utc_now()})

      for {conn, calls} <- [{ctx.site_admin_conn, "90"}, {ctx.master_conn, "120"}] do
        {:ok, view, _html} = open_hub(conn, :server, server, tab: "safety")
        view |> element("[data-testid=hub-server-limits-change]") |> render_click()
        assert has_element?(view, "#hub-server-limits-window", words(server.name))

        view
        |> form("#hub-server-limits-window form", %{
          "form" => %{"calls_a_minute" => calls, "stop_after" => "7"}
        })
        |> render_submit()

        render(view)
        read = Ash.get!(HubServer, server.id, tenant: ctx.site.id, authorize?: false)
        assert to_string(read.calls_a_minute) == calls
        assert read.stop_after == 7
        assert read.health == :healthy
        assert read.tools_read_at == server.tools_read_at

        assert has_element?(view, "[data-testid=hub-server-limits]", calls)
        refute has_element?(view, "#hub-server-limits-window form")
      end
    end

    test "a limit out of its range is not saved", ctx do
      server = server!(ctx)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "safety")
      view |> element("[data-testid=hub-server-limits-change]") |> render_click()

      view
      |> form("#hub-server-limits-window form", %{"form" => %{"stop_after" => "900"}})
      |> render_submit()

      assert has_element?(view, "#hub-server-limits-window form")
      read = Ash.get!(HubServer, server.id, tenant: ctx.site.id, authorize?: false)
      assert read.stop_after == server.stop_after
    end

    test "a removed server's limits have no button", ctx do
      server = server!(ctx, %{removed_at: DateTime.utc_now(), removed_why: "Moved away"})
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server, tab: "safety")
      refute has_element?(view, "[data-testid=hub-server-limits-change]")

      assert has_element?(
               view,
               "[data-testid=hub-server-banner][data-tone=removed]",
               "Moved away"
             )
    end
  end

  describe "what the server is" do
    test "names who added it, with a link for a master", ctx do
      server = server!(ctx, %{added_by_id: ctx.site_admin.id})

      {:ok, view, _html} = open_hub(ctx.master_conn, :server, server)
      assert has_element?(view, "[data-testid=hub-server-sub]", "added by")

      assert has_element?(
               view,
               ~s(a[data-testid=hub-server-added-by][href*="#{ctx.site_admin.id}"])
             )

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)
      assert has_element?(view, "[data-testid=hub-server-sub]", "added by")
    end

    test "a local program behind a bridge is a kind of its own", ctx do
      assert %{module: Servers.Mcp} = Enum.find(Servers.kinds(), &(&1.key == "bridge"))
      server = server!(ctx, %{kind: "bridge"})
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)

      assert has_element?(
               view,
               "[data-testid=hub-server-facts]",
               "A local program behind a bridge"
             )
    end
  end

  test "the Tools tab says what an agent may do with a tool, live from the Library", ctx do
    server = server!(ctx)
    tool = "outside:" <> server.prefix <> ":list"
    row = ~s([data-testid=hub-server-tool][data-tool="#{tool}"])
    {:ok, view, _html} = open_hub(ctx.master_conn, :server, server, tab: "tools")
    assert has_element?(view, row <> "[data-policy=ask]")

    settled(view, fn ->
      listed = Servers.listed_tool(server, tool)
      {:ok, _never} = StandIns.set_tool_policy(ctx.master, ctx.site.id, listed, :never)
    end)

    assert has_element?(view, row <> "[data-policy=never]")
  end

  describe "an inside server's page" do
    setup do
      %{tool: Enum.find(Catalog.tools(), &(&1.source != nil))}
    end

    test "opens on each tab, its calls and tools its own, for a site and for All sites", ctx do
      call!(ctx.site.id, ctx.tool.name, :ok)
      call!(ctx.site.id, "outside:nobody:list", :ok)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :site_server, ctx.tool.source)
      assert has_element?(view, "[data-testid=hub-site-server-facts]", "part of this site")
      assert has_element?(view, "[data-testid=hub-server-number-calls]", "1")

      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        {:ok, view, _html} = open_hub(conn, :site_server, ctx.tool.source, tab: "calls")
        assert rows(view) == 1
        assert count(view, "hub-server-calls", "all") == 1

        {:ok, view, _html} = open_hub(conn, :site_server, ctx.tool.source, tab: "sign_ins")

        assert has_element?(
                 view,
                 "[data-testid=hub-site-server-sign-ins]",
                 "Nothing to sign in to"
               )

        {:ok, view, _html} = open_hub(conn, :site_server, ctx.tool.source, tab: "safety")
        assert has_element?(view, "[data-testid=hub-server-kept-safe]")
      end

      :ok = AdminSite.keep(ctx.master, AdminSite.all())
      {:ok, view, _html} = open_hub(ctx.master_conn, :site_server, ctx.tool.source, tab: "calls")
      assert rows(view) == 1
      {:ok, view, _html} = open_hub(ctx.master_conn, :site_server, ctx.tool.source, tab: "tools")
      assert has_element?(view, "[data-testid=hub-server-tool]")
    end

    test "has nothing to edit, pause or remove, and says why", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :site_server, ctx.tool.source)

      for {what, why} <- [
            {"edit", "Change what its tools may do in the Library."},
            {"pause", "and cannot be paused."},
            {"remove", "It cannot be removed"}
          ] do
        pale = "[data-testid=hub-site-server-pale-#{what}][aria-disabled=true]"
        assert has_element?(view, pale)
        view |> element(pale) |> render_click()
        assert has_element?(view, "[data-role=gervaz-toast]", why)
      end
    end

    test "its number of tools is the one of its Tools tab, and its note adds up to it", ctx do
      {:ok, server} = Facts.site_server(ctx.site_admin, ctx.site.id, ctx.tool.source)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :site_server, ctx.tool.source)

      settled(view, fn ->
        tool = Tools.of(ctx.tool.name)
        {:ok, _never} = StandIns.set_tool_policy(ctx.master, ctx.site.id, tool, :never)
      end)

      tile = view |> element("[data-testid=hub-server-number-tools]") |> render() |> unmarked()

      [reads, acts, never] =
        ~r/(\d+) read, (\d+) act, (\d+) never/
        |> Regex.run(tile, capture: :all_but_first)
        |> Enum.map(&String.to_integer/1)

      assert never >= 1
      assert reads + acts + never == length(server.listed)
      assert tile =~ ~r/>\s*#{length(server.listed)}\s*</
    end

    test "a failed call shows in its health as on its row of the hub", ctx do
      call!(ctx.site.id, ctx.tool.name, :failed)
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :site_server, ctx.tool.source)
      assert has_element?(view, "[data-testid=hub-site-server-health][data-health=failing]")
    end

    test "a name no installed extension has is not here", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :site_server, "No such/server")
      assert has_element?(view, "[data-testid=hub-site-server-not-here]")
    end
  end
end
