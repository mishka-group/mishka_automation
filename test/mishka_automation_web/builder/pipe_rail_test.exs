# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PipeRailTest do
  @moduledoc """
  Choosing a pipe on the workflow canvas opens its own Pipe tab in the rail, the way a step opens
  the Step tab and a group the Group tab: where it goes, its condition, a loop's cap to change,
  and Remove; the address names it (`?pipe=<id>`), so a reload opens it again.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.{AddPipe, AgentOp, Edits, PipeRule, PipeSetup}
  alias MishkaAutomationWeb.Builder.{PipeRail, WorkflowKind}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Builder.Kind.Info

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "pause", "name" => "Pause", "x" => 40, "y" => 40},
      %{"key" => "call", "name" => "Call", "x" => 420, "y" => 40}
    ],
    "steps" => [
      %{"id" => "wait", "group" => "pause", "type" => "delay", "name" => "Wait"},
      %{
        "id" => "fetch",
        "group" => "call",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ],
    "pipes" => [
      %{"from" => "pause", "to" => "call"},
      %{"from" => "call", "to" => "pause", "label" => "Redo", "tone" => "loop", "max_visits" => 2}
    ],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("pipes@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Pipes", project_id: project.id, draft: @draft},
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

  defp edge(workflow, from, to),
    do: Enum.find(session(workflow).document.edges, &(&1.from == from and &1.to == to))

  defp choose(view, id) do
    view
    |> element("#pb-graph")
    |> render_hook("select", %{"type" => "edge", "id" => id})
  end

  test "choosing a pipe opens its Pipe tab, named in the address", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge(workflow, "pause", "call")

    choose(view, plain.id)

    assert has_element?(view, "[data-testid=pipe-rail]")
    assert has_element?(view, "[data-testid=pipe-rail-from]", "Pause")
    assert has_element?(view, "[data-testid=pipe-rail-to]", "Call")
    assert_patch(view) =~ "pipe=#{plain.id}"
  end

  test "an address that names a pipe opens its tab on a fresh load", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id) <> "?pipe=#{loop.id}")

    assert has_element?(view, "[data-testid=pipe-setup][data-kind=loop]")

    assert has_element?(
             view,
             "[data-testid=pipe-setup] input[name='form[max_visits]'][value='2']"
           )
  end

  defp setup_form(view), do: view |> element("[data-testid=pipe-setup] form") |> render()

  defp pick(view, values) do
    view
    |> form("[data-testid=pipe-setup] form", %{"form" => values})
    |> render_change()
  end

  test "a loop offers only the loop; its cap is changed and the pipe removed, each one undo step",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)
    before = length(session(workflow).past)

    refute unmarked(setup_form(view)) =~ "Failure path"
    pick(view, %{"kind" => "loop", "max_visits" => "3", "at_cap" => "pipe", "name" => "Redo"})

    assert edge(workflow, "call", "pause").max_visits == 3
    assert unmarked(edge(workflow, "call", "pause").label) == "Redo, at most 3 runs"

    view |> element("[data-testid=pipe-rail-remove]") |> render_click()

    refute edge(workflow, "call", "pause")
    assert length(session(workflow).past) == before + 2
  end

  test "a loop's Keep every round is kept on the pipe the draft stores, and a cap of 1 run is refused",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)

    assert has_element?(view, "[data-testid=pipe-setup] [name='form[keep_rounds]']")
    assert setup_form(view) =~ "Keep every round"

    pick(view, %{
      "kind" => "loop",
      "max_visits" => "2",
      "at_cap" => "pipe",
      "keep_rounds" => "true",
      "name" => "Redo"
    })

    stored =
      session(workflow).document
      |> MishkaAutomationWeb.Builder.Document.to_draft()
      |> Map.fetch!("pipes")
      |> Enum.find(&(&1["from"] == "call"))

    assert %{"kind" => "loop", "keep_rounds" => true, "max_visits" => 2} = stored

    pick(view, %{"kind" => "loop", "max_visits" => "1", "at_cap" => "pipe", "name" => "Redo"})
    assert setup_form(view) =~ "from 2 to"
    assert edge(workflow, "call", "pause").max_visits == 2
  end

  test "a value loop's compared value is edited in its Pipe tab and kept through a cap change",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)

    assert has_element?(view, "[data-testid=pipe-rule]")
    assert view |> element("[data-testid=pipe-rule]") |> render() =~ "always goes back"

    view
    |> form("#pipe-rule-#{loop.id}-form", %{
      "form" => %{"rule" => ~s(steps.fetch.output.status == "retry")}
    })
    |> render_change()

    loop_pipe = fn ->
      session(workflow).document
      |> MishkaAutomationWeb.Builder.Document.to_draft()
      |> Map.fetch!("pipes")
      |> Enum.find(&(&1["from"] == "call"))
    end

    assert %{
             "kind" => "loop",
             "max_visits" => 2,
             "condition" => %{
               "value" => "steps.fetch.output.status",
               "is" => "eq",
               "compared_with" => "retry"
             }
           } = loop_pipe.()

    pick(view, %{"kind" => "loop", "max_visits" => "3", "at_cap" => "pipe", "name" => "Redo"})
    assert %{"max_visits" => 3, "condition" => %{"compared_with" => "retry"}} = loop_pipe.()

    view
    |> form("#pipe-rule-#{loop.id}-form", %{"form" => %{"rule" => ""}})
    |> render_change()

    assert %{"kind" => "loop", "max_visits" => 3} = cleared = loop_pipe.()
    refute cleared["condition"]
  end

  test "a group's pipe list reads a Lua loop as its expression, not as no condition", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)
    pick(view, %{"kind" => "script_loop", "max_visits" => "2", "at_cap" => "pipe", "name" => ""})

    pick(view, %{
      "kind" => "script_loop",
      "max_visits" => "2",
      "at_cap" => "pipe",
      "script" => "round < 3 and steps.fetch.output.score < 8",
      "name" => ""
    })

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "call"))
    line = view |> element("#group-pipe-#{loop.id}") |> render()

    assert unmarked(line) =~ "while: round &lt; 3"
    refute unmarked(line) =~ "no condition"
  end

  test "a pipe is made the failure path, the success path and always, one undo step each", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge(workflow, "pause", "call")
    choose(view, plain.id)
    before = length(session(workflow).past)

    assert setup_form(view) =~ "Failure path"
    refute setup_form(view) =~ "value=\"loop\""

    ref =
      watch_telemetry([
        [:mishka_cms, :automation_builder, :pipe_kind, :changed]
      ])

    pick(view, %{"kind" => "failure", "name" => ""})

    assert_received {[:mishka_cms, :automation_builder, :pipe_kind, :changed], ^ref, _,
                     %{from: "always", to: "failure"}}

    failed = edge(workflow, "pause", "call")
    assert {failed.on, failed.tone, failed.label} == {"error", :no, "If it fails"}
    assert has_element?(view, "[data-testid=pipe-setup][data-kind=failure]")
    refute has_element?(view, "[data-testid=pipe-rule]")
    assert hd(session(workflow).past).label == "Made it the failure path"

    pick(view, %{"kind" => "success", "name" => ""})

    assert {edge(workflow, "pause", "call").tone, edge(workflow, "pause", "call").label} ==
             {:ok, "If it works"}

    pick(view, %{"kind" => "always", "name" => ""})

    assert {edge(workflow, "pause", "call").tone, edge(workflow, "pause", "call").label} ==
             {:plain, nil}

    assert length(session(workflow).past) == before + 3

    {:ok, _session} = DocumentSession.undo(session(workflow).token)
    assert edge(workflow, "pause", "call").tone == :ok
  end

  test "a pipe's name is sent when the box is left or Enter pressed, and one past 28 is refused, never cut",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge(workflow, "pause", "call")
    choose(view, plain.id)

    name = "[data-testid=pipe-setup] input[name='form[name]']"
    assert has_element?(view, name <> "[phx-debounce=blur][maxlength='28']")
    assert has_element?(view, "[data-saves=on-leave][phx-key=Enter][phx-keydown]")

    full = String.duplicate("a", 28)
    pick(view, %{"kind" => "always", "name" => full})
    assert edge(workflow, "pause", "call").data["name"] == full
    before = length(session(workflow).past)

    pick(view, %{"kind" => "always", "name" => full <> "b"})

    assert edge(workflow, "pause", "call").data["name"] == full
    assert length(session(workflow).past) == before
    assert unmarked(setup_form(view)) =~ "At most 28 characters."
  end

  test "a name typed on and on, and the rounds stepped on and on, are one History row each", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge(workflow, "pause", "call")
    choose(view, plain.id)
    before = length(session(workflow).past)

    for name <- ["Ret", "Retry"], do: pick(view, %{"kind" => "always", "name" => name})

    assert edge(workflow, "pause", "call").data["name"] == "Retry"
    assert length(session(workflow).past) == before + 1

    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)

    for rounds <- ["3", "4"],
        do:
          pick(view, %{
            "kind" => "loop",
            "max_visits" => rounds,
            "at_cap" => "pipe",
            "name" => "Redo"
          })

    assert edge(workflow, "call", "pause").max_visits == 4
    assert length(session(workflow).past) == before + 2
  end

  test "a loop made a Lua loop shows its expression in a Lua code box, typed on and on as one row",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)

    assert setup_form(view) =~ "value=\"script_loop\""

    pick(view, %{"kind" => "script_loop", "max_visits" => "2", "at_cap" => "pipe", "name" => ""})

    assert edge(workflow, "call", "pause").data["kind"] == "script_loop"
    assert has_element?(view, "[data-testid=pipe-setup][data-kind=script_loop]")

    assert has_element?(
             view,
             "[data-testid=pipe-setup] [data-language=lua] textarea[name='form[script]']"
           )

    [offered] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=pipe-setup] [phx-hook=PbCodeEditor][data-language=lua]")
      |> LazyHTML.attribute("data-completions")

    labels = offered |> Jason.decode!() |> Enum.map(& &1["label"])
    assert ~w(round input steps trigger run) -- labels == []
    assert "steps.fetch.output.status" in labels

    assert render(view) =~ "What the expression reads"
    before = length(session(workflow).past)

    for script <- ["round <", "round < 2"],
        do:
          pick(view, %{
            "kind" => "script_loop",
            "max_visits" => "2",
            "at_cap" => "pipe",
            "script" => script,
            "name" => ""
          })

    assert edge(workflow, "call", "pause").data["script"] == "round < 2"
    assert edge(workflow, "call", "pause").max_visits == 2
    assert length(session(workflow).past) == before + 1
  end

  test "a loop's code box edits in the language its Written in names, as it changes",
       %{conn: conn, site: site, workflow: workflow} do
    MishkaCmsCore.Settings.put("automation.scripts.elixir.sites", [site.id])

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)

    values = %{"kind" => "script_loop", "max_visits" => "2", "at_cap" => "pipe", "name" => ""}
    pick(view, values)

    box = "[data-testid=pipe-setup] [phx-hook=PbCodeEditor]"
    assert has_element?(view, "[data-testid=pipe-setup] select[name='form[language]']")
    assert has_element?(view, box <> "[data-language=lua]")

    pick(view, Map.merge(values, %{"language" => "elixir", "script" => "round < 2"}))
    assert has_element?(view, box <> "[data-language=elixir]")
    refute has_element?(view, box <> "[data-language=lua]")

    assert edge(workflow, "call", "pause").data["language"] == "elixir"

    pick(view, Map.merge(values, %{"language" => "lua", "script" => "round < 2"}))
    assert has_element?(view, box <> "[data-language=lua]")
  end

  test "Go back to here in History shows a Lua loop's expression as it stood then",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    loop = edge(workflow, "call", "pause")
    choose(view, loop.id)

    values = %{"kind" => "script_loop", "max_visits" => "2", "at_cap" => "pipe", "name" => ""}
    pick(view, values)
    made = length(session(workflow).past)

    typed_in = form_id(view)
    pick(view, Map.put(values, "script", "round < 3"))
    assert form_id(view) == typed_in

    choose(view, edge(workflow, "pause", "call").id)
    choose(view, loop.id)
    assert script_box(view) =~ "round &lt; 3"

    render_hook(view, "history_go", %{"index" => made})

    assert edge(workflow, "call", "pause").data["script"] in [nil, ""]
    refute script_box(view) =~ "round"
  end

  defp form_id(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=pipe-setup] form")
    |> LazyHTML.attribute("id")
  end

  defp script_box(view),
    do: view |> element("[data-testid=pipe-setup] textarea[name='form[script]']") |> render()

  test "a person without the script permission is not offered the Lua loop" do
    defaults = %{kind: "loop", kinds: [%{value: "loop"}, %{value: "script_loop"}]}

    assert PipeSetup.kinds(%{defaults: Map.put(defaults, :script_writer?, false)}) == [
             %{value: "loop"}
           ]

    assert length(PipeSetup.kinds(%{defaults: Map.put(defaults, :script_writer?, true)})) == 2

    assert length(
             PipeSetup.kinds(%{
               defaults: %{defaults | kind: "script_loop"} |> Map.put(:script_writer?, false)
             })
           ) == 2
  end

  test "\"Add a loop\", the loop's card and an agent take the rounds the app allows, as the Pipe tab" do
    loops = Application.fetch_env(:mishka_automation, :loops)

    on_exit(fn ->
      case loops do
        {:ok, kept} -> Application.put_env(:mishka_automation, :loops, kept)
        :error -> Application.delete_env(:mishka_automation, :loops)
      end
    end)

    add = fn rounds ->
      AddPipe
      |> Ash.Changeset.for_create(:add, %{
        from: "call",
        to: "pause",
        rounds: rounds,
        value: "input.ok",
        compared_with: "yes"
      })
      |> Ash.create(authorize?: false)
    end

    Application.put_env(:mishka_automation, :loops, default: 2, max: 8)
    assert {:ok, _edit} = add.(8)
    assert {:error, %{errors: [%{field: :rounds, message: sentence}]}} = add.(9)
    assert unmarked(sentence) =~ "from 2 to 8 times"
    assert inspect(AgentOp.ops()) =~ "2 to 8: a loop"

    Application.put_env(:mishka_automation, :loops, default: 2, max: 2)
    assert {:error, _over} = add.(3)
    assert {:ok, _edit} = add.(Edits.loop_defaults().rounds)
  end

  test "a loop's card says what the run does when its rounds are used up" do
    rule = fn at_cap ->
      draft = put_in(@draft, ["pipes", Access.at(1), "at_cap"], at_cap)
      {:ok, graph} = draft |> MishkaAutomationWeb.Builder.Document.to_graph() |> Graph.builder()
      loop = Enum.find(graph.edges, & &1.max_visits)
      PipeRail.describe(graph, loop).rule |> unmarked()
    end

    assert rule.("pipe") =~ "at most 2 times, the first run counted, then takes the other pipe"
    assert rule.("fail") =~ "at most 2 times, the first run counted, then fails the run"
    refute rule.("fail") =~ "other pipe"
  end

  test "a loop's rounds stepped by anything but one more or one fewer change nothing" do
    {:ok, graph} = @draft |> MishkaAutomationWeb.Builder.Document.to_graph() |> Graph.builder()
    loop = Enum.find(graph.edges, &(&1.max_visits == 2))
    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, session: %{document: graph}}}

    for by <- ["9", "x", "", "1.5"],
        do: assert(PipeRail.edit(socket, "cap", %{"id" => loop.id, "by" => by}) == socket)
  end

  test "the right-press menu on a line makes the pipe another kind", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge(workflow, "pause", "call")

    view
    |> element("#pb-graph")
    |> render_hook("graph_ctx_menu", %{"type" => "edge", "id" => plain.id})

    assert_reply(view, %{items: items})
    assert "Make it the failure path" in for(%{label: label} <- items, do: label)

    view
    |> element("#pb-graph")
    |> render_hook("ctx", %{"action" => "pipe_kind:failure", "type" => "edge", "id" => plain.id})

    assert edge(workflow, "pause", "call").tone == :no
  end

  test "an extension's kind in a tone of its own is offered, drawn in its colours and follows its own outcomes",
       %{conn: conn, workflow: workflow} do
    :ok = plug_in(:pipe_kinds, MishkaAutomation.Test.Hooks.ColouredPipes)
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    plain = edge(workflow, "pause", "call")
    choose(view, plain.id)

    assert setup_form(view) =~ "Late"

    pick(view, %{"kind" => "test.late", "name" => ""})

    late = edge(workflow, "pause", "call")
    assert {late.tone, late.on, late.label} == {"late", "error", "If late"}
    assert hd(session(workflow).past).label == "Made it the late path"
    assert has_element?(view, "#pb-graph-edge-#{late.id}[stroke='#0e7490']")
    assert has_element?(view, "#pb-graph-edge-label-#{late.id}[style*='#ecfeff']")

    assert has_element?(
             view,
             "[data-testid=pipe-setup] select[name='form[on]'] option[value=error]"
           )

    refute has_element?(view, "[data-testid=pipe-setup] select[name='form[on]'] option[value=ok]")

    view
    |> element("#pb-graph")
    |> render_hook("graph_ctx_menu", %{"type" => "edge", "id" => plain.id})

    assert_reply(view, %{items: items})
    labels = for %{label: label} <- items, do: label
    assert "Make it the late path" in labels
    refute "Make it: Redo" in labels
  end

  describe "a line's menu" do
    @lines %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "start", "name" => "Start", "x" => 40, "y" => 40},
        %{"key" => "work", "name" => "Work", "x" => 420, "y" => 40},
        %{"key" => "done", "name" => "Done", "x" => 800, "y" => 40}
      ],
      "steps" => [
        %{
          "id" => "fetch",
          "group" => "work",
          "type" => "http",
          "name" => "Fetch",
          "settings" => %{"url" => "https://example.com"}
        },
        %{"id" => "wait", "group" => "done", "type" => "delay", "name" => "Wait"}
      ],
      "pipes" => [%{"from" => "start", "to" => "work"}],
      "metadata" => %{"placed" => true}
    }

    setup %{site: site, workflow: workflow, admin: admin} do
      lines =
        create_workflow!(%{name: "Lines", project_id: workflow.project_id, draft: @lines},
          actor: admin,
          tenant: site.id
        )

      %{lines: lines}
    end

    defp menu(view, id) do
      view
      |> element("#pb-graph")
      |> render_hook("graph_ctx_menu", %{"type" => "edge", "id" => id})

      assert_reply(view, %{items: items})
      items
    end

    defp make(view, id, key) do
      view
      |> element("#pb-graph")
      |> render_hook("ctx", %{"action" => "pipe_kind:" <> key, "type" => "edge", "id" => id})
    end

    test "a line drawn between two groups opens its menu, where success and error are one press each",
         %{conn: conn, lines: lines} do
      {:ok, view, _html} = live(conn, Routes.builder_path(lines.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_connect", %{"from" => "work", "to" => "done"})

      assert_push_event(view, "pb:graph-line-menu", %{id: id})
      assert edge_by_id(lines, id).tone == :plain

      [%{kind: "title"}, path_heading | entries] = menu(view, id)
      assert path_heading == %{kind: "heading", label: "What is this path?"}

      assert [
               %{key: "pipe_name", as: "field"},
               %{key: "pipe_colour", as: "dots"},
               %{key: "pipe_colour_custom", as: "colour"}
             ] =
               Enum.take(entries, 3)

      items = Enum.drop_while(entries, &(&1 != %{kind: "heading", label: "Pipe kind"}))
      assert [%{kind: "heading", label: "Pipe kind"} | items] = items
      kinds = for %{kind: "item", key: "pipe_kind:" <> kind} = item <- items, do: {kind, item}
      assert Enum.map(kinds, &elem(&1, 0)) == ~w(always condition success failure split)

      tones = Info.edge_tones(WorkflowKind)
      by_kind = Map.new(kinds)
      assert by_kind["success"].colour == tones.ok.line
      assert by_kind["failure"].colour == tones.no.line
      assert {by_kind["always"].checked, by_kind["success"].checked} == {true, false}

      labels = for %{kind: "item", label: label} <- items, do: label

      assert Enum.slice(labels, -4, 4) == [
               "Make it a loop",
               "Add a step here",
               "Edit settings",
               "Remove"
             ]

      make(view, id, "success")
      assert edge_by_id(lines, id).tone == :ok
      assert has_element?(view, "#pb-graph-edge-label-#{id}", "If it works")

      make(view, id, "failure")
      assert {edge_by_id(lines, id).tone, edge_by_id(lines, id).on} == {:no, "error"}
      assert hd(session(lines).past).label == "Made it the failure path"

      render_hook(view, "shortcut", %{"key" => "undo"})
      assert edge_by_id(lines, id).tone == :ok
    end

    test "Make it a loop makes a loop over a line in one press, back to the group picked, as one undo step",
         %{conn: conn, lines: lines} do
      {:ok, view, _html} = live(conn, Routes.builder_path(lines.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_connect", %{"from" => "work", "to" => "done"})

      assert_push_event(view, "pb:graph-line-menu", %{id: id})

      loop = Enum.find(menu(view, id), &(&1[:key] == "pipe_loop"))
      assert {loop.label, loop.checked, loop.disabled} == {"Make it a loop", false, false}
      assert Enum.map(loop.choices, & &1.label) == ["Work", "Start"]
      assert loop.colour == Info.edge_tones(WorkflowKind).loop.line

      press = fn choice ->
        view
        |> element("#pb-graph")
        |> render_hook("ctx", %{
          "action" => "pipe_loop",
          "type" => "edge",
          "id" => id,
          "choice" => choice
        })
      end

      press.("start")
      back = Enum.find(session(lines).document.edges, &(&1.from == "done"))
      assert {back.to, back.max_visits, back.data["name"]} == {"start", 3, "Redo"}
      assert hd(session(lines).past).label == "Made it a loop"

      assert has_element?(view, "#flash-info-undo")
      view |> element("#flash-info-action", "Edit settings") |> render_click()
      assert has_element?(view, "#pb-root[data-selection='edge:#{back.id}']")
      assert has_element?(view, "[data-focus-to='#pipe-rule-#{back.id}-form_rule']")
      refute has_element?(view, "#flash-info-action")

      render_hook(view, "shortcut", %{"key" => "undo"})
      refute Enum.any?(session(lines).document.edges, &(&1.from == "done"))

      press.("work")

      assert [%{to: "work", max_visits: 3}] =
               Enum.filter(session(lines).document.edges, &(&1.from == "done"))

      looped = Enum.find(session(lines).document.edges, &(&1.from == "done"))
      on_loop = Enum.find(menu(view, looped.id), &(&1[:key] == "pipe_loop"))
      assert {on_loop.checked, on_loop.disabled} == {true, false}

      before = length(session(lines).past)
      press.("work")
      assert length(session(lines).past) == before
      assert Enum.count(session(lines).document.edges, &(&1.from == "done")) == 1
    end

    test "a kind the line's block cannot give is not offered, and a press made up for it changes nothing",
         %{conn: conn, lines: lines} do
      {:ok, view, _html} = live(conn, Routes.builder_path(lines.id))
      start = Enum.find(session(lines).document.edges, &(&1.from == "start"))

      shown = for %{kind: "item", key: "pipe_kind:" <> kind} <- menu(view, start.id), do: kind
      assert shown == ~w(always condition split)

      before = length(session(lines).past)
      make(view, start.id, "success")

      assert edge_by_id(lines, start.id).tone == :plain
      assert length(session(lines).past) == before

      assert {:error, sentence} =
               MishkaAutomation.Hooks.PipeMenu.run(%{
                 action: "pipe_kind:success",
                 target: {:edge, start.id},
                 document: Graph.dump(session(lines).document),
                 ctx: %{}
               })

      assert unmarked(sentence) =~ "The step before this pipe has no outcome for"
    end

    defp press(view, params),
      do:
        view |> element("#pb-graph") |> render_hook("ctx", Map.merge(%{"type" => "edge"}, params))

    test "the owner's case: two lines out of Start, named Success and Reject from the fresh menu and coloured in one press each",
         %{conn: conn, lines: lines} do
      {:ok, view, _html} = live(conn, Routes.builder_path(lines.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_connect", %{"from" => "start", "to" => "done"})

      assert_push_event(view, "pb:graph-line-menu", %{id: id, fresh: true})

      assert %{tone: "blue", data: %{"kind" => "condition"}} = edge_by_id(lines, id)

      [%{kind: "title"}, %{kind: "heading", label: "What is this path?"}, name | _rest] =
        menu(view, id)

      assert name.key == "pipe_name"
      assert Enum.map(name.choices, & &1.label) == ["Success", "Reject", "Otherwise"]
      assert Enum.map(name.choices, & &1.colour) |> Enum.all?(&is_binary/1)

      press(view, %{"action" => "pipe_name", "id" => id, "name" => "Success"})
      assert {edge_by_id(lines, id).tone, edge_by_id(lines, id).data["name"]} == {:ok, "Success"}
      assert has_element?(view, "[data-focus-to='#pipe-rule-#{id}-form_rule']")

      [first] = Enum.filter(session(lines).document.edges, &(&1.from == "start" and &1.id != id))
      press(view, %{"action" => "pipe_name", "id" => first.id, "name" => "Reject"})

      assert {edge_by_id(lines, first.id).tone, edge_by_id(lines, first.id).data["kind"]} ==
               {:no, "always"}

      dots = Enum.find(menu(view, id), &(&1[:key] == "pipe_colour"))
      assert {dots.as, dots.picked} == {"dots", "ok"}
      assert "loop" not in Enum.map(dots.choices, & &1.id)

      press(view, %{"action" => "pipe_colour", "id" => id, "choice" => "teal"})
      assert edge_by_id(lines, id).tone == "teal"

      press(view, %{"action" => "pipe_colour_custom", "id" => id, "colour" => "#2F6FD0"})
      assert edge_by_id(lines, id).tone == "#2f6fd0"
      assert Enum.find(menu(view, id), &(&1[:key] == "pipe_colour_custom")).picked == "#2f6fd0"

      before = length(session(lines).past)
      press(view, %{"action" => "pipe_colour_custom", "id" => id, "colour" => "red"})
      assert length(session(lines).past) == before

      render_hook(view, "shortcut", %{"key" => "undo"})
      assert edge_by_id(lines, id).tone == "teal"
    end

    test "Condition on a line with nothing in When opens the Pipe tab with the focus there",
         %{conn: conn, lines: lines} do
      {:ok, view, _html} = live(conn, Routes.builder_path(lines.id))
      [line] = session(lines).document.edges

      make(view, line.id, "condition")
      assert edge_by_id(lines, line.id).data["kind"] == "condition"
      assert has_element?(view, "[data-focus-to='#pipe-rule-#{line.id}-form_rule']")
      assert has_element?(view, "[data-testid=pipe-rule] #pipe-rule-#{line.id}-form_rule")
    end

    test "the Pipe tab's Colour field saves the same change as the menu, and Move earlier changes the order",
         %{conn: conn, lines: lines} do
      {:ok, view, _html} = live(conn, Routes.builder_path(lines.id))
      [%{id: first}] = session(lines).document.edges
      make(view, first, "condition")

      view
      |> element("#pb-graph")
      |> render_hook("graph_connect", %{"from" => "start", "to" => "done"})

      assert_push_event(view, "pb:graph-line-menu", %{id: second})
      assert edge_by_id(lines, second).data["kind"] == "always"
      make(view, second, "condition")
      view |> element("#pb-graph") |> render_hook("select", %{"type" => "edge", "id" => second})

      view
      |> form("[data-testid=pipe-setup] form", %{"form" => %{"colour" => "pink"}})
      |> render_change()

      assert edge_by_id(lines, second).tone == "pink"
      assert hd(session(lines).past).label == "Changed the pipe's colour"

      assert has_element?(
               view,
               "[data-testid=pipe-rail-place]",
               words("Checked 2 of 2 out of Start")
             )

      assert has_element?(view, "[data-testid=pipe-rail-move-later][disabled]")
      view |> element("[data-testid=pipe-rail-move-earlier]") |> render_click()

      assert Enum.map(session(lines).document.edges, & &1.id) == [second, first]

      assert has_element?(
               view,
               "[data-testid=pipe-rail-place]",
               words("Checked 1 of 2 out of Start")
             )
    end
  end

  defp edge_by_id(workflow, id), do: Enum.find(session(workflow).document.edges, &(&1.id == id))

  describe "the pipe's rule as a line" do
    test "a line reads into the pipe's condition and back" do
      steps = ["fetch"]

      assert {:ok,
              %{"value" => "steps.fetch.output.status", "is" => "eq", "compared_with" => "200"} =
                rule} =
               PipeRule.read(~s(steps.fetch.output.status == "200"), steps)

      assert PipeRule.text(rule) == ~s(steps.fetch.output.status == "200")
      assert {:ok, %{"is" => "empty"} = empty} = PipeRule.read("input.title is empty", steps)
      assert PipeRule.text(empty) == "input.title is empty"
      assert {:ok, nil} = PipeRule.read("  ", steps)

      assert {:ok, %{"is" => "contains", "compared_with" => "ok"}} =
               PipeRule.read("input.body contains ok", steps)
    end

    test "a line that is not a rule, or reads what is not there, is a sentence" do
      assert {:error, gone} = PipeRule.read(~s(steps.gone.output == "1"), ["fetch"])
      assert unmarked(gone) == "There is no step \"gone\" in this workflow."

      assert {:error, sentence} = PipeRule.read("fetch is fine", ["fetch"])
      assert unmarked(sentence) =~ "Write it as"
      assert {:error, _} = PipeRule.read(~s(other.x == "1"), ["fetch"])
      assert {:error, trigger} = PipeRule.read(~s(trigger.title == "1"), ["fetch"])
      assert unmarked(trigger) =~ "input"
      assert {:ok, _} = PipeRule.read(~s(input.title == "1"), ["fetch"])
    end

    test "a condition typed on and on is one History row", %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      plain = edge(workflow, "pause", "call")
      choose(view, plain.id)
      before = length(session(workflow).past)

      assert unmarked(view |> element("[data-testid=pipe-rule]") |> render()) =~
               "trigger.start is the start a run began at: trigger for Pause."

      for line <- [~s(steps.wait.output.done == "y"), ~s(steps.wait.output.done == "yes")] do
        view
        |> form("#pipe-rule-#{plain.id}-form", %{"form" => %{"rule" => line}})
        |> render_change()
      end

      assert length(session(workflow).past) == before + 1

      assert %{"condition" => %{"compared_with" => "yes"}} =
               session(workflow).document
               |> MishkaAutomationWeb.Builder.Document.to_draft()
               |> Map.fetch!("pipes")
               |> Enum.find(&(unmarked(&1["from"]) == "pause"))
    end

    test "typed in the Pipe tab, a rule naming a missing step is refused and a valid one saved",
         %{
           conn: conn,
           workflow: workflow
         } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      plain = edge(workflow, "pause", "call")
      choose(view, plain.id)
      before = length(session(workflow).past)

      view
      |> form("#pipe-rule-#{plain.id}-form", %{
        "form" => %{"rule" => ~s(steps.gone.output == "1")}
      })
      |> render_change()

      assert unmarked(render(view)) =~ "There is no step &quot;gone&quot; in this workflow."
      assert edge(workflow, "pause", "call").data["condition"] == nil

      view
      |> form("#pipe-rule-#{plain.id}-form", %{
        "form" => %{"rule" => ~s(steps.wait.output.done == "yes")}
      })
      |> render_change()

      pipe =
        session(workflow).document
        |> MishkaAutomationWeb.Builder.Document.to_draft()
        |> Map.fetch!("pipes")
        |> Enum.find(&(unmarked(&1["from"]) == "pause"))

      assert %{"value" => "steps.wait.output.done", "is" => "eq", "compared_with" => "yes"} =
               pipe["condition"]

      assert length(session(workflow).past) == before + 1

      saved = edge(workflow, "pause", "call")
      assert {saved.tone, saved.data["kind"]} == {"blue", "condition"}
      assert unmarked(saved.label) =~ "steps.wait.output.done"

      view
      |> form("#pipe-rule-#{plain.id}-form", %{"form" => %{"rule" => ""}})
      |> render_change()

      assert {edge(workflow, "pause", "call").tone, edge(workflow, "pause", "call").data["kind"]} ==
               {:plain, "always"}
    end
  end
end
