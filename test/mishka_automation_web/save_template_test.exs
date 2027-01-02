# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SaveTemplateTest do
  @moduledoc """
  "Save as a template" on One workflow (#56, #34, #112): the "More actions" entry opens its form
  (who may use it, what its setup asks, the icon, tint and group of its card), the template it
  saves is listed under "Saved here" with "Saved by you", and only a master is offered "Every site
  of this install".
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Template

  @draft %{
    "meta" => %{"name" => "Weekly digest", "description" => "Sends the weekly digest."},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Content"}, opts)

    workflow =
      create_workflow!(%{project_id: project.id, draft: @draft}, opts)

    %{
      admin: admin,
      workflow: workflow,
      site_conn: narrow_conn(site, ["admin:dashboard:automation:*"])
    }
  end

  test "the menu entry saves the workflow as a template of the site, under Saved here", ctx do
    {:ok, view, _html} =
      live(ctx.site_conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

    view |> element("[data-testid=workflow-menu-save_template]") |> render_click()
    assert has_element?(view, "[data-testid=workflow-save-template]")
    html = render(view)
    assert unmarked(html) =~ "People of the Content project"
    assert unmarked(html) =~ "Everyone on this site"
    refute unmarked(html) =~ "Every site of this install"
    assert unmarked(html) =~ "Who answers cards"
    # No step signs in, so its setup has no connection to ask for.
    refute has_element?(view, "[data-testid=workflow-save-template] [value=connection]")
    refute has_element?(view, "[data-testid=workflow-save-template]", words("Budget"))

    view
    |> element("#workflow-save-template-0-form")
    |> render_submit(%{
      "form" => %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Digest, ready made",
        "description" => "The weekly digest, asked first.",
        "who" => "project",
        "asks" => ["approver"]
      }
    })

    assert unmarked(render(view)) =~ ~r/It is in the group (&quot;|")Saved here/

    [entry] =
      %{actor: ctx.admin, site_id: ctx.site.id}
      |> Template.list()
      |> Enum.filter(& &1.saved?)

    assert unmarked(entry.name) == "Digest, ready made"
    assert unmarked(entry.group) == "Saved here"
    assert [%{name: "Ask", kind: :human}] = entry.steps

    {:ok, view, _html} = live(ctx.site_conn, "/admin/dashboard/automation/templates")
    render_async(view)
    assert has_element?(view, "[data-testid='templates-chip-Saved here']", words("1"))

    assert has_element?(
             view,
             "[data-testid='template-source-#{entry.key}']",
             words("Saved by you")
           )
  end

  test "a master saves it on the workflow's site, which the page names", ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

    view |> element("[data-testid=workflow-menu-save_template]") |> render_click()
    refute render(view) =~ "Every site of this install"
    assert has_element?(view, "#workflow-save-template-0-form")
    assert has_element?(view, "[data-role=site-label]", ctx.site.name)

    view
    |> element("#workflow-save-template-0-form")
    |> render_submit(%{
      "form" => %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Digest by a master",
        "who" => "site"
      }
    })

    assert render(view) =~ "is saved."

    assert [%{name: "Digest by a master", origin: {:saved, %{site_id: site_id}}}] =
             %{actor: ctx.admin, site_id: ctx.site.id}
             |> Template.list()
             |> Enum.filter(& &1.saved?)

    assert site_id == ctx.site.id
  end

  test "the card takes the icon, tint and group chosen, and the toast names the group", ctx do
    {:ok, view, _html} =
      live(ctx.site_conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

    view |> element("[data-testid=workflow-menu-save_template]") |> render_click()

    view
    |> element("#workflow-save-template-0-form")
    |> render_submit(%{
      "form" => %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Digest bell",
        "who" => "site",
        "icon" => "bell",
        "tint" => "green",
        "group" => "Monitoring"
      }
    })

    assert unmarked(render(view)) =~ ~r/It is in the group (&quot;|")Monitoring/

    [entry] =
      %{actor: ctx.admin, site_id: ctx.site.id}
      |> Template.list()
      |> Enum.filter(& &1.saved?)

    assert %{icon: "bell", tint: :green, group: "Monitoring"} = entry

    {:ok, view, _html} =
      live(ctx.site_conn, "/admin/dashboard/automation/templates?cat=Monitoring")

    render_async(view)
    assert has_element?(view, "[data-testid='template-card-#{entry.key}']")
    refute has_element?(view, "[data-testid='templates-chip-Saved here']")
  end
end
