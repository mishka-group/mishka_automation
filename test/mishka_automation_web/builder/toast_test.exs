# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ToastTest do
  @moduledoc """
  The builder's forms say #33's sentences as toasts on the builder page, through the builder's
  seam (`MishkaCmsBuilderWeb.Live.KindHost.flash/2`), and a toolbar's window closes once its
  change is made.
  """
  use MishkaAutomation.DataCase, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomationWeb.Builder.{Document, FormWindow, Parts, WorkflowKind}
  alias MishkaCmsBuilder.Document.Graph, as: GraphDocument
  alias MishkaCmsBuilder.DocumentSession

  @draft %{
    "trigger" => %{"type" => "manual"},
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      }
    ]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Wait", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    {:ok, loaded} = Document.load(%{id: workflow.id, actor: admin})

    {:ok, session} =
      DocumentSession.open(%{
        kind: WorkflowKind,
        document_module: GraphDocument,
        resource_id: workflow.id,
        site_id: site.id,
        actor_id: admin.id,
        document: loaded.document,
        view: "canvas",
        meta: loaded.meta
      })

    on_exit(fn -> DocumentSession.close(session.token) end)
    %{admin: admin, session: session}
  end

  test "a part's sentence is asked of the builder page as a toast" do
    socket = %Phoenix.LiveView.Socket{}
    assert Parts.say(socket, :info, ~s(The step is called "Pause" now.)) == socket
    assert_received {:kind_flash, :info, ~s(The step is called "Pause" now.)}
  end

  test "a toolbar's form says its sentence and closes its window once the change is made", ctx do
    made = Edits.made(:rename_step, %{subject: "wait", name: "Pause"})

    socket = %Phoenix.LiveView.Socket{
      assigns: %{
        __changed__: %{},
        session: ctx.session,
        current_user: ctx.admin,
        form: :rename_step,
        close: nil
      }
    }

    {:ok, _socket} = FormWindow.update(%{saved: made}, socket)

    assert_received {:kind_flash, :info, said}
    assert said =~ "Pause"
    assert_received :kind_close_window
  end

  test "renaming the workflow puts the new name in the title in place, toast kept", ctx do
    renamed = %{
      workflow_id: ctx.session.resource_id,
      name: "Pause first",
      said: ~s(The workflow is called "Pause first" now.)
    }

    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, session: ctx.session}}
    {:ok, next} = FormWindow.RenameWorkflow.update(%{saved: renamed}, socket)

    assert_received {:kind_flash, :info, ~s(The workflow is called "Pause first" now.)}
    assert_received {:kind_retitle, "Pause first"}
    assert_received :kind_close_window
    refute next.redirected

    {:ok, session} = DocumentSession.fetch(ctx.session.token)
    assert [%{label: "Renamed to Pause first", index: nil}] = DocumentSession.entries(session)
  end

  test "a window's button is not pressable until its form is drawn" do
    html =
      render_component(&FormWindow.Frame.frame/1,
        id: "rename",
        icon: "edit",
        title: "Rename",
        sub: "Its name",
        form_id: "rename-workflow",
        button: "Rename",
        inner_block: [%{inner_block: fn _changed, _arg -> "" end}]
      )

    button =
      html |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=builder-window-save]")

    classes = button |> LazyHTML.attribute("class") |> hd()

    assert classes =~ "pointer-events-none"
    assert classes =~ "group-has-[form]/window:pointer-events-auto"
    assert html =~ "group/window"
  end
end
