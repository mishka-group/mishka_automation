# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunWhileOffPageTest do
  @moduledoc """
  "Run now" while Automation is off for the site (#31): each window that starts a run says at the top,
  as it opens, that nothing starts, who switched it off and why, and its button can't be pressed. For a
  site admin and a master who works in the site.
  """
  # serve_localhost!/1 caches the master site for the node; the site's switch is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.NeededTool, only: [draft: 2]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @note "[data-testid=run-off-note]"
  @pale "[data-testid=run-start][disabled]"

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft(["log"], [])}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    {:ok, workflow: workflow, run: run, people: [ctx.admin, master]}
  end

  defp off!(ctx), do: {:ok, _why} = Switch.off(ctx.admin, ctx.site.id, "Moving the shop")

  defp open!(person, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(path)
    render_async(view)
    view
  end

  defp said!(view) do
    note = view |> element(@note) |> render() |> unmarked()
    assert note =~ "Automation is switched off on this site, so nothing starts."
    assert note =~ "Moving the shop"
    assert note =~ "Switched off by"
    assert has_element?(view, @pale)
  end

  test "the list, one workflow and one run say it as their window opens", ctx do
    off!(ctx)

    for person <- ctx.people do
      list = open!(person, "/admin/dashboard/automation/workflows")
      send(list.pid, {:row_action, "run_now", %{"id" => ctx.workflow.id}})
      said!(list)

      one = open!(person, Routes.workflow_path(ctx.workflow.id))
      one |> element("[data-testid=workflow-run-now]") |> render_click()
      said!(one)

      run = open!(person, Routes.run_path(ctx.run.id))
      render_click(run, "run_again", %{})
      said!(run)
    end
  end

  test "an open workflow follows the switch, and says nothing while it is on", ctx do
    view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id))
    refute has_element?(view, @note)
    assert has_element?(view, "[data-testid=run-start]:not([disabled])")

    off!(ctx)
    said!(view)

    :ok = Switch.on(ctx.admin, ctx.site.id)
    refute has_element?(view, @note)
    refute has_element?(view, @pale)
  end
end
