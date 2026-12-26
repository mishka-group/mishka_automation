# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubRealTest do
  @moduledoc """
  What the MCP hub's pages say is read from where the hub keeps it, never typed: how long the log
  keeps a call, the limits of a server's kind and how often the hub asks it; the Clients card's
  tabs Connected now and All, each at most four clients, counted, with a link on the same filter;
  counts that respect the site; the ways in under Try it; a group's drawer; a client's page; a
  new key's form defaults.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Numbers, Servers}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubCall, HubClient, HubServer, HubSignIn, Tools}
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
  alias MishkaAutomationWeb.Hub.ServerCells
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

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
    test "Safety names its kind's largest answer and most tools", ctx do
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

    test "Connected now holds at most eight clients that call, counted, and its link keeps the filter",
         ctx do
      now = DateTime.utc_now()

      for n <- 1..9,
          do:
            ctx
            |> hub_key!(name: "on-#{n}")
            |> used!(%{last_used_at: DateTime.add(now, -n, :second)})

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)

      assert text(view, "[data-testid=hub-clients-view-connected]") =~ "Connected now 9"
      assert text(view, "[data-testid=hub-clients-view-all]") =~ "All 10"

      rows = card_rows(view, "hub-clients-connected")
      assert length(rows) == 8
      refute Enum.any?(rows, &named?(&1, "ci-read"))
      refute Enum.any?(rows, &named?(&1, "on-9"))

      link = element(view, "[data-testid=hub-clients-all]")
      assert render(link) =~ "clients?state=connected"
      assert text(view, "[data-testid=hub-clients-all]") =~ "See all 9 clients connected now"
    end

    test "All lists the keys that still work first, then the rest, at most eight", ctx do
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

      for n <- 1..4,
          do:
            ctx
            |> hub_key!(name: "ended-oldest-#{n}")
            |> used!(%{
              last_used_at: DateTime.add(now, -10 - n, :second),
              ends_at: DateTime.add(now, -60, :second)
            })

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :hub, nil, clients: "all")

      rows = card_rows(view, "hub-clients-latest")
      assert length(rows) == 8

      for {name, row} <-
            Enum.zip(
              ~w(works-old ci-read revoked-new ended-new ended-older ended-oldest-1 ended-oldest-2 ended-oldest-3),
              rows
            ),
          do: assert(named?(row, name))

      assert text(view, "[data-testid=hub-clients-view-all]") =~ "All 9"
      refute render(element(view, "[data-testid=hub-clients-all]")) =~ "?state="
      assert text(view, "[data-testid=hub-clients-all]") =~ "See all 9 clients"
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

  describe "counts that respect the site" do
    setup ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      # Two of the core's tools a site may set, that its admin reads of: a derived destroy is a
      # person's and locked, and a master's tool is not counted for them.
      [off, never | _rest] =
        Catalog.tools()
        |> Catalog.seen_by(ctx.site_admin)
        |> Enum.filter(&(&1.source == "Mishka CMS" and &1.risk != :person))
        |> Enum.map(& &1.name)

      {:ok, _} = StandIns.set_tool(admin, ctx.site.id, Tools.of(off), false)
      {:ok, _} = StandIns.set_tool_policy(admin, ctx.site.id, Tools.of(never), :never)
      %{off: off, never: never}
    end

    defp page_caller(ctx, read_only) do
      {:ok, caller} =
        Caller.builder(%{
          user: AccessPermissions.with_permissions(ctx.site_admin),
          site_id: ctx.site.id,
          group: "all",
          read_only: read_only
        })

      caller
    end

    test "a tool turned off or set to Never on the site is not counted, on the hub or the Library",
         ctx do
      {:ok, facts} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")

      # A site that chose nothing: All sites counts every tool, also those a site keeps for a
      # person by their own rule (a derived destroy, ADR 0026), which no site offers.
      untouched = create_site!()

      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(
          untouched.id,
          :mishka_automation,
          "0.0.1"
        )

      # Read as the same kind of person, so only the site's own choices differ.
      reader =
        create_user_with_permissions!(MishkaAutomation.Test.HubPageCase.admin_permissions(),
          site_id: untouched.id
        )

      {:ok, every} = Facts.read(reader, untouched.id, "http://localhost")

      assert facts.tools == every.tools - 2
      cms = Enum.find(facts.server_rows, &(&1.name == "Mishka CMS"))
      base = Enum.find(every.server_rows, &(&1.name == "Mishka CMS")).off
      assert cms.health == :some_off and cms.off == base + 2

      {:ok, hub, _html} = open_hub(ctx.site_admin_conn)

      assert has_element?(
               hub,
               ~s([data-testid=hub-server-row][data-server="Mishka CMS"] [data-testid=hub-server-health]),
               ~r/\b#{base + 2} tools off here/
             )

      row = ~s([data-testid=hub-server-row][data-server="Mishka CMS"])
      assert String.trim(text(hub, row <> " [data-testid=hub-server-tools]")) == "#{cms.tools}"

      assert text(hub, row <> " [data-testid=hub-server-held-back]") =~
               ~r/\b#{base + 2} turned off/

      shown =
        hub
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=hub-server-row] [data-testid=hub-server-tools]")
        |> Enum.sum_by(&(&1 |> LazyHTML.text() |> String.trim() |> String.to_integer()))

      assert shown == Enum.sum_by(facts.server_rows, & &1.tools)

      {:ok, library, _html} = live(ctx.site_admin_conn, "/admin/dashboard/automation/library")
      render_async(library)

      assert text(library, "[data-testid=library-tools-sub]") =~
               "#{facts.tools} of them, from"

      held = Enum.sum_by(every.server_rows, & &1.off) + 2
      assert text(library, "[data-testid=library-tools-held]") =~ ~r/\b#{held} more are listed/
    end

    test "a server row names each tool it holds back and why, read with the row", ctx do
      {:ok, facts} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
      cms = Enum.find(facts.server_rows, &(&1.name == "Mishka CMS"))

      assert %{why: :off} = Enum.find(cms.off_tools, &(&1.name == ctx.off))
      assert %{why: :never} = Enum.find(cms.off_tools, &(&1.name == ctx.never))
      assert length(cms.off_tools) == cms.off

      {:ok, hub, _html} = open_hub(ctx.site_admin_conn)
      row = ~s([data-testid=hub-server-row][data-server="Mishka CMS"])

      assert text(hub, row <> ~s( [data-testid=hub-server-off-tool][data-name="#{ctx.off}"])) =~
               "Turned off on this site"

      assert text(hub, row <> ~s( [data-testid=hub-server-off-tool][data-name="#{ctx.never}"])) =~
               "Never on this site"

      [title] =
        hub
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(row <> " [data-testid=hub-server-health]")
        |> LazyHTML.attribute("title")

      assert unmarked(title) =~ "tools off here:"
    end

    test "a tool set to Never while the hub is open is held back on its server row at once",
         ctx do
      {:ok, hub, _html} = open_hub(ctx.site_admin_conn)
      row = ~s([data-testid=hub-server-row][data-server="Mishka CMS"])

      held_back = fn ->
        Regex.run(~r/(\d+) turned off/, text(hub, row <> " [data-testid=hub-server-held-back]"))
      end

      [_text, before] = held_back.()

      third =
        Catalog.tools()
        |> Catalog.seen_by(ctx.site_admin)
        |> Enum.filter(&(&1.source == "Mishka CMS" and &1.risk != :person))
        |> Enum.map(& &1.name)
        |> Enum.reject(&(&1 in [ctx.off, ctx.never]))
        |> hd()

      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      {:ok, _} = StandIns.set_tool_policy(admin, ctx.site.id, Tools.of(third), :never)
      render(hub)
      render_async(hub)

      assert [_text, after_never] = held_back.()
      assert String.to_integer(after_never) == String.to_integer(before) + 1
    end

    test "a group's tools and its cost are the same list the person is handed", ctx do
      {:ok, %{groups: groups, findable: findable}} =
        Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")

      caller = page_caller(ctx, false)

      offered = Catalog.site_tools(ctx.site.id, ctx.site_admin)

      for group <- groups do
        handed = Catalog.for(caller, group.key)
        held = Catalog.held(offered, Catalog.group(ctx.site.id, group.key))
        assert group.tools == length(held), "#{group.key} counts another list"
        assert Enum.all?(handed, &(&1.name in Enum.map(held, fn tool -> tool.name end)))
        refute Enum.any?(handed, &(&1.name in [ctx.off, ctx.never]))
      end

      assert findable == length(Catalog.for(page_caller(ctx, true), "all"))

      {:ok, hub, _html} = open_hub(ctx.site_admin_conn)
      assert text(hub, "[data-testid=hub-tryout-count]") =~ "You may find #{findable} tool"
    end

    test "an inside server whose calls failed says how many; one off on the site says so", ctx do
      [tool | _rest] = Catalog.tools() |> Enum.filter(&(&1.source == "Mishka Automation"))
      call!(ctx, %{tool: tool.name, outcome: :failed})
      call!(ctx, %{tool: tool.name, outcome: :refused, reason: "never"})

      {:ok, facts} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
      own = Enum.find(facts.server_rows, &(&1.name == "Mishka Automation"))
      assert own.health == :failing and own.numbers.failed == 1
      assert ServerCells.inside_health_text(own) == "1 failed · 24 h"
      assert ServerCells.inside_health_title(own) == "1 call failed in the last 24 hours"

      {:ok, _} =
        MishkaCmsCore.Settings.put("mishka_automation.active", false, site_id: ctx.site.id)

      off =
        Enum.find(Facts.servers(Catalog.tools(), ctx.site.id), &(&1.name == "Mishka Automation"))

      assert off.health == :off and off.tools == 0
      assert Facts.numbered(off, own.numbers).health == :off
      assert ServerCells.inside_health_text(off) == "Off on this site"
    end
  end

  describe "the ways in under Try it" do
    setup ctx do
      agent =
        Ash.Seed.seed!(HubClient, %{
          site_id: ctx.site.id,
          kind: :agent,
          name: "Desk agent",
          group: "read",
          read_only: true,
          user_id: ctx.site_admin.id,
          sign_in: Ash.UUIDv7.generate(),
          ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
        })

      tracker = server!(ctx, %{name: "Tracker", auth: "oauth", shorten_after: 7000})
      server!(ctx, %{name: "Shared", auth: "none"})

      Ash.Seed.seed!(HubSignIn, %{
        site_id: ctx.site.id,
        server_id: tracker.id,
        user_id: ctx.site_admin.id,
        sealed_token: "sealed"
      })

      %{agent: agent, tracker: tracker}
    end

    test "each chip is counted: the keys, the agents and the servers each person signs in at",
         ctx do
      assert Servers.per_person?("oauth") and not Servers.per_person?("none")

      {:ok, facts} = Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
      assert %{all: 2, keys: 1, agents: 1} = facts.clients
      assert facts.per_person == 1

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      assert text(view, "[data-testid=hub-more-keys]") =~ "Access keys 1"
      assert text(view, "[data-testid=hub-more-oauth]") =~ "OAuth clients 1"
      assert text(view, "[data-testid=hub-more-sign_ins]") =~ "Per-user sign-ins 1"
    end

    test "OAuth clients lists the agents signed in, and says whether agents may register", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-more-oauth]") |> render_click()
      render_async(view)
      render_async(view)

      drawer = text(view, "[data-testid=hub-drawer-oauth]")
      assert drawer =~ "Agents may register themselves Off"
      assert drawer =~ "Agents registered on this site 0"
      assert has_element?(view, "#hub-oauth-agents [data-testid=hub-client-row]", "Desk agent")
      refute has_element?(view, "#hub-oauth-agents [data-testid=hub-client-row]", "ci-read")
    end

    test "Per-user sign-ins lists the servers each person signs in at, with how many did", ctx do
      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-more-sign_ins]") |> render_click()
      render_async(view)

      assert [row] =
               view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-testid=hub-drawer-sign-in-server]")
               |> Enum.to_list()

      assert row |> LazyHTML.text() |> unmarked() =~ ~r/Tracker\s+1 person signed in/
      assert LazyHTML.attribute(row, "href") == [Routes.hub_server_path(ctx.tracker.id)]
    end

    test "Long results says the call's limit and each server's own, read in two queries", ctx do
      {_ways, read} = queries(fn -> Facts.ways_in(ctx.site_admin, ctx.site.id) end)
      assert Enum.count_until(read, 3) <= 2, inspect(read)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn)
      view |> element("[data-testid=hub-more-long]") |> render_click()
      render_async(view)

      drawer = text(view, "[data-testid=hub-drawer-long]")

      assert drawer =~
               "at most one page of records, the read's own page size or #{Call.limit()} when it names none"

      assert drawer =~ ~r/Tracker 7.?000 tokens/
      assert drawer =~ ~r/Now: answers longer than 10.?000 tokens are shortened/
      refute has_element?(view, "[data-testid=hub-long-save]")
    end
  end

  describe "a built-in MCP's page" do
    defp open_group(conn, key, tab \\ "connect") do
      {:ok, view, _html} = open_hub(conn, :mcp, key, tab: tab)
      view
    end

    defp row(view, key), do: text(view, "[data-testid=hub-mcp-connect-row][data-row=#{key}]")

    test "a searched group names the door's fixed tools and the servers its tools come from",
         ctx do
      {:ok, %{groups: groups}} = Facts.read(ctx.master, ctx.site.id, "http://localhost")
      all = Enum.find(groups, &(&1.key == "all"))
      assert all.mode == :search and length(all.sources) > 1

      view = open_group(ctx.master_conn, "all")
      door = Facts.door()

      assert door ==
               ~w(find_tools describe_tool call_tool decision_status decision_add_line decision_take_back lua_docs lua_eval)

      assert row(view, "sees") =~ "#{length(door)} fixed tools (#{Enum.join(door, ", ")})"

      for source <- all.sources do
        assert row(view, "servers") =~ "#{source.name} #{source.tools}"
      end
    end

    test "who may connect to a group open to site users follows the site's switch", ctx do
      view = open_group(ctx.site_admin_conn, "account")
      assert row(view, "access") =~ "Site users may not"

      {:ok, _} =
        MishkaCmsCore.Settings.put(MishkaAutomation.Hub.Settings.keys().site_users, true,
          site_id: ctx.site.id
        )

      view = open_group(ctx.site_admin_conn, "account")
      assert row(view, "access") =~ "Every signed-in person of the site"
    end

    test "Keys and sign-ins lists the group's clients, and no other group's", ctx do
      hub_key!(ctx, name: "dev-key", group: "dev")

      view = open_group(ctx.site_admin_conn, "read", "keys")
      assert has_element?(view, "#hub-mcp-clients [data-testid=hub-client-row]", "ci-read")
      refute has_element?(view, "#hub-mcp-clients [data-testid=hub-client-row]", "dev-key")
    end
  end

  describe "a client's page" do
    test "What the hub does for it counts its group's tools as the site set them", ctx do
      admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      [ask, never | _rest] =
        Catalog.tools()
        |> Catalog.on_site(ctx.site.id)
        |> Enum.filter(&(&1.risk == :read and &1.default != :ask))
        |> Enum.map(& &1.name)

      before = Catalog.site_rules(ctx.site.id, "read")

      {:ok, _} = StandIns.set_tool_policy(admin, ctx.site.id, Tools.of(ask), :ask)
      {:ok, _} = StandIns.set_tool_policy(admin, ctx.site.id, Tools.of(never), :never)
      rules = Catalog.site_rules(ctx.site.id, "read")

      assert rules.never == before.never + 1
      assert rules.tools == before.tools - 1
      assert rules.ask >= 1

      {:ok, view, _html} = live(ctx.site_admin_conn, Routes.hub_client_path(ctx.key.id))
      render_async(view)
      does = text(view, "[data-testid=hub-client-does]")

      # What this very key gets, not all the group has: its person lacks some permissions.
      held = Facts.tools_held(ctx.key)
      assert held.sees < rules.tools
      assert does =~ "#{held.sees} tools of the Read only group"
      assert does =~ ~r/#{held.asks} of its tools asks? a person first/
      assert does =~ ~r/#{rules.never} tools? of its group (is|are) set to Never here/
    end

    test "the bars start at the hour the numbers were read, 23 hours back", ctx do
      now = ~U[2026-12-13 10:42:00Z]

      assert {:ok, %{first_hour: ~U[2026-12-12 11:00:00.000000Z]}} =
               Numbers.of(ctx.site.id, [client_id: ctx.key.id], now)

      assert Numbers.none(now).first_hour == ~U[2026-12-12 11:00:00.000000Z]

      {:ok, view, _html} = live(ctx.site_admin_conn, Routes.hub_client_path(ctx.key.id))
      render_async(view)
      {:ok, numbers} = Numbers.of(ctx.site.id, client_id: ctx.key.id)

      assert text(view, "[data-testid=hub-client-bars]") =~
               Calendar.strftime(numbers.first_hour, "%H:00")
    end
  end

  describe "a new key's form" do
    defp open_key_form(conn) do
      {:ok, view, _html} = open_hub(conn)
      view |> element("[data-testid=hub-head-automation\\.hub\\.new_key]") |> render_click()
      render_async(view)
      view |> render() |> LazyHTML.from_fragment()
    end

    defp form_value(html, name) do
      case LazyHTML.query(html, ~s([id^=hub-key-form] [name="form[#{name}]"]))
           |> Enum.to_list() do
        [] -> nil
        [field | _rest] -> LazyHTML.attribute(field, "value") |> List.first()
      end
    end

    defp picked_days(html) do
      html
      |> LazyHTML.query(~s([id^=hub-key-form] [name="form[ends_in_days]"] option[selected]))
      |> LazyHTML.attribute("value")
    end

    defp day_choices(html) do
      html
      |> LazyHTML.query(~s([id^=hub-key-form] [name="form[ends_in_days]"] option))
      |> LazyHTML.attribute("value")
      |> Enum.reject(&(&1 == ""))
    end

    test "it starts with what a key ships with: 90 days, 60 calls a minute", ctx do
      assert HubSettings.key_defaults(ctx.site.id) == %{
               ends_in_days: 90,
               calls_a_minute: 60,
               group: "read"
             }

      html = open_key_form(ctx.site_admin_conn)
      assert form_value(html, "calls_a_minute") == "60"
      assert picked_days(html) == ["90"]
      assert day_choices(html) == ["30", "90", "180"]
    end

    test "it starts with the site's own days and calls, set on the Limits page", ctx do
      keys = HubSettings.keys()
      {:ok, _} = MishkaCmsCore.Settings.put(keys.key_days, 14, site_id: ctx.site.id)
      {:ok, _} = MishkaCmsCore.Settings.put(keys.key_calls, 20, site_id: ctx.site.id)

      assert Enum.any?(
               SiteLimits.rows(ctx.site.id),
               &(&1.name == "hub.key_days" and &1.max == 180)
             )

      assert Enum.any?(
               SiteLimits.rows(ctx.site.id),
               &(&1.name == "hub.key_calls" and &1.max == 600)
             )

      html = open_key_form(ctx.site_admin_conn)
      assert form_value(html, "calls_a_minute") == "20"
      assert picked_days(html) == ["14"]
      assert day_choices(html) == ["14", "30", "90", "180"]

      {:ok, client} =
        HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "no-days", group: "read"},
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )
        |> Ash.create()

      assert DateTime.diff(client.ends_at, DateTime.utc_now(), :day) in 13..14
    end

    test "a setting out of range, or a group the site lacks, keeps what a key ships with", ctx do
      keys = HubSettings.keys()
      {:ok, _} = MishkaCmsCore.Settings.put(keys.key_days, 400, site_id: ctx.site.id)
      {:ok, _} = MishkaCmsCore.Settings.put(keys.key_group, "nowhere", site_id: ctx.site.id)
      assert HubSettings.key_defaults(ctx.site.id) == HubSettings.shipped_key()

      {:ok, _} = MishkaCmsCore.Settings.put(keys.key_group, "dev", site_id: ctx.site.id)
      assert HubSettings.key_defaults(ctx.site.id).group == "dev"
    end
  end

  describe "a failed read of the page's facts" do
    defp rename!(from, to),
      do: Ecto.Adapters.SQL.query!(MishkaAutomation.Repo, "ALTER TABLE #{from} RENAME TO #{to}")

    test "each section drawn from them says so with Try again, which reads them again", ctx do
      rename!("mishka_automation_hub_calls", "mishka_automation_hub_calls_gone")

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          {:ok, view, _html} = open_hub(ctx.site_admin_conn)
          send(self(), {:view, view})
        end)

      assert_received {:view, view}
      assert log =~ "could not read hub"

      unread =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=hub-section-unread]")
        |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked()))

      assert [_, _, _, _, _] = unread
      assert Enum.all?(unread, &(&1 =~ ~r/could not be read\.\s+Try again/)), inspect(unread)

      assert has_element?(
               view,
               "[data-testid=hub-section-automation\\.hub\\.mcps] [data-testid=hub-section-unread]"
             )

      refute has_element?(
               view,
               "[data-testid=hub-section-automation\\.hub\\.clients] [data-testid=hub-section-unread]"
             )

      rename!("mishka_automation_hub_calls_gone", "mishka_automation_hub_calls")

      view
      |> element(
        "[data-testid=hub-section-automation\\.hub\\.mcps] [data-testid=hub-section-retry]"
      )
      |> render_click()

      render_async(view)

      refute has_element?(view, "[data-testid=hub-section-unread]")
      assert has_element?(view, "[data-testid=hub-group-all]")
    end
  end

  describe "the Library's Connect a tool server" do
    @library "/admin/dashboard/automation/library"

    test "opens the hub with its Add a server window, for a person who may add one", ctx do
      {:ok, library, _html} = live(ctx.site_admin_conn, @library)
      render_async(library)

      assert has_element?(
               library,
               ~s([data-testid=library-connect-server][href="#{Routes.hub_path(add: "server")}"])
             )

      {:ok, hub, _html} =
        library
        |> element("[data-testid=library-connect-server]")
        |> render_click()
        |> follow_redirect(ctx.site_admin_conn)

      render_async(hub)
      assert has_element?(hub, "#hub-server-window [id^=hub-server-form]")
    end

    test "is not there for a person who may not add a server, and ?add=server opens nothing",
         ctx do
      reader =
        create_user_with_permissions!(
          ["admin:dashboard:automation:hub:keys", "admin:dashboard:automation:library"],
          site_id: ctx.site.id
        )

      conn =
        MishkaCmsCore.Test.Admin.log_in(MishkaCmsCore.Test.Admin.build_conn_for_host(), reader)

      {:ok, library, _html} = live(conn, @library)
      render_async(library)
      refute has_element?(library, "[data-testid=library-connect-server]")

      {:ok, hub, _html} = live(conn, Routes.hub_path(add: "server"))
      render_async(hub)
      refute has_element?(hub, "[id^=hub-server-form]")
    end
  end

  describe "a day's numbers" do
    test "say the day is UTC's on a client's and a server's page", ctx do
      {:ok, client, _html} = live(ctx.site_admin_conn, Routes.hub_client_path(ctx.key.id))
      render_async(client)
      tiles = text(client, "[data-testid=hub-client-numbers]")
      assert tiles =~ "Calls today (UTC)"
      assert tiles =~ "today (UTC), before an outside action"
      assert tiles =~ "nothing today (UTC)"

      server = server!(ctx, %{name: "Tracker"})
      {:ok, page, _html} = live(ctx.site_admin_conn, Routes.hub_server_path(server.id))
      render_async(page)
      tiles = text(page, "[data-testid=hub-server-numbers]")
      assert tiles =~ "Calls today (UTC)"
      assert tiles =~ "nothing yet today (UTC)"
      assert tiles =~ "today (UTC), before an outside action"
    end
  end
end
