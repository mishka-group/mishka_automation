# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AuditUndoTest do
  @moduledoc """
  The Audit and the steps it names: a fix and its undo, which the step cards' line follows each
  way as the findings do, and a row's press, which opens the step where its settings are.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "one",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask once",
        "settings" => %{"prompt" => "Go?"}
      },
      %{
        "id" => "two",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask twice",
        "settings" => %{"prompt" => "Go?"}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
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

    %{workflow: workflow, admin: admin}
  end

  defp line(view, id),
    do: view |> element("#pb-graph-node-#{id} [data-testid=automation-step]") |> render()

  test "after undoing Make me the answerer, the cards say again that they are not set up",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    assert line(view, "one") =~ "not set up yet"

    render_hook(view, "audit_fix", %{
      "rule" => "answers",
      "fix" => "me",
      "targets" => "node:one,node:two",
      "id" => "one"
    })

    assert line(view, "one") =~ "approval"
    assert line(view, "two") =~ "approval"

    render_hook(view, "shortcut", %{"key" => "undo"})

    assert line(view, "one") =~ "not set up yet"
    assert line(view, "two") =~ "not set up yet"
  end

  test "an address that names a chip opens the step on it, once",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} =
      live(conn, Routes.builder_path(workflow.id, step: "one", chip: "guard"))

    assert has_element?(view, "#step-chip-guard[aria-selected=true]")

    view |> element("#step-chip-setup") |> render_click()
    assert has_element?(view, "#step-chip-setup[aria-selected=true]")

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "one", chip: "none"))
    assert has_element?(view, "#step-chip-setup[aria-selected=true]")
  end

  test "an Audit row's press on a step not set up opens its Setup, whatever chip was open",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "one"))

    view |> element("#step-chip-guard") |> render_click()
    assert has_element?(view, "#step-chip-guard[aria-selected=true]")

    render_hook(view, "set_rail_tab", %{"tab" => "audit"})
    audit_read(view)

    view
    |> element("[data-testid=audit-go][phx-value-id=two]")
    |> render_click()

    assert has_element?(view, "#step-chip-setup[aria-selected=true]")
    assert has_element?(view, "[data-testid=step-setup]")
  end

  # The Audit is a gervaz table: it keeps one newer read waiting behind the running one
  # (`MishkaGervaz.Messages.start_read/3`), so the second `render_async/1` waits on the read the
  # first one's answer started.
  defp audit_read(view) do
    render_async(view)
    render_async(view)
  end

  test "Ask before them makes an agent a webhook starts ask, and its undo takes it back",
       %{conn: conn, workflow: workflow, admin: admin, site: site} do
    draft = %{
      "triggers" => [%{"type" => "webhook"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "agent",
          "group" => "main",
          "type" => "ai.agent",
          "name" => "Tidy",
          "settings" => %{"goal" => "Tidy", "tools" => ["runtime:page:update"]}
        }
      ]
    }

    workflow
    |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, actor: admin, tenant: site.id)
    |> Ash.update!()

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    press = %{
      "rule" => "ai_outside_changes",
      "fix" => "ask_before",
      "targets" => "node:agent",
      "id" => "agent"
    }

    render_hook(view, "audit_fix", press)
    assert asks(workflow) == ["runtime:page:update"]

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert asks(workflow) in [nil, []]
  end

  defp asks(%{id: id}) do
    {:ok, session} =
      EditorSessionState.tokens()
      |> Enum.map(&DocumentSession.fetch/1)
      |> Enum.find(&match?({:ok, %{resource_id: ^id}}, &1))

    [%{"settings" => settings}] = Document.to_draft(session.document)["steps"]
    settings["ask_before"]
  end
end
