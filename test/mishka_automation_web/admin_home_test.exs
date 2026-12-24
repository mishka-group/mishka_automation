# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AdminHomeTest do
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.Switch
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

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

  test "any Automation area opens the pages, and nothing else does" do
    site = create_site!()
    gate = [permissions: MishkaAutomationWeb.SidebarMenu.permissions("automation")]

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
             MishkaAutomationWeb.Routes.routes(:admin_standalone)

    assert MishkaAutomationWeb.SidebarMenu.permissions("automation.workflows.builder") ==
             MishkaCmsCore.Builder.Kind.Info.editor_permissions!(
               MishkaAutomationWeb.Builder.WorkflowKind
             )

    assert MishkaAutomationWeb.Routes.builder_path("w1", step: "fetch") ==
             "/admin/dashboard/automation/workflows/w1/edit?step=fetch"

    assert %{href: _builder} =
             MishkaAutomationWeb.Routes.link_to(
               MishkaAutomationWeb.Routes.builder_path("w1", step: "fetch")
             )

    assert %{navigate: _page} =
             MishkaAutomationWeb.Routes.link_to(MishkaAutomationWeb.Routes.workflow_path("w1"))

    assert MishkaCmsCore.Builder.Kind.Info.editor_selection_params!(
             MishkaAutomationWeb.Builder.WorkflowKind
           )
           |> Keyword.take([:node, :container]) == [node: "step", container: "group"]

    assert {:ok, "The builder needs a wide screen." <> _rest} =
             MishkaCmsCore.Builder.Kind.Info.chrome_narrow_notice(
               MishkaAutomationWeb.Builder.WorkflowKind
             )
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

  test "the entry is a link under Plugins with its pages under it, and every page is gated" do
    assert [
             %{
               key: "automation.overview",
               parent: "automation",
               path: "/admin/dashboard/automation"
             },
             %{key: "automation", group: "plugins", path: "/admin/dashboard/automation"},
             %{
               key: "automation.control_room",
               parent: "automation.overview",
               path: "/admin/dashboard/automation/control"
             },
             %{key: "automation.workflows", parent: "automation"},
             %{key: "automation.workflows.show", nav: false, mark: "automation.workflows"},
             %{key: "automation.runs", parent: "automation.workflows"},
             %{key: "automation.runs.show", nav: false, mark: "automation.runs"},
             %{key: "automation.templates", parent: "automation.workflows"},
             %{key: "automation.decisions", parent: "automation"},
             %{key: "automation.bots", parent: "automation"},
             %{key: "automation.bot", nav: false, mark: "automation.bots"},
             %{key: "automation.team", nav: false, mark: "automation.bots"},
             %{key: "automation.channel", nav: false, mark: "automation.bots"},
             %{key: "automation.channel.connect", nav: false, mark: "automation.bots"},
             %{key: "automation.agents", parent: "automation"},
             %{key: "automation.agents.job", nav: false, mark: "automation.agents"},
             %{key: "automation.agents.machine", nav: false, mark: "automation.agents"},
             %{key: "automation.channel.practice", nav: false, mark: "automation.bots"},
             %{key: "automation.library", parent: "automation"},
             %{
               key: "automation.hub",
               parent: "automation.library",
               path: "/admin/dashboard/automation/hub"
             },
             %{
               key: "automation.knowledge",
               parent: "automation.library",
               path: "/admin/dashboard/automation/knowledge"
             },
             %{key: "automation.knowledge.note", nav: false, mark: "automation.knowledge"},
             %{key: "automation.eval_suite", nav: false, mark: "automation.evals"},
             %{key: "automation.hub.clients", nav: false, mark: "automation.hub"},
             %{key: "automation.hub.client", nav: false, mark: "automation.hub"},
             %{key: "automation.hub.server", nav: false, mark: "automation.hub"},
             %{key: "automation.hub.mcp", nav: false, mark: "automation.hub"},
             %{key: "automation.trust", parent: "automation"},
             %{key: "automation.checks", nav: false, mark: "automation.evals"},
             %{key: "automation.evals", parent: "automation"},
             %{key: "automation.people", parent: "automation"},
             %{key: "automation.people.person", nav: false, mark: "automation.people"},
             %{key: "automation.library.step", nav: false, mark: "automation.library"},
             %{key: "automation.library.tool", nav: false, mark: "automation.library"},
             %{key: "automation.library.skill", nav: false, mark: "automation.library"},
             %{key: "automation.projects", parent: "automation"},
             %{key: "automation.settings", parent: "automation"},
             %{key: "automation.settings.connection", nav: false, mark: "automation.settings"},
             %{key: "automation.settings.provider", nav: false, mark: "automation.settings"},
             %{key: "automation.settings.plugin", nav: false, mark: "automation.settings"},
             %{key: "automation.workflows.builder", nav: false, mark: "automation.workflows"}
           ] = MishkaAutomationWeb.SidebarMenu.items()

    # A page with a record in its address is declared by the part before it, which keeps its
    # entry marked while it is open. An address that only opens a part of a page, such as
    # /settings/connections, is gated by the entry of that page.
    for {:live, path, module, _action} <- MishkaAutomationWeb.Routes.routes(:admin) do
      static = "/admin/dashboard" <> (path |> String.split("/:") |> hd())

      assert Enum.any?(
               MishkaAutomationWeb.SidebarMenu.items(),
               &(&1.module == module and String.starts_with?(static, &1.path))
             ),
             path
    end
  end
end
