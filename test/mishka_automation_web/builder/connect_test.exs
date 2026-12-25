# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ConnectTest do
  @moduledoc """
  A line dragged on the workflow canvas from one group's port to another (the builder's
  `graph_connect`): forwards it is a plain pipe, back to a group the run has passed it opens the
  "Add a loop" form on those two groups, and to its own group it is refused in the rule's words.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "collect", "name" => "Collect", "x" => 40, "y" => 40},
      %{"key" => "decide", "name" => "Decide", "x" => 400, "y" => 40},
      %{"key" => "publish", "name" => "Publish", "x" => 760, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      },
      %{"id" => "wait", "group" => "decide", "type" => "delay", "name" => "Wait"}
    ],
    "pipes" => [%{"from" => "collect", "to" => "decide"}],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("connect@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Lines", project_id: project.id, draft: @draft},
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

  defp line(view, from, to) do
    view
    |> element("#pb-graph")
    |> render_hook("graph_connect", %{"from" => from, "to" => to})
  end

  test "the canvas offers a line every other group, back ones included", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view |> element("#pb-graph") |> render_hook("graph_connect_start", %{"from" => "decide"})

    assert_reply(view, %{targets: targets})
    assert Enum.sort(targets) == ["collect", "publish"]
  end

  test "a line forwards is a plain pipe, one undo step", %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    before = length(session(workflow).past)

    line(view, "decide", "publish")

    assert_reply(view, %{ok: true})

    assert [%{tone: :plain, max_visits: nil}] =
             Enum.filter(
               session(workflow).document.edges,
               &(&1.from == "decide" and &1.to == "publish")
             )

    assert length(session(workflow).past) == before + 1
  end

  defp shape(%{document: graph}),
    do: {Enum.sort(Enum.map(graph.containers, & &1.id)), graph.nodes, graph.edges}

  test "the last step of a group, deleted, takes the empty group and joins its pipes; one undo puts both back",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    line(view, "decide", "publish")

    [%{id: pipe}] =
      Enum.filter(session(workflow).document.edges, &(unmarked(&1.from) == "collect"))

    before = shape(session(workflow))
    past = length(session(workflow).past)

    view |> element("#pb-graph") |> render_hook("select", %{"type" => "node", "id" => "wait"})
    render_hook(view, "shortcut", %{"key" => "delete"})

    refute MishkaCmsBuilder.Graph.get(session(workflow).document, "decide")
    refute MishkaCmsBuilder.Graph.get(session(workflow).document, "wait")
    assert [%{id: ^pipe, from: "collect", to: "publish"}] = session(workflow).document.edges
    assert length(session(workflow).past) == past + 1

    assert unmarked(hd(session(workflow).past).label) ==
             "Removed the step and its empty group Decide"

    assert unmarked(view |> element("#flash-info") |> render()) =~
             "Removed the step and its empty group Decide."

    assert has_element?(view, "#flash-info-undo")
    refute unmarked(render(view)) =~ "Press ⌘Z"

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert shape(session(workflow)) == before
  end

  test "another step chosen takes the question before a removal back", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    choose =
      &(view |> element("#pb-graph") |> render_hook("select", %{"type" => "node", "id" => &1}))

    choose.("wait")
    view |> element("#step-remove") |> render_click()
    assert has_element?(view, "[data-testid=step-remove-ask]")

    choose.("fetch")
    assert has_element?(view, "#step-remove")
    refute has_element?(view, "[data-testid=step-remove-ask]")
  end

  test "the Inspector's Remove on a group's last step takes the group too, as one undo step",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    before = shape(session(workflow))

    view |> element("#pb-graph") |> render_hook("select", %{"type" => "node", "id" => "wait"})
    view |> element("#step-remove") |> render_click()
    view |> element("#step-remove-confirm") |> render_click()

    refute MishkaCmsBuilder.Graph.get(session(workflow).document, "decide")
    assert session(workflow).document.edges == []
    assert unmarked(render(view)) =~ "Removed the step and its empty group Decide"
    assert has_element?(view, "#flash-info-undo")

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert shape(session(workflow)) == before
  end

  test "a step beside the trigger of its start group leaves the group",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    render_hook(view, "ctx", %{"action" => "remove", "type" => "node", "id" => "fetch"})

    assert MishkaCmsBuilder.Graph.get(session(workflow).document, "collect")
    refute MishkaCmsBuilder.Graph.get(session(workflow).document, "fetch")
    assert unmarked(hd(session(workflow).past).label) == "Removed a step"
  end

  test "an empty group between two pipes, deleted, leaves the first pipe running on; undo puts it back",
       %{conn: conn, site: site, admin: admin, project: project} do
    draft =
      Map.merge(@draft, %{
        "steps" => Enum.take(@draft["steps"], 1),
        "pipes" => [
          %{"from" => "collect", "to" => "decide"},
          %{"from" => "decide", "to" => "publish"}
        ]
      })

    workflow =
      create_workflow!(%{name: "Gap", project_id: project.id, draft: draft},
        actor: admin,
        tenant: site.id
      )

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    [%{id: pipe}] = Enum.filter(session(workflow).document.edges, &(&1.from == "collect"))
    before = session(workflow).document.edges

    render_hook(view, "ctx", %{"action" => "remove", "type" => "container", "id" => "decide"})

    refute MishkaCmsBuilder.Graph.get(session(workflow).document, "decide")
    assert [%{id: ^pipe, from: "collect", to: "publish"}] = session(workflow).document.edges

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert session(workflow).document.edges == before
  end

  test "a line back to a group the run passed opens the loop form on the two groups", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    edges = session(workflow).document.edges

    line(view, "decide", "collect")

    assert has_element?(view, "[data-testid=builder-form-add_loop]")
    assert has_element?(view, "select[name='form[from]'] option[selected][value=decide]")
    assert has_element?(view, "select[name='form[to]'] option[selected][value=collect]")
    assert session(workflow).document.edges == edges
  end

  test "the loop form makes a Lua loop that goes round while its expression is true", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    line(view, "decide", "collect")

    assert has_element?(view, "select[name='form[while]']")
    assert has_element?(view, "select[name='form[value]']")
    refute has_element?(view, "textarea[name='form[script]']")

    loop = "[data-testid=builder-form-add_loop] form"
    view |> form(loop, %{"form" => %{"while" => "lua"}}) |> render_change()

    refute has_element?(view, "select[name='form[value]']")
    refute has_element?(view, "[name='form[compared_with]']")
    assert has_element?(view, "[data-language=lua] textarea[name='form[script]']")

    view
    |> form(loop, %{"form" => %{"while" => "lua", "script" => "round < 2", "rounds" => "3"}})
    |> render_submit()

    edge = Enum.find(session(workflow).document.edges, &(&1.from == "decide"))
    assert edge.to == "collect"
    assert edge.max_visits == 3
    assert edge.data["kind"] == "script_loop"
    assert edge.data["script"] == "round < 2"
    assert_push_event(view, "pb:graph-reveal", %{id: "decide"})
  end

  test "the loop form's Written in starts on Lua when a site may write more than one language",
       %{conn: conn, site: site, workflow: workflow} do
    MishkaCmsCore.Settings.put("automation.scripts.elixir.sites", [site.id])

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    line(view, "decide", "collect")

    loop = "[data-testid=builder-form-add_loop] form"
    view |> form(loop, %{"form" => %{"while" => "lua"}}) |> render_change()

    assert has_element?(view, "select[name='form[language]'] option[selected][value=lua]")
    assert has_element?(view, "[data-language=lua] textarea[name='form[script]']")
  end

  test "+ Condition offers the values its From group may read, and follows the From chosen", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    view |> element("#pb-kind-tool-add_pipe") |> render_click()

    form = "[data-testid=builder-form-add_pipe] form"
    value = "select[name='form[value]'] option"

    assert has_element?(view, "select[name='form[from]'] option[selected][value=collect]")
    assert has_element?(view, "#{value}[value='steps.fetch.output']")
    refute has_element?(view, "#{value}[value='steps.wait.output']")

    view |> form(form, %{"form" => %{"from" => "decide", "to" => "publish"}}) |> render_change()
    assert has_element?(view, "#{value}[value='steps.wait.output']")
    assert has_element?(view, "#{value}[value='steps.fetch.output']")

    view
    |> form(form, %{
      "form" => %{
        "from" => "decide",
        "to" => "publish",
        "value" => "steps.wait.output",
        "path" => "result.level",
        "is" => "eq",
        "compared_with" => "high"
      }
    })
    |> render_submit()

    edge =
      Enum.find(session(workflow).document.edges, &(&1.from == "decide" and &1.to == "publish"))

    assert edge.data["condition"]["value"] == "steps.wait.output.result.level"
  end

  test "a line to its own group is refused in the rule's words", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    edges = session(workflow).document.edges

    line(view, "decide", "decide")

    assert_reply(view, %{ok: false})
    assert render(view) =~ "For the same group, add a loop."
    assert session(workflow).document.edges == edges
  end

  describe "a pipe's end carried to another group" do
    defp edge_id(workflow, from, to),
      do: Enum.find(session(workflow).document.edges, &(&1.from == from and &1.to == to)).id

    defp reconnect(view, id, side, to) do
      view
      |> element("#pb-graph")
      |> render_hook("graph_reconnect", %{"id" => id, "end" => side, "to" => to})
    end

    test "forwards it moves the pipe", %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      line(view, "decide", "publish")

      reconnect(view, edge_id(workflow, "decide", "publish"), "from", "collect")

      assert Enum.any?(
               session(workflow).document.edges,
               &(&1.from == "collect" and &1.to == "publish")
             )
    end

    test "to its own group is refused in the rule's words", %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      edges = session(workflow).document.edges

      html = reconnect(view, edge_id(workflow, "collect", "decide"), "to", "collect")

      assert html =~ "For the same group, add a loop."
      assert session(workflow).document.edges == edges
    end

    test "onto two groups a pipe already joins is refused", %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      line(view, "collect", "publish")
      edges = session(workflow).document.edges

      html = reconnect(view, edge_id(workflow, "collect", "publish"), "to", "decide")

      assert html =~ "These groups already have a pipe."
      assert session(workflow).document.edges == edges
    end

    test "backwards with no cap is refused, since a pipe back is a loop", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      line(view, "decide", "publish")
      edges = session(workflow).document.edges

      html = reconnect(view, edge_id(workflow, "decide", "publish"), "to", "collect")

      assert html =~ "A pipe back is a loop"
      assert session(workflow).document.edges == edges
    end
  end

  describe "a step put on a pipe" do
    defp splice(workflow, entry_or_node, edge_id) do
      %{document: graph} = session(workflow)
      document = MishkaCmsBuilder.Graph.dump(graph)
      edge = Enum.find(document.edges, &(&1.id == edge_id))

      with {:ops, ops, label} <-
             Document.splice(entry_or_node, edge, document, %{id: nil, actor: nil}) do
        DocumentSession.apply_ops(session(workflow).token, ops, label, [])
      end
    end

    test "a library step becomes its own group between the two, the pipe keeping its id", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id))
      [%{id: pipe}] = session(workflow).document.edges
      before = length(session(workflow).past)

      assert {:ok, _session} = splice(workflow, %{type: "delay", label: "Wait"}, pipe)

      graph = session(workflow).document
      assert %{from: "collect", to: middle} = Enum.find(graph.edges, &(&1.id == pipe))
      assert middle not in ["collect", "decide"]
      assert [%{type: "delay"}] = MishkaCmsBuilder.Graph.nodes_of(graph, middle)

      assert [%{tone: :plain}] =
               Enum.filter(graph.edges, &(&1.from == middle and &1.to == "decide"))

      assert length(session(workflow).past) == before + 1

      boxes = MishkaCmsBuilder.Graph.Layout.boxes(graph)
      new = boxes[middle]

      for %{id: id} <- MishkaCmsBuilder.Graph.top(graph), id != middle, box = boxes[id] do
        refute new.x < box.x + box.w and box.x < new.x + new.w and new.y < box.y + box.h and
                 box.y < new.y + new.h,
               "the new group covers #{id}"
      end
    end

    test "the node the builder already made from a library entry is put in the new group", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id))
      [%{id: pipe}] = session(workflow).document.edges
      plain = MishkaCmsBuilder.Graph.dump(session(workflow).document)
      {:ok, node} = Document.new_node(%{type: "delay", label: "Wait"}, plain, %{})

      assert {:ok, _session} = splice(workflow, node, pipe)

      %{to: middle} = Enum.find(session(workflow).document.edges, &(&1.id == pipe))

      assert [%{id: id, type: "delay"}] =
               MishkaCmsBuilder.Graph.nodes_of(session(workflow).document, middle)

      assert id == node["id"]
    end

    test "a step taken out of a group is moved into the new group", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id))
      [%{id: pipe}] = session(workflow).document.edges

      assert {:ok, _session} = splice(workflow, "wait", pipe)

      graph = session(workflow).document
      %{to: middle} = Enum.find(graph.edges, &(&1.id == pipe))
      assert [%{id: "wait"}] = MishkaCmsBuilder.Graph.nodes_of(graph, middle)
    end

    test "a loop's pipe and the trigger are refused in a sentence" do
      document = %{containers: [], nodes: [], edges: []}
      loop = %{id: "back", from: "b", to: "a", max_visits: 2, tone: :loop}
      plain = %{id: "p1", from: "a", to: "b", tone: :plain}

      assert {:error, "Put the step in a group of the loop instead."} =
               Document.splice(%{type: "delay"}, loop, document, %{})

      assert {:error, _sentence} = Document.splice(%{trigger: "schedule"}, plain, document, %{})
    end
  end
end
