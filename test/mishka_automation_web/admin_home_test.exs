# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AdminHomeTest do
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  setup :serve_localhost!

  defp home(user) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), "/admin/dashboard/automation")
    render_async(view)
    view
  end

  test "the sidebar entry opens the Automation dashboard for an admin", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation")
    render_async(view)

    assert has_element?(view, "[data-testid=automation-home]")
    assert has_element?(view, "h1", "Everything that is working for you")
    assert has_element?(view, "[data-testid=list-empty]", "No workflow yet")
  end

  describe "how many workflows" do
    test "a site with no workflow is told it has none", %{site: site} do
      user = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      view = home(user)

      assert has_element?(view, "[data-testid=automation-home-empty]", "No workflow yet")
      refute has_element?(view, "[data-testid=automation-home-workflows]")
    end

    test "a site with drafts is told how many, with a link to Workflows", %{site: site} do
      user = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      opts = [actor: user, tenant: site.id]
      project = create_project!(%{name: "Content"}, opts)

      for name <- ["One", "Two"],
          do: create_workflow!(%{project_id: project.id, name: name}, opts)

      view = home(user)

      assert {{:ok, %{workflows: 2, drafts: 2}}, ["mishka_automation_workflows"]} =
               queries(fn -> MishkaAutomation.Workflow.Page.Lanes.totals(user) end)

      refute has_element?(view, "[data-testid=automation-home-empty]")
      assert has_element?(view, "[data-testid=automation-home-workflows]", "2 workflows")
      assert has_element?(view, "[data-testid=automation-home-workflows]", "2 drafts")

      assert has_element?(
               view,
               "[data-testid=automation-home-workflows-more][href='/admin/dashboard/automation/workflows']"
             )
    end

    test "a master counts every site on All sites and one site once it is picked", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      other = create_site!(name: "elsewhere")

      for site <- [ctx.site, other] do
        opts = [actor: master, tenant: site.id]
        project = create_project!(%{name: "Content"}, opts)
        create_workflow!(%{project_id: project.id, name: "Watch"}, opts)
      end

      assert has_element?(home(master), "[data-testid=automation-home-workflows]", "2 workflows")

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      assert has_element?(home(master), "[data-testid=automation-home-workflows]", "1 workflow")
    end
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

  test "the entry is a link under Plugins with its pages under it, and every page is gated" do
    assert [
             %{key: "automation", group: "plugins", path: "/admin/dashboard/automation"},
             %{key: "automation.workflows", parent: "automation"},
             %{key: "automation.workflows.show", nav: false, mark: "automation.workflows"},
             %{key: "automation.runs", parent: "automation.workflows"},
             %{key: "automation.runs.show", nav: false, mark: "automation.runs"},
             %{key: "automation.templates", parent: "automation.workflows"},
             %{key: "automation.decisions", parent: "automation"},
             %{key: "automation.library", parent: "automation"},
             %{key: "automation.trust", parent: "automation"},
             %{key: "automation.people", parent: "automation"},
             %{key: "automation.people.person", nav: false, mark: "automation.people"},
             %{key: "automation.library.step", nav: false, mark: "automation.library"},
             %{key: "automation.library.tool", nav: false, mark: "automation.library"},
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
