# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SaveTemplateTest do
  @moduledoc """
  "Save as a template" on One workflow (#56, #34): the "More actions" entry opens its form, the
  template it saves is listed under "Saved here" with "Saved by you", and only a master is
  offered "Every site of this install".
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Templates

  @draft %{
    "meta" => %{"name" => "Weekly digest", "description" => "Sends the weekly digest."},
    "trigger" => %{"type" => "manual"},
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
    project = MishkaAutomation.create_project!(%{name: "Content"}, opts)

    workflow =
      MishkaAutomation.create_workflow!(%{project_id: project.id, draft: @draft}, opts)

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
    refute render(view) =~ "Every site of this install"

    view
    |> element("#workflow-save-template-0-form")
    |> render_submit(%{
      "form" => %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Digest, ready made",
        "description" => "The weekly digest, asked first.",
        "asks" => ["approver"]
      }
    })

    assert render(view) =~ "was saved as a template."

    [entry] =
      %{actor: ctx.admin, site_id: ctx.site.id}
      |> Templates.list()
      |> Enum.filter(& &1.saved?)

    assert entry.name == "Digest, ready made"
    assert entry.group == "Saved here"
    refute entry.every_site?
    assert [%{name: "Ask", kind: :human}] = entry.steps

    {:ok, view, _html} = live(ctx.site_conn, "/admin/dashboard/automation/templates")
    render_async(view)
    assert has_element?(view, "[data-testid='templates-chip-Saved here']", "1")
    assert has_element?(view, "[data-testid='template-source-#{entry.key}']", "Saved by you")
  end

  test "a master is offered every site of this install, and the template is the whole install's",
       ctx do
    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

    view |> element("[data-testid=workflow-menu-save_template]") |> render_click()
    assert render(view) =~ "Every site of this install"

    view
    |> element("#workflow-save-template-0-form")
    |> render_submit(%{
      "form" => %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Digest everywhere",
        "every_site" => "true"
      }
    })

    assert render(view) =~ "was saved as a template."

    assert [%{name: "Digest everywhere", every_site?: true}] =
             %{actor: ctx.admin, site_id: ctx.site.id}
             |> Templates.list()
             |> Enum.filter(& &1.saved?)
  end
end
