# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AgentsTest do
  @moduledoc """
  A person and an agent in the workflow builder (#204): the agent's `workflows.apply` lands in the
  builder the person holds and in a second page that watches it, the History names the agent,
  Undo on the page takes the agent's step back, the person's change is in what the agent reads,
  and a whole draft saved around the builder shows the Reload line instead of being taken
  silently.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @agent %{shared: %{hub: %{client_name: "Claude Code"}}}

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

  setup %{conn: conn, site: site} do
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

    %{workflow: workflow, person: admin, conn: log_in(conn, admin)}
  end

  defp agent(action, args, actor, tenant) do
    Agent
    |> Ash.ActionInput.for_action(action, args, actor: actor, tenant: tenant, context: @agent)
    |> Ash.run_action()
  end

  defp stored(workflow, person) do
    {:ok, session} = DocumentSession.resume(WorkflowKind.key(), workflow.id, person.id)
    session
  end

  defp switch_on!(view) do
    render_click(view, "set_rail_tab", %{"tab" => "assistant"})
    view |> element("#pb-agents-switch") |> render_click()
    assert has_element?(view, ~s(#pb-agents-switch[aria-checked="true"]))
  end

  defp step_text(view, id) do
    view
    |> element("#pb-graph-node-#{id}")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  defp rename(workflow, name),
    do: %{
      id: workflow.id,
      label: "Rename the wait",
      ops: [%{"op" => "rename_step", "step" => "wait", "name" => name}]
    }

  test "the switch is off at first: the agent is refused and both pages keep the draft",
       %{conn: conn, site: site, workflow: workflow, person: person} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    assert {:error, %Ash.Error.Forbidden{} = refused} =
             agent(:apply, rename(workflow, "Wait it out"), person, site.id)

    assert Exception.message(refused) =~ "Agents are off for this document"
    refute step_text(view, "wait") =~ "Wait it out"
  end

  test "the agent's change shows on the holder's page and on a watching one; Undo takes it back",
       %{conn: conn, site: site, workflow: workflow, person: person} do
    {:ok, watcher, _html} = live(conn, Routes.builder_path(workflow.id))
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render(watcher)
    render(view)
    assert has_element?(watcher, "#pb-kind-watching")
    switch_on!(view)
    token = stored(workflow, person).token
    :ok = DocumentSession.subscribe(token)

    assert {:ok, %{change_id: change_id}} =
             agent(:apply, rename(workflow, "Wait it out"), person, site.id)

    assert_receive {:builder_session, ^token, {:op_applied, :run}}

    assert [%{id: ^change_id, agent: "Claude Code", label: "Rename the wait"} | _past] =
             stored(workflow, person).past

    assert step_text(view, "wait") =~ "Wait it out"
    assert step_text(watcher, "wait") =~ "Wait it out"

    render_click(view, "undo")
    assert_receive {:builder_session, ^token, {:history, :undo}}
    refute step_text(view, "wait") =~ "Wait it out"
    refute step_text(watcher, "wait") =~ "Wait it out"
  end

  test "a person's change is in what the agent reads next",
       %{conn: conn, site: site, workflow: workflow, person: person} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    switch_on!(view)

    render_hook(view, "tree_rename", %{"type" => "node", "id" => "wait", "value" => "Hold on"})

    assert {:ok, %{document: document}} =
             agent(:read_graph, %{id: workflow.id}, person, site.id)

    assert Enum.find_value(document.nodes, &(&1.id == "wait" && &1.label)) == "Hold on"
  end

  test "a whole draft the agent keeps lands in the builder; a stale one leaves its work",
       %{conn: conn, site: site, workflow: workflow, person: person} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    switch_on!(view)
    token = stored(workflow, person).token
    :ok = DocumentSession.subscribe(token)

    {:ok, %{stamp: stamp}} = agent(:read_graph, %{id: workflow.id}, person, site.id)
    named = put_in(@draft, ["steps", Access.at(0), "name"], "Pause")

    assert {:ok, %{saved: true}} =
             agent(:draft, %{id: workflow.id, draft: named, stamp: stamp}, person, site.id)

    assert_receive {:builder_session, ^token, {:op_applied, :run}}
    assert step_text(view, "wait") =~ "Pause"

    stale = put_in(@draft, ["steps", Access.at(0), "name"], "Gone")

    assert {:error, refused} =
             agent(:draft, %{id: workflow.id, draft: stale, stamp: stamp}, person, site.id)

    assert Exception.message(refused) =~ "is stale"
    assert step_text(view, "wait") =~ "Pause"
  end

  test "a draft saved around the builder shows the Reload line",
       %{conn: conn, site: site, workflow: workflow, person: person} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    refute has_element?(view, "[data-testid=builder-newer-draft]")

    # The page weighs the save in a task and hears back; the test waits on that message.
    :erlang.trace(view.pid, true, [:receive])
    named = put_in(@draft, ["steps", Access.at(0), "name"], "Elsewhere")
    saved = MishkaAutomation.save_draft!(workflow, named, actor: person, tenant: site.id)
    revision = saved.draft_revision
    assert_receive {:trace, _page, :receive, {:automation_newer_draft, ^revision}}

    assert has_element?(view, "[data-testid=builder-newer-draft-reload]")
  end
end
