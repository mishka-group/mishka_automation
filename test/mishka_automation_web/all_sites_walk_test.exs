# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AllSitesWalkTest do
  @moduledoc """
  A master on All sites opens what a list of every site gives them (#321): every link to a site's
  outside server, its tool, MCP, key, person, workflow and connection, with each of its tabs, and
  its budget. An outside server's tool opens for the site it is of, asks which one when several
  sites have it, and is unknown on every other site.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.Spend, only: [budget!: 2]
  import MishkaCmsCore.Test.Factory, only: [create_site!: 0, create_user_with_permissions!: 2]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Hub.Page.ToolSiteForm
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Trust.Budgets.Form
  alias MishkaCmsCore.Accounts.AdminSite

  @tool "outside:issues:list_issues"
  @far "outside:far:list_issues"
  @tabs ~w(overview calls used policy)

  setup ctx do
    outside =
      OutsideServer.start!(
        tools: [
          OutsideServer.tool("list_issues", read: true, description: "Lists open issues.")
        ]
      )

    server = server!(outside, ctx.site)
    owner = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
    by = [actor: owner, tenant: ctx.site.id]
    made = &Generator.generate/1

    made.(Generator.hub_mcp([key: "shop", name: "Shop helper", tools: [@tool]] ++ by))
    :ok = AdminSite.keep(ctx.master, AdminSite.all())

    %{
      outside: outside,
      server: server,
      owner: owner,
      budget: budget!(ctx.site, scope: :person, scope_id: owner.id),
      workflow: made.(Generator.workflow(by)),
      connection: made.(Generator.connection(by))
    }
  end

  defp server!(outside, site, prefix \\ "issues") do
    admin =
      create_user_with_permissions!(MishkaAutomation.Test.HubPageCase.admin_permissions(),
        site_id: site.id
      )

    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: outside.url, auth: "none", prefix: prefix},
        actor: admin,
        tenant: site.id
      )
      |> Ash.create!()

    :ok = MishkaAutomation.Test.Engine.drain()
    server
  end

  defp opened(conn, path) do
    case live(conn, path) do
      {:ok, view, _html} ->
        render_async(view)
        view

      {:error, {kind, %{to: to}}} when kind in [:live_redirect, :redirect] ->
        opened(conn, to)
    end
  end

  defp links(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("a[href^='/admin/dashboard/automation/']")
    |> LazyHTML.attribute("href")
    |> Enum.uniq()
  end

  # Opens every link to one of `records` that `paths` draw, and what those pages draw in turn.
  defp walk([], seen, _records, _conn), do: seen

  defp walk(paths, seen, records, conn) do
    found =
      for path <- paths, view = opened(conn, path), link <- links(view), into: MapSet.new() do
        refute has_element?(view, "[data-testid$=not-here]"), path
        refute has_element?(view, "[data-testid=tool-state]", "Not installed"), path
        link
      end

    next = for link <- found, link not in seen, String.contains?(link, records), do: link
    walk(next, MapSet.union(seen, MapSet.new(next)), records, conn)
  end

  test "every record a list of every site links to opens, with each of its tabs", ctx do
    records = [
      "/hub/servers/#{ctx.server.id}",
      "/hub/site-servers/Mishka%20CMS",
      "/hub/mcps/shop",
      "/hub/clients/#{ctx.key.id}",
      "/people/#{ctx.owner.id}",
      "/workflows/#{ctx.workflow.id}",
      "/settings/connections/#{ctx.connection.slug}",
      "/library/tools/outside",
      "/library/skills/writing-a-blog-post"
    ]

    lists = [
      Routes.library_path(),
      Routes.hub_path(),
      Routes.hub_clients_path(),
      Routes.people_path(),
      Routes.person_path(ctx.owner.id, "automation.person.agent_access"),
      Routes.workflows_path(),
      Routes.settings_path("connections")
    ]

    seen = walk(lists, MapSet.new(), records, ctx.master_conn)

    for record <- records,
        do: assert(Enum.any?(seen, &String.contains?(&1, record)), record)
  end

  test "a budget of the list opens, and its form is that site's", ctx do
    view = opened(ctx.master_conn, Form.path(budget: ctx.budget.id))
    render_async(view)
    assert has_element?(view, "[id^=trust-budget-form] [name='form[amount]'][value='100']")
  end

  defp head_site(view), do: view |> element("[data-testid=tool-site]") |> render()

  test "a tool only one site has opens for that site on All sites, on every tab", ctx do
    for tab <- [nil | @tabs], site <- [nil, ctx.site.id, Ecto.UUID.generate(), "bad"] do
      view = opened(ctx.master_conn, address(tab: tab, site: site))
      assert head_site(view) =~ ctx.site.name
      refute has_element?(view, "[data-testid=tool-state]", "Not installed")
      assert has_element?(view, "[data-testid=tool-try]")
    end
  end

  test "what a master on All sites changes on it is that site's alone", ctx do
    view = opened(ctx.master_conn, address(tab: "policy"))
    view |> element("[data-testid=tool-switch]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Not ready"})

    assert @tool in StandIns.tools_off(ctx.site.id)
    refute @tool in StandIns.tools_off(nil)
  end

  test "on its site the page names no site, from another pick it says whose it is", ctx do
    other = other_site!()

    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    view = opened(ctx.master_conn, address(tab: "policy", site: ctx.site.id))
    refute has_element?(view, "[data-testid=tool-state]", "Not installed")
    refute has_element?(view, "[data-testid=tool-site]")

    :ok = AdminSite.keep(ctx.master, other.id)

    for tab <- [nil | @tabs], site <- [nil, ctx.site.id] do
      view = opened(ctx.master_conn, address(tab: tab, site: site))
      assert head_site(view) =~ ctx.site.name
      refute has_element?(view, "[data-testid=tool-state]", "Not installed")
    end
  end

  test "another site's tool is unknown to a site admin, whatever site the address names", ctx do
    other = other_site!()
    server!(ctx.outside, other, "far")

    for tab <- [nil | @tabs] do
      view = opened(ctx.site_admin_conn, Routes.tool_path(@far, tab, other.id))
      assert_unknown(view)
      refute render(view) =~ other.name
    end
  end

  defp assert_unknown(view) do
    assert has_element?(view, "[data-testid=tool-state]", "Not installed")
    refute has_element?(view, "[data-testid=tool-site]")
    refute has_element?(view, "[data-testid=tool-try]")
    refute render(view) =~ "Lists open issues."
  end

  test "a tool several sites have asks which site, among the ones that have it", ctx do
    other = other_site!()
    third = other_site!()
    server!(ctx.outside, other)

    view = opened(ctx.master_conn, address(tab: "policy"))
    assert has_element?(view, "[data-testid=tool-which-site]")
    refute has_element?(view, "[data-testid=tool-state]")

    names = Enum.map(offered(), & &1.id)
    assert ctx.site.id in names and other.id in names
    refute third.id in names

    view
    |> element("#search-select-tool-site-form-site_id")
    |> render_hook("relation_select", %{
      "field" => "site_id",
      "id" => other.id,
      "label" => other.name
    })

    {path, _flash} = assert_redirect(view)
    assert path == Routes.tool_path(@tool, "policy", other.id)

    assert ctx.master_conn |> opened(path) |> head_site() =~ other.name
    assert ctx.master_conn |> opened(address(site: ctx.site.id)) |> head_site() =~ ctx.site.name
  end

  test "a name nobody has opens on every tab, for a master and a site admin", ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn],
        name <- ["nobody:thing:do", "outside:gone:thing", "outside:"],
        tab <- @tabs do
      view = opened(conn, Routes.tool_path(name, tab))
      assert has_element?(view, "[data-testid=tool-state]", "Not installed")
      refute has_element?(view, "[role=tab]", "Policy")
    end
  end

  defp offered do
    MishkaCmsCore.Runtime.Site
    |> Ash.Query.for_read(:read, %{}, authorize?: false)
    |> ToolSiteForm.sites(%{defaults: %{prefix: "issues"}})
    |> Ash.read!(authorize?: false)
  end

  defp address(query) do
    query = Enum.reject(query, fn {_name, value} -> is_nil(value) end)
    Routes.tool_path(@tool) <> "?" <> URI.encode_query(query)
  end

  defp other_site! do
    site = create_site!()
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    site
  end
end
