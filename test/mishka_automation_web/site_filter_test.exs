# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SiteFilterTest do
  @moduledoc """
  A list of every site has a Site filter for a master on All sites (`MishkaAutomation.Resources.Fragments.SiteFilter`):
  it shows every site's rows and keeps the picked site's. A reader of one site gets no such filter, and naming
  another site, in the address or in the event, brings them none of its rows.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{HubServer, People, Provision}
  alias MishkaAutomation.Test.{OutsideServer, Titles}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  setup :serve_localhost!

  setup ctx do
    admin = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    Provision.install(ctx.site.id, admin)
    %{admin: admin}
  end

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    master = create_admin("site-filter-master@example.com")
    :ok = AdminSite.keep(master, AdminSite.all())
    other = create_site!()
    other_admin = create_user_with_permissions!(["*"], site_id: other.id)
    Provision.install(other.id, other_admin)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    %{
      other: other,
      other_admin: other_admin,
      conn: log_in(build_conn_for_host(), master),
      admin_conn: log_in(build_conn_for_host(), ctx.admin)
    }
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp made(what, by, input),
    do: Generator |> apply(what, [input ++ by]) |> Generator.generate()

  defp server!(by, name) do
    outside = OutsideServer.start!(tools: [OutsideServer.tool("list_issues", read: true)])
    input = %{name: name, url: outside.url, auth: "none", prefix: "issues"}

    HubServer
    |> Ash.Changeset.for_create(:add, input, by)
    |> Ash.create!()

    drain()
  end

  # One row of each list on one site, its name ending in `word`.
  defp rows!(by, word) do
    project = made(:project, by, name: "Desk " <> word)
    workflow = made(:workflow, by, name: "Digest " <> word, project_id: project.id, level: 2)

    Generator.generate(
      Generator.lower_level(workflow, [level: 1, reason: "Slower " <> word] ++ by)
    )

    made(:run, by, workflow_id: published!(by, project, "Runs " <> word).id)
    made(:bot, by, name: "Bot " <> word)
    made(:hub_key, by, name: "key-" <> word)
    made(:hub_mcp, by, key: "mcp-" <> word, name: "Mcp " <> word, tools: ["workflows.list"])
    made(:connection, by, name: "Mail " <> word)
    made(:block_rule, by, why: "Why " <> word)
    made(:budget, by, scope: :workflow, scope_id: workflow.id)
    server!(by, "Server " <> word)
  end

  defp published!(by, project, name),
    do: published_workflow!(%{project_id: project.id, draft: Titles.draft(name)}, by)

  # Each list: its address, the table, what stands in front of `word` in a row.
  defp lists do
    [
      {Routes.workflows_path(), "workflows-table", "Digest "},
      {Routes.runs_path(range: "all"), "runs-table", "Runs "},
      {Routes.hub_clients_path(), "hub-clients-table", "key-"},
      {Routes.hub_path(), "hub-mcps-table", "Mcp "},
      {Routes.hub_path(), "hub-servers-table", "Server "},
      {Routes.bots_path(), "bots-table", "Bot "},
      {Routes.trust_path(), "trust-history", "Digest "},
      {Routes.trust_path(), "trust-rules", "Why "},
      {Routes.trust_path(), "trust-budgets", "Digest "},
      {Routes.settings_path("connections"), "connections-table", "Mail "},
      {Routes.projects_path(), "projects-table", "Desk "}
    ]
  end

  defp picks(view, table, site) do
    view
    |> element("[id^=search-select-#{table}][id$=-site]")
    |> render_hook("relation_select", %{"filter" => "site", "id" => site.id, "label" => site.name})

    settled(view)
  end

  defp table(view, id), do: view |> element("##{id}") |> render()

  test "each list shows every site's rows, and the picked site's alone", ctx do
    rows!([actor: ctx.admin, tenant: ctx.site.id], "here")
    rows!([actor: ctx.other_admin, tenant: ctx.other.id], "there")

    for {path, table, row} <- lists() do
      view = open(ctx.conn, path)
      every = table(view, table)
      assert {path, every =~ row <> "here", every =~ row <> "there"} == {path, true, true}
      assert every =~ ctx.site.name and every =~ ctx.other.name

      one = view |> picks(table, ctx.other) |> table(table)
      assert {path, one =~ row <> "here", one =~ row <> "there"} == {path, false, true}
    end
  end

  test "the people are every site's, and the picked site's alone", ctx do
    view = open(ctx.conn, Routes.people_path())
    every = table(view, "people-table")
    assert every =~ People.display(ctx.admin) and every =~ People.display(ctx.other_admin)

    one = view |> picks("people-table", ctx.other) |> table("people-table")
    refute one =~ People.display(ctx.admin)
    assert one =~ People.display(ctx.other_admin)
  end

  test "the address keeps the pick", ctx do
    rows!([actor: ctx.admin, tenant: ctx.site.id], "here")
    rows!([actor: ctx.other_admin, tenant: ctx.other.id], "there")

    for path <- [&Routes.workflows_path/1, &Routes.runs_path/1, &Routes.hub_clients_path/1],
        query = [range: "all", site: ctx.other.id] do
      html = ctx.conn |> open(path.(query)) |> render()
      assert html =~ "there"
      refute html =~ ~r/(Digest |Runs |key-)here/
    end
  end

  test "a site admin has no such filter and never another site's rows, by address or by event",
       ctx do
    rows!([actor: ctx.admin, tenant: ctx.site.id], "here")
    rows!([actor: ctx.other_admin, tenant: ctx.other.id], "there")

    for {path, table, row} <- lists() do
      glue = if String.contains?(path, "?"), do: "&", else: "?"
      view = open(ctx.admin_conn, path <> glue <> "site=" <> ctx.other.id)
      refute has_element?(view, "[id^=search-select-#{table}][id$=-site]"), path

      view
      |> with_target("##{table}")
      |> render_hook("relation_select", %{
        "filter" => "site",
        "id" => ctx.other.id,
        "label" => ctx.other.name
      })

      html = view |> settled() |> render()
      assert {path, html =~ row <> "here"} == {path, true}
      refute html =~ row <> "there", path
      refute html =~ ctx.other.name, path
    end

    view = open(ctx.admin_conn, Routes.people_path(site: ctx.other.id))
    refute render(view) =~ People.display(ctx.other_admin)
  end
end
