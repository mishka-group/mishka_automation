# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubOutsidePageTest do
  @moduledoc """
  Outside servers on the MCP hub's pages (#183, #66), against a real MCP server on this machine
  (`MishkaAutomation.Test.OutsideServer`): "Add a server" adds one and opens its page; the hub's
  Outside servers list keeps to the reader's site; One server shows its health and its tools with
  their policy, and its head buttons check it, pause it and remove it, the last only with a
  reason, after which its tools are gone.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomationWeb.Routes

  setup ctx do
    outside =
      OutsideServer.start!(
        tools: [
          OutsideServer.tool("list_issues", read: true, description: "Lists open issues."),
          OutsideServer.tool("close_issue", description: "Closes an issue.")
        ]
      )

    %{outside: outside, site_id: ctx.site.id}
  end

  defp add!(ctx, attrs \\ %{}) do
    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        Map.merge(%{name: "Issues", url: ctx.outside.url, auth: "none", prefix: "issues"}, attrs),
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

    :ok = MishkaAutomation.Test.Engine.drain()
    Ash.get!(HubServer, server.id, authorize?: false, tenant: ctx.site.id)
  end

  defp outside_tools(ctx) do
    {:ok, caller} =
      Caller.builder(%{
        user: ctx.site_admin,
        site_id: ctx.site.id,
        group: "all",
        read_only: false
      })

    caller |> Catalog.for("all") |> Enum.filter(&String.starts_with?(&1.name, "outside:"))
  end

  test "Add a server adds it and opens its page with its tools", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)

    view |> element("[data-testid=hub-head-automation\\.hub\\.add_server]") |> render_click()
    render_async(view)

    view
    |> form("[id^=hub-server-form] form")
    |> render_submit(%{
      "form" => %{
        "name" => "Issues",
        "kind" => "mcp",
        "url" => ctx.outside.url,
        "auth" => "none",
        "prefix" => "issues",
        "group" => "dev",
        "first_rule" => "by_risk"
      }
    })

    {"/admin/dashboard/automation/hub/servers/" <> id, _flash} = assert_redirect(view)

    :ok = MishkaAutomation.Test.Engine.drain()
    {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, id, tab: "tools")

    assert has_element?(page, "[data-testid=hub-server-health][data-health=healthy]")

    assert has_element?(
             page,
             "[data-testid=hub-server-tool][data-policy=alone]",
             "outside:issues:list_issues"
           )

    assert has_element?(
             page,
             "[data-testid=hub-server-tool][data-policy=ask]",
             "outside:issues:close_issue"
           )
  end

  test "an address inside the network is refused in the form, with a sentence", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    view |> element("[data-testid=hub-head-automation\\.hub\\.add_server]") |> render_click()
    render_async(view)

    html =
      view
      |> form("[id^=hub-server-form] form")
      |> render_submit(%{
        "form" => %{
          "name" => "Metadata",
          "url" => "https://169.254.169.254/latest",
          "auth" => "none",
          "prefix" => "meta"
        }
      })

    assert html =~ "inside your own network"
    assert Ash.read!(HubServer, authorize?: false, tenant: ctx.site.id) == []
  end

  test "a server's address shows in Unicode, and a look-alike stays in its xn-- form", ctx do
    books =
      add!(ctx, %{name: "Books", url: "https://xn--bcher-kva.localhost/mcp", prefix: "books"})

    apple =
      add!(ctx, %{name: "Apple", url: "https://xn--80ak6aa92e.localhost/mcp", prefix: "apple"})

    {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, books.id)
    assert render(page) =~ "https://bücher.localhost/mcp"
    refute render(page) =~ "xn--bcher-kva"

    {:ok, page, _html} = open_hub(ctx.site_admin_conn, :server, apple.id)
    assert render(page) =~ "https://xn--80ak6aa92e.localhost/mcp"

    {:ok, list, _html} = open_hub(ctx.site_admin_conn)
    html = render_async(list)
    assert html =~ "https://bücher.localhost/mcp"
    assert html =~ "https://xn--80ak6aa92e.localhost/mcp"
  end

  test "an outside server's row has its calls in the bar of their hour and its usual wait", ctx do
    add!(ctx)
    other = create_site!()
    hour_ago = DateTime.add(DateTime.utc_now(), -3600, :second)

    for {site, n, ms} <- [{ctx.site, 4, 100}, {other, 7, 900}], _call <- 1..n do
      Ash.Seed.seed!(MishkaAutomation.HubCall, %{
        site_id: site.id,
        group: "dev",
        tool: "outside:issues:list_issues",
        outcome: :ok,
        ms: ms,
        inserted_at: hour_ago
      })
    end

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    row = "[data-testid=hub-outside-row][data-server=Issues]"

    assert has_element?(view, row <> " [data-testid=hub-server-bars][data-calls='4']")

    assert has_element?(
             view,
             row <> " [data-testid=hub-server-bar]:nth-child(23)[data-calls='4']"
           )

    assert has_element?(view, row <> " [data-testid=hub-server-wait]", words("100 ms"))
    assert has_element?(view, row <> " [data-testid=hub-server-health]", "Healthy")

    assert has_element?(
             view,
             row <> " a[data-testid=hub-server-name][href*='/automation/hub/servers/']"
           )

    refute has_element?(view, row <> " [data-testid=hub-server-see-tools]")
  end

  test "a server that does not answer shows a banner on the hub, and Try again now clears it",
       ctx do
    server = add!(ctx)

    Ash.Seed.update!(server, %{
      health: :unreachable,
      failures: 5,
      down_since: ~U[2026-12-13 13:52:00Z]
    })

    Ash.Seed.seed!(MishkaAutomation.HubCall, %{
      site_id: ctx.site.id,
      group: "all",
      tool: "outside:issues:list",
      outcome: :ok,
      ms: 90,
      inserted_at: DateTime.utc_now()
    })

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)

    assert has_element?(
             view,
             "[data-testid=hub-down-banner]",
             words("\"Issues\" does not answer")
           )

    assert has_element?(view, "[data-testid=hub-down-banner]", words("since 13:52"))

    assert has_element?(
             view,
             "[data-testid=hub-down-open][href='#{Routes.hub_server_path(server.id)}']"
           )

    assert has_element?(
             view,
             "[data-testid=hub-outside-row][data-health=unreachable] [data-testid=hub-server-retry]"
           )

    assert has_element?(
             view,
             "[data-testid=hub-outside-row][data-health=unreachable] [data-testid=hub-server-wait]",
             words("no answer")
           )

    view |> element("[data-testid=hub-down-retry]") |> render_click()
    render_async(view)
    render_async(view)

    refute has_element?(view, "[data-testid=hub-down-banner]")
    assert has_element?(view, "[data-testid=hub-outside-row][data-health=healthy]")
  end

  test "a healthy or paused server shows no banner", ctx do
    server = add!(ctx)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=hub-down-banner]")

    Ash.Seed.update!(server, %{health: :paused})
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=hub-down-banner]")
  end

  test "the Outside servers list keeps to the reader's site, for a master and a site admin",
       ctx do
    add!(ctx)
    other = create_site!()

    HubServer
    |> Ash.Changeset.for_create(
      :master_add,
      %{site_id: other.id, name: "Elsewhere", url: ctx.outside.url, auth: "none", prefix: "else"},
      actor: ctx.master
    )
    |> Ash.create!()

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {:ok, view, _html} = open_hub(conn, :hub, nil, servers: "out")

      assert has_element?(view, "[data-testid=hub-outside-row]", "Issues")
      refute has_element?(view, "[data-testid=hub-outside-row]", "Elsewhere")
    end
  end

  test "another site's server reads as not here", ctx do
    other = create_site!()

    server =
      HubServer
      |> Ash.Changeset.for_create(
        :master_add,
        %{
          site_id: other.id,
          name: "Elsewhere",
          url: ctx.outside.url,
          auth: "none",
          prefix: "else"
        },
        actor: ctx.master
      )
      |> Ash.create!()

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)
    assert has_element?(view, "[data-testid=hub-server-not-here]")
  end

  test "Check now, Pause and Resume work from the head", ctx do
    server = add!(ctx)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)

    view |> element("[data-testid=hub-server-head-check]") |> render_click()
    assert render(view) =~ "It answers."

    view |> element("[data-testid=hub-server-head-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Testing"})
    assert has_element?(view, "[data-testid=hub-server-health][data-health=paused]")
    assert outside_tools(ctx) == []

    assert has_element?(view, "[data-testid=hub-server-head-resume]", "Resume")
    view |> element("[data-testid=hub-server-head-resume]") |> render_click()
    assert has_element?(view, "[data-testid=hub-server-health][data-health=reading]")
  end

  test "Remove needs a reason, then its tools are gone at once", ctx do
    server = add!(ctx)
    assert [_one, _two] = outside_tools(ctx)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :server, server)

    view |> element("[data-testid=hub-server-head-remove]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})

    assert is_nil(
             Ash.get!(HubServer, server.id, authorize?: false, tenant: ctx.site.id).removed_at
           )

    render_submit(view, "question_confirm", %{"reason" => "We stopped using it"})

    assert %{removed_why: "We stopped using it"} =
             Ash.get!(HubServer, server.id, authorize?: false, tenant: ctx.site.id)

    assert has_element?(view, "[data-testid=hub-server-health][data-health=removed]")
    refute has_element?(view, "[data-testid=hub-server-head-remove]")
    assert outside_tools(ctx) == []
  end

  test "the page's facts count the outside servers in one more query", ctx do
    add!(ctx)

    assert {:ok, %{outside: 1}} =
             MishkaAutomation.Hub.Page.Facts.read(ctx.site_admin, ctx.site.id, "http://localhost")
  end

  test "signing in is only for a server where each person signs in, and only its own state ends one",
       ctx do
    server = add!(ctx)
    conn = get(ctx.site_admin_conn, MishkaAutomationWeb.Routes.hub_server_sign_in_path(server.id))
    assert redirected_to(conn) == "/admin/dashboard/automation/hub"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "does not ask each person"

    conn =
      get(ctx.site_admin_conn, MishkaAutomationWeb.Routes.hub_server_back_path(), %{
        "state" => "made-up",
        "code" => "x"
      })

    assert redirected_to(conn) == "/admin/dashboard/automation/hub"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "was not started here"
  end

  describe "the Library" do
    test "an outside tool's From chip opens its server's page", ctx do
      server = add!(ctx)

      {:ok, view, _html} =
        live(ctx.site_admin_conn, Routes.library_path() <> "?q=close_issue")

      render_async(view)

      assert has_element?(
               view,
               ~s([data-testid=library-tool][data-name="outside:issues:close_issue"] a[data-testid=library-tool-from][href="#{Routes.hub_server_path(server.id)}"])
             )
    end

    test "a tool a hub plugin adds has its row, and a person of the settings area sets its default",
         ctx do
      {:ok, view, _html} = live(ctx.site_admin_conn, Routes.library_path() <> "?q=runs.start")
      render_async(view)

      assert has_element?(
               view,
               ~s([data-testid=library-tool][data-name="runs.start"][data-policy=ask])
             )

      refute has_element?(
               view,
               ~s([data-testid=library-tool][data-name="runs.start"] a[data-testid=library-tool-from])
             )

      {:ok, tool, _html} =
        live(ctx.master_conn, Routes.tool_path("runs.start") <> "?tab=policy")

      tool |> element("[data-testid=tool-policy-never]") |> render_click()
      render_submit(tool, "question_confirm", %{"reason" => "No agent starts runs here"})

      assert MishkaAutomation.Settings.StandIns.tool_policies(ctx.site.id)["runs.start"] == :never
    end
  end
end
