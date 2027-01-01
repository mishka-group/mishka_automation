# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.SaveTemplateTest do
  @moduledoc """
  "Save as a template" in the workflow builder's ••• menu (#111): the entry opens One workflow's
  form in the builder's window, the template it saves is listed with the others and a toast says
  its group, and a person the builder's `load/1` says may not save sees no entry and has a forged
  press refused.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Template
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Template.SaveWindow
  alias MishkaCmsBuilder.Document.Graph, as: GraphDocument
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @areas ["admin:dashboard:automation:workflow", "admin:dashboard:automation:template"]

  @draft %{
    "meta" => %{"name" => "Weekly digest", "description" => "Sends the weekly digest."},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      }
    ],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    editor = create_user_with_permissions!(@areas, site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Content"}, opts)
    workflow = create_workflow!(%{name: "Digest", project_id: project.id, draft: @draft}, opts)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: editor.id, role: :editor},
      opts
    )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{editor: editor, workflow: workflow}
  end

  defp open(user, workflow) do
    {:ok, view, _html} =
      live(log_in(build_conn_for_host(), user), Routes.builder_path(workflow.id))

    view
  end

  test "the More entry saves the workflow as a template, listed with the others", ctx do
    view = open(ctx.editor, ctx.workflow)

    assert has_element?(view, "#pb-kind-more-save_template", words("Save as a template"))
    refute has_element?(view, "#pb-kind-top-save_template")

    view |> element("#pb-kind-more-save_template") |> render_click()
    assert has_element?(view, "[data-testid=builder-save-template]")
    html = render(view)
    assert unmarked(html) =~ "People of the Content project"
    refute unmarked(html) =~ "Every site of this install"

    view
    |> element("#pb-kind-window-body-save-template-form")
    |> render_submit(%{
      "form" => %{
        "workflow_id" => ctx.workflow.id,
        "name" => "Digest, ready made",
        "who" => "project",
        "group" => "Monitoring"
      }
    })

    assert unmarked(flashes(view)) =~ ~r/It is in the group (&quot;|")Monitoring/
    refute has_element?(view, "[data-testid=builder-save-template]")

    assert [%{name: "Digest, ready made", group: "Monitoring"}] =
             %{actor: ctx.editor, site_id: ctx.site.id}
             |> Template.list()
             |> Enum.filter(& &1.saved?)
  end

  test "a person the builder's load says may not save sees no entry; a forged press does nothing",
       ctx do
    {:ok, loaded} = Document.load(%{id: ctx.workflow.id, actor: ctx.editor})
    assert loaded.meta.may_save_template?

    {:ok, _session} =
      DocumentSession.open(%{
        kind: WorkflowKind,
        document_module: GraphDocument,
        resource_id: ctx.workflow.id,
        site_id: ctx.site.id,
        actor_id: ctx.editor.id,
        document: loaded.document,
        view: "canvas",
        meta: %{loaded.meta | may_save_template?: false},
        saved_at: loaded.saved_at
      })

    view = open(ctx.editor, ctx.workflow)

    refute has_element?(view, "#pb-kind-more-save_template")
    assert has_element?(view, "#pb-kind-more-undo")

    render_hook(view, "kind_action", %{"key" => "save_template"})
    refute has_element?(view, "[data-testid=builder-save-template]")

    assert Enum.filter(
             Template.list(%{actor: ctx.editor, site_id: ctx.site.id}),
             & &1.saved?
           ) == []
  end

  test "the builder's form starts as One workflow's does" do
    workflow = %{
      id: "w1",
      site_id: "s1",
      name: "Digest",
      project: %{name: "Content"},
      draft: @draft
    }

    assert %{
             site_id: "s1",
             workflow_id: "w1",
             name: "Digest",
             description: "Sends the weekly digest.",
             who: "project",
             asks: ["approver"]
           } = SaveWindow.defaults(workflow)

    call = %{"id" => "call", "type" => "http", "settings" => %{"connection" => "Shop"}}
    signs_in = update_in(workflow.draft["steps"], &[call | &1])
    assert %{asks: ["connection", "approver"]} = SaveWindow.defaults(signs_in)

    refute SaveWindow.Builder.may_save_template?(%{session: %{meta: %{}}})
    assert SaveWindow.Builder.may_save_template?(%{session: %{meta: %{may_save_template?: true}}})
  end
end
