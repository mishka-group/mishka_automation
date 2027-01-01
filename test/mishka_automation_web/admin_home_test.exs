# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AdminHomeTest do
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomationWeb.{Routes, SidebarMenu}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Sidebar
  alias MishkaCmsCore.Sidebar.Counts

  setup :serve_localhost!

  test "the sidebar entry opens the Automation dashboard for an admin", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation")
    render_async(view)

    assert has_element?(view, "[data-testid=automation-home]")
    assert has_element?(view, "h1", "Everything that is working for you")
    assert has_element?(view, "[data-testid=overview-floor-empty]")
  end

  test "Templates in the head opens the gallery", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation")

    {:ok, gallery, _html} =
      view
      |> element("[data-testid=home-templates]", "Templates")
      |> render_click()
      |> follow_redirect(conn, "/admin/dashboard/automation/templates")

    assert has_element?(gallery, "[data-testid=templates-page]")
  end

  test "a site's Overview and Workflows stay open while its Automation is off, and say so at once",
       %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    conn = log_in(build_conn_for_host(), admin)
    band = "[data-testid=page-off-band]"

    views =
      for path <- ["", "/workflows"] do
        {:ok, view, _html} = live(conn, "/admin/dashboard/automation" <> path)
        render_async(view)
        refute has_element?(view, band)
        view
      end

    {:ok, _why} = Switch.off(admin, site.id, "Moving the shop")

    for view <- views do
      assert has_element?(view, band, words("Automation is off on #{site.name}"))
      assert has_element?(view, band, words("Moving the shop"))
      assert has_element?(view, band <> " a[href='/admin/dashboard/automation/settings']")
    end

    :ok = Switch.on(admin, site.id)
    for view <- views, do: refute(has_element?(view, band))
  end

  test "the page carries the design's motion styles once", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation")

    # The test host serves no CSP nonce; the real host does, and `design_styles/1` passes it on
    # (`MishkaAutomationWeb.ComponentsTest`).
    assert view |> element("style[data-testid=automation-styles]") |> render() =~ "mk-stripes"
  end

  # The number beside an entry is the whole site's, so the CMS draws it for these people alone.
  test "the number of an entry is for who reads all it counts" do
    site = create_site!()

    held = fn permission ->
      create_user_with_permissions!(["admin:dashboard:automation" <> permission],
        site_id: site.id
      )
    end

    whole = held.(":*")
    master = create_user_with_permissions!(["admin:dashboard:automation:workflow"])
    keys = ["automation.workflows", "automation.decisions", "automation.bots"]
    on_exit(fn -> for key <- keys, do: Counts.put(key, 0, :plain, site.id) end)
    items = Map.new(SidebarMenu.items(), &{&1.key, &1})

    for {key, narrow, permissions} <- [
          {"automation.workflows", ":workflow", ["admin:dashboard:automation:*"]},
          {"automation.decisions", ":workflow", ["admin:dashboard:automation:*"]},
          {"automation.decisions", ":decision", ["admin:dashboard:automation:*"]},
          {"automation.bots", ":channels", SidebarMenu.permissions("automation.bot")}
        ] do
      person = held.(narrow)
      assert SidebarMenu.opens?(person, key)
      refute SidebarMenu.counts?(person, key), "#{key} of #{narrow}"
      assert SidebarMenu.counts?(whole, key)
      assert SidebarMenu.counts?(master, key)
      assert items[key].count_permissions == permissions

      :ok = Counts.put(key, 3, :plain, site.id)
      refute is_map_key(Sidebar.counts(person), key)
      assert {3, _tone} = Sidebar.counts(whole)[key]
      assert is_map_key(Sidebar.counts(master), key)
    end

    assert SidebarMenu.counts?(held.(":bots"), "automation.bots")

    counted = for item <- SidebarMenu.items(), item.count_label, do: item.key
    for key <- counted, do: assert(SidebarMenu.counts?(whole, key))
  end

  test "any Automation area opens the pages, and nothing else does" do
    site = create_site!()
    gate = [permissions: SidebarMenu.permissions("automation")]

    workflows =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: site.id)

    blog = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: site.id)

    assert AccessPermissions.match?(workflows, %{}, gate)
    refute AccessPermissions.match?(blog, %{}, gate)
  end

  test "the workflow builder is routed to the builder's page with the kind's key, and gated by the workflow area" do
    assert [
             {:live, "/automation/workflows/:id/edit", MishkaCmsBuilderWeb.Live.BuilderLive,
              :"automation.workflow"}
           ] =
             Routes.routes(:admin_standalone)

    assert SidebarMenu.permissions("automation.workflows.builder") ==
             MishkaCmsCore.Builder.Kind.Info.editor_permissions!(
               MishkaAutomationWeb.Builder.WorkflowKind
             )

    assert Routes.builder_path("w1", step: "fetch") ==
             "/admin/dashboard/automation/workflows/w1/edit?step=fetch"

    assert %{href: _builder} =
             Routes.link_to(Routes.builder_path("w1", step: "fetch"))

    assert %{navigate: _page} =
             Routes.link_to(Routes.workflow_path("w1"))

    assert MishkaCmsCore.Builder.Kind.Info.editor_selection_params!(
             MishkaAutomationWeb.Builder.WorkflowKind
           )
           |> Keyword.take([:node, :container]) == [node: "step", container: "group"]

    assert {:ok, "The builder needs a wide screen." <> _rest} =
             MishkaCmsCore.Builder.Kind.Info.chrome_narrow_notice(
               MishkaAutomationWeb.Builder.WorkflowKind
             )
  end

  test "on a phone the page of one thing leads back to its list, and a list has the menu" do
    root = "/admin/dashboard/automation"

    for {path, list} <- [
          {Routes.workflow_path("w1"), Routes.workflows_path()},
          {Routes.bot_path("b1"), Routes.bots_path()}
        ],
        do: assert(%{menu: "automation", back: %{path: ^list}} = Sidebar.section(path))

    for path <- [root, Routes.workflows_path(), Routes.bots_path()] do
      assert %{menu: "automation"} = section = Sidebar.section(path)
      refute is_map_key(section, :back)
    end
  end

  test "the Overview is the first entry under Automation, marked on the home page" do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    menu = MishkaCmsCore.Sidebar.menu(admin, "/admin/dashboard/automation")

    assert menu.trail == ["automation", "automation.overview"]

    assert %{children: [%{key: "automation.overview"} | _rest]} =
             menu.main
             |> Enum.flat_map(&Map.get(&1, :items, [&1]))
             |> Enum.find(&(&1.key == "automation"))

    assert MishkaCmsCore.Sidebar.menu(admin, "/admin/dashboard/automation/runs").trail ==
             ["automation", "automation.workflows", "automation.runs"]

    assert MishkaCmsCore.Sidebar.menu(admin, "/admin/dashboard/automation/control").trail ==
             ["automation", "automation.overview", "automation.control_room"]
  end

  # The menu every board of the design has, on a wide page and in a phone's sheet, with what the
  # owner chose: "Autonomy levels" for the boards' "Trust and budgets", and Projects under People.
  @design [
    {"Overview", ["Control room"]},
    {"Workflows", ["Runs", "Templates"]},
    {"Decisions", []},
    {"Bots", []},
    {"Library", ["MCP hub", "Knowledge"]},
    {"Autonomy levels", ["Checks and learning", "Evals"]},
    {"Coding agents", []},
    {"People", ["Projects"]},
    {"Settings", []}
  ]

  # The entry each other page keeps marked, as its board does.
  @marks %{
    "workflows.show" => "workflows",
    "workflows.builder" => "workflows",
    "runs.show" => "runs",
    "bot" => "bots",
    "team" => "bots",
    "channel" => "bots",
    "channel.connect" => "bots",
    "channel.practice" => "bots",
    "library.step" => "library",
    "library.tool" => "library",
    "library.skill" => "library",
    "hub.clients" => "hub",
    "hub.client" => "hub",
    "hub.server" => "hub",
    "hub.site_server" => "hub",
    "hub.mcp" => "hub",
    "knowledge.note" => "knowledge",
    "eval_suite" => "evals",
    "agents.job" => "agents",
    "agents.machine" => "agents",
    "people.person" => "people",
    "settings.connection" => "settings",
    "settings.provider" => "settings",
    "settings.plugin" => "settings"
  }

  defp tree(entries),
    do: Enum.map(entries, &{&1.label, Enum.map(&1.children, fn e -> e.label end)})

  test "the menu is the design's, with Projects under People: its names, their order, and what stands under each" do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    assert %{group: "plugins", path: "/admin/dashboard/automation", children: children} =
             MishkaCmsCore.Sidebar.menu(admin).main
             |> Enum.flat_map(&Map.get(&1, :items, [&1]))
             |> Enum.find(&(&1.key == "automation"))

    assert tree(children) == @design
    assert admin |> MishkaCmsCore.Sidebar.section_menu("automation") |> tree() == @design

    below = for entry <- children, child <- entry.children, do: child.children
    assert Enum.all?(below, &(&1 == []))

    # The Overview's "What you may open" lists them in the same order.
    listed = Enum.map(SidebarMenu.opened(admin), & &1.label)
    [_overview | in_order] = Enum.flat_map(@design, fn {name, under} -> [name | under] end)
    assert listed == in_order
  end

  test "every page that is no entry keeps the design's one marked, its group open" do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    marks =
      for %{nav: false, key: "automation." <> key, mark: "automation." <> mark} <-
            SidebarMenu.items(),
          into: %{},
          do: {key, mark}

    assert marks == @marks

    for {path, trail} <- [
          {"evals/knowledge", ["automation.trust", "automation.evals"]},
          {"checks", ["automation.trust", "automation.checks"]},
          {"runs/one", ["automation.workflows", "automation.runs"]},
          {"hub/clients/one", ["automation.library", "automation.hub"]},
          {"settings/plugins/one", ["automation.settings"]},
          {"projects", ["automation.people", "automation.projects"]}
        ],
        do:
          assert(
            MishkaCmsCore.Sidebar.menu(admin, "/admin/dashboard/automation/" <> path).trail ==
              ["automation" | trail]
          )
  end

  test "Checks and learning and Evals each leave the menu with their feature" do
    features = Application.get_env(:mishka_automation, :features, [])
    on_exit(fn -> Application.put_env(:mishka_automation, :features, features) end)

    for {feature, key} <- [checks: "automation.checks", evals: "automation.evals"] do
      Application.put_env(:mishka_automation, :features, [{feature, false}])

      under =
        for %{nav: true, parent: "automation.trust"} = item <- SidebarMenu.items(), do: item.key

      assert under == ["automation.checks", "automation.evals"] -- [key]
    end
  end

  test "who may open Evals or Checks and not Autonomy levels is led there, with no link to it",
       %{site: site} do
    for {area, path, other} <- [{"evals", "evals", "checks"}, {"checks", "checks", "evals"}] do
      person =
        create_user_with_permissions!(["admin:dashboard:automation:" <> area], site_id: site.id)

      refute SidebarMenu.opens?(person, "automation.trust")
      conn = log_in(build_conn_for_host(), person)

      {:ok, home, _html} = live(conn, "/admin/dashboard/automation")
      render_async(home)
      assert has_element?(home, "[data-testid='overview-opened-automation.#{path}']")
      refute has_element?(home, "[data-testid='overview-opened-automation.#{other}']")

      {:ok, view, _html} = live(conn, "/admin/dashboard/automation/" <> path)
      render_async(view)
      assert has_element?(view, "[data-testid=page-crumbs]", "Autonomy levels")
      refute has_element?(view, "[data-testid=page-crumbs] a[href$='/automation/trust']")
    end
  end

  test "every page is gated" do
    # A page with a record in its address is declared by the part before it, which keeps its
    # entry marked while it is open. An address that only opens a part of a page, such as
    # /settings/connections, is gated by the entry of that page.
    for {:live, path, module, _action} <- Routes.routes(:admin) do
      static = "/admin/dashboard" <> (path |> String.split("/:") |> hd())

      assert Enum.any?(
               SidebarMenu.items(),
               &(&1.module == module and String.starts_with?(static, &1.path))
             ),
             path
    end
  end
end
