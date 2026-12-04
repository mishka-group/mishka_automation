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

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "trigger" => %{"type" => "manual"},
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
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow}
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

  test "an Audit row's press on a step not set up opens its Setup, whatever chip was open",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "one"))

    view |> element("#step-chip-guard") |> render_click()
    assert has_element?(view, "#step-chip-guard[aria-selected=true]")

    render_hook(view, "set_rail_tab", %{"tab" => "audit"})

    view
    |> element("[data-testid=audit-go][phx-value-id=two]")
    |> render_click()

    assert has_element?(view, "#step-chip-setup[aria-selected=true]")
    assert has_element?(view, "[data-testid=step-setup]")
  end
end
