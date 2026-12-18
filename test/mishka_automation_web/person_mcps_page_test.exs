# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonMcpsPageTest do
  @moduledoc """
  "MCPs they may use" on One person's Agent access (owner item 5): the built-in MCPs they may
  use through their permissions, the MCPs made on their site that they may use or whose list
  waits for them, each with how, their keys and calls, for a site admin and a master; live when a
  list or a key of theirs changes on the MCP page or anywhere else.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.Hub,
    only: [hub_mcp!: 1, hub_mcp_person!: 3, close_to_site_users!: 1]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.HubMcpPerson
  alias MishkaCmsCore.Accounts.AdminSite

  @tab "automation.person.agent_access"
  @tool "workflows.read"

  setup ctx do
    staff =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    member = create_user_with_permissions!([], site_id: ctx.site.id)
    project = create_project!(name: "Shop", actor: ctx.site_admin, tenant: ctx.site.id)

    [project_id: project.id, user_id: member.id, actor: ctx.site_admin, tenant: ctx.site.id]
    |> Generator.project_member()
    |> Generator.generate()

    mcps =
      for {key, access} <- [{"shop", :people}, {"desk", :staff}, {"lobby", :everyone}],
          into: %{},
          do: {key, mcp!(ctx, key, access)}

    %{staff: staff, member: member, mcps: mcps}
  end

  defp mcp!(ctx, key, access),
    do:
      hub_mcp!(
        key: key,
        name: String.capitalize(key),
        tools: [@tool],
        access: access,
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

  defp open_tab(conn, person) do
    {:ok, view, _html} = open_hub(conn, :person, person, tab: @tab)
    render_async(view)
    render_async(view)
    view
  end

  defp row(key), do: "[data-testid=person-mcp-row][data-key='#{key}']"

  defp keys(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=person-mcp-row]")
    |> LazyHTML.attribute("data-key")
    |> Enum.sort()
  end

  # The change is broadcast before `fun` returns; the table hears it, then reads its rows in the
  # flush it sends itself, so the second render of each view is after that read.
  defp read_again(views, fun) do
    result = fun.()

    for view <- views do
      render(view)
      render(view)
    end

    result
  end

  test "lists how a staff member may use each MCP, for a site admin and a master", ctx do
    hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      view = open_tab(conn, ctx.staff)

      assert keys(view) == ["desk", "lobby", "shop"]
      assert has_element?(view, row("shop") <> "[data-how=listed]", "Listed")
      assert has_element?(view, row("desk") <> "[data-how=staff]", "Staff")
      assert has_element?(view, row("lobby") <> "[data-how=everyone]", "Everyone")

      assert has_element?(
               view,
               "[data-testid=person-agent-built-in]",
               "through their permissions"
             )

      assert has_element?(view, row("shop") <> " a[href*='/automation/hub/mcps/shop']")
    end
  end

  test "a site user listed while the site keeps its users out waits, with the key form's sentence",
       ctx do
    :ok = close_to_site_users!(ctx.site.id)
    hub_mcp_person!(ctx.mcps["shop"], ctx.member, actor: ctx.site_admin)

    view = open_tab(ctx.site_admin_conn, ctx.member)

    assert keys(view) == ["shop"]
    assert has_element?(view, row("shop") <> "[data-waits=true]", "Listed, waits")

    assert view
           |> element(row("shop") <> " [data-testid=person-mcp-waits]")
           |> render()
           |> MishkaCmsCore.Test.Text.unmarked() =~ "does not let its users into Shop"
  end

  test "a master on All sites reads a person of a site, their site's MCPs", ctx do
    :ok = AdminSite.keep(ctx.master, AdminSite.all())
    view = open_tab(ctx.master_conn, ctx.staff)

    assert keys(view) == ["desk", "lobby"]
    assert has_element?(view, row("desk") <> " [data-testid=person-mcp-site]", ctx.site.name)
  end

  test "a master's own page says a master may use every MCP", ctx do
    project = create_project!(name: "Master's", actor: ctx.master, tenant: ctx.site.id)
    create_workflow!(project_id: project.id, actor: ctx.master, tenant: ctx.site.id)
    view = open_tab(ctx.master_conn, ctx.master)

    assert has_element?(view, "[data-testid=person-agent-built-in]", "A master may use every MCP")
    assert "shop" in keys(view)
  end

  test "a person added or taken off on the MCP side shows here at once, in two tabs", ctx do
    one = open_tab(ctx.site_admin_conn, ctx.member)
    two = open_tab(ctx.master_conn, ctx.member)
    assert keys(one) == []

    listed =
      read_again([one, two], fn ->
        hub_mcp_person!(ctx.mcps["shop"], ctx.member, actor: ctx.site_admin)
      end)

    for view <- [one, two], do: assert("shop" in keys(view))

    read_again([one, two], fn ->
      listed
      |> Ash.Changeset.for_destroy(:remove, %{}, actor: ctx.site_admin, tenant: ctx.site.id)
      |> Ash.destroy!()
    end)

    for view <- [one, two], do: refute("shop" in keys(view))
    assert [] = Ash.read!(HubMcpPerson, tenant: ctx.site.id, authorize?: false)
  end

  test "a key made for them elsewhere counts on its row at once", ctx do
    hub_mcp_person!(ctx.mcps["shop"], ctx.staff, actor: ctx.site_admin)
    view = open_tab(ctx.site_admin_conn, ctx.staff)
    assert has_element?(view, row("shop") <> " [data-testid=person-mcp-keys]", "0")

    read_again([view], fn ->
      hub_key!(ctx, name: "shop-key", group: "shop", user_id: ctx.staff.id)
    end)

    assert has_element?(view, row("shop") <> " [data-testid=person-mcp-keys]", "1")
  end

  test "a site user only on an MCP's list is a person, and the MCP page links to their tab",
       ctx do
    listed_only = create_user_with_permissions!([], site_id: ctx.site.id)
    hub_mcp_person!(ctx.mcps["shop"], listed_only, actor: ctx.site_admin)

    {:ok, mcp, _html} = open_hub(ctx.site_admin_conn, :mcp, ctx.mcps["shop"], tab: "people")

    assert has_element?(
             mcp,
             "[data-testid=hub-mcp-person][data-user='#{listed_only.id}'] a[data-testid=hub-mcp-person-name][href*='/people/#{listed_only.id}']"
           )

    view = open_tab(ctx.site_admin_conn, listed_only)
    assert keys(view) == ["shop"]
  end
end
