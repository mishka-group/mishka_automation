# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.MissingStepTypeTest do
  @moduledoc """
  A step whose type no installed extension runs (an extension taken away, a draft pasted from
  another site): the builder draws it as a "Missing step type" card and opens its Step tab, the
  Audit flags it, and a run refuses with a sentence naming the step and its type.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.{Document, Library}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "meta" => %{"name" => "Gone"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{"id" => "wait", "group" => "main", "type" => "delay", "name" => "Wait"},
      %{"id" => "gone", "group" => "main", "type" => "gone.step", "name" => "Old helper"}
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    opts = [actor: admin, tenant: site.id]
    workflow = create_workflow!(%{name: "Gone", project_id: project.id, draft: @draft}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin, opts: opts}
  end

  test "its card says the step type is missing, in a warning colour" do
    assert unmarked(Library.line(%{"type" => "gone.step"})) == "Missing step type: gone.step"
    refute Library.installed?("gone.step")
    assert Library.installed?("delay")
  end

  test "the builder draws it and opens its Step tab without a crash, and the Audit flags it",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "gone"))

    assert has_element?(
             view,
             "[data-testid=automation-step][data-step=gone][data-missing]",
             words("Missing step type: gone.step")
           )

    refute has_element?(view, "[data-testid=automation-step][data-step=wait][data-missing]")

    assert unmarked(view |> element("[data-testid=step-missing-type]") |> render()) =~
             "No installed extension runs the step type gone.step"

    graph = Document.to_graph(@draft) |> MishkaCmsBuilder.Graph.builder() |> elem(1)

    assert Enum.any?(
             Document.problems(MishkaCmsBuilder.Graph.dump(graph), %{}),
             &(unmarked(&1[:rule]) == "step_type" or unmarked(&1["rule"]) == "step_type")
           )
  end

  test "a run refuses with a sentence naming the step and its missing type", ctx do
    assert {:error, error} =
             MishkaAutomation.start_run(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)

    assert unmarked(Exception.message(error)) =~
             "Step Old helper uses the step type gone.step, which no installed extension runs."
  end
end
