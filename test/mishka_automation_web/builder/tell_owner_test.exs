# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.TellOwnerTest do
  @moduledoc """
  "Tell the owner" in the builder's Workflow tab: it shows the workflow's choice and saves a new
  one at once, as One workflow's Settings tab does, for a master and for a site's admin; a
  project editor who may not change the settings is refused in a sentence.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.TellOwner
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("tell@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin, project: project}
  end

  defp tell_owner(%{workflow: workflow, admin: admin, site: site}) do
    Ash.get!(Workflow, workflow.id, actor: admin, tenant: site.id).tell_owner
  end

  defp open(conn, workflow) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})
    view
  end

  # The save reaches the rail by `send_update`, and the rail's toast is one more message the page
  # sends itself while handling it; the first render waits for the update, the second for the
  # toast.
  defp choose(view, value) do
    view
    |> form("#workflow-tell-owner-form", %{"form" => %{"tell_owner" => value}})
    |> render_submit()

    render(view)
  end

  test "the Workflow tab shows the workflow's choice and a master saves another at once", ctx do
    view = open(ctx.conn, ctx.workflow)

    assert has_element?(
             view,
             "#workflow-tell-owner-form select[name='form[tell_owner]'] option[selected][value=admin]"
           )

    choose(view, "email")

    assert tell_owner(ctx) == :email

    assert render(view) =~
             "Its owner now hears of failures and held runs in the admin and by email."

    assert has_element?(
             view,
             "#workflow-tell-owner-form select[name='form[tell_owner]'] option[selected][value=email]"
           )
  end

  test "a workflow told in a chat shows that choice, not an empty one", ctx do
    Ash.Seed.update!(ctx.workflow, %{tell_owner: :chat})
    view = open(ctx.conn, ctx.workflow)

    assert has_element?(
             view,
             "#workflow-tell-owner-form select[name='form[tell_owner]'] option[selected][value=chat]"
           )
  end

  test "a site's admin saves it on their own site", ctx do
    site_admin = create_admin("site-tell@example.com", ctx.site.id)
    conn = log_in(build_conn_for_host(), site_admin)
    view = open(conn, ctx.workflow)

    choose(view, "email")
    assert tell_owner(ctx) == :email
  end

  test "an editor of the project who may not change its settings is refused and nothing changes",
       ctx do
    editor =
      create_admin("editor-tell@example.com", ctx.site.id, ["admin:dashboard:automation:workflow"])

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: editor.id, role: :editor},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert {:error, _refused} =
             TellOwner
             |> Ash.Changeset.for_create(
               :keep,
               %{workflow_id: ctx.workflow.id, tell_owner: :email},
               actor: editor
             )
             |> Ash.create(actor: editor)

    assert tell_owner(ctx) == :admin
  end
end
