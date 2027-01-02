# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.OtherwisePipe do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PipeKindsTest.Otherwise]}}
end

defmodule MishkaAutomation.Test.Hooks.SitePipe do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PipeKindsTest.SiteProbe]}}
end

defmodule MishkaAutomation.Test.Hooks.OwnWordsPipes do
  @moduledoc false
  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{
         data
         | modules:
             modules ++
               [MishkaAutomation.PipeKindsTest.OnTimeout, MishkaAutomation.PipeKindsTest.While]
       }}
end

defmodule MishkaAutomation.PipeKindsTest do
  @moduledoc """
  What each pipe kind writes on a pipe, the words on its badge, and that every kind's pipe is one
  the Definition accepts; the kinds the builder offers where a pipe stands and the one undo step
  that makes a pipe another kind; an extension's kind on `automation:pipe_kinds` in the switch,
  the menu and the draft.
  """
  # `register!/2` rebuilds a global event.
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Text

  import MishkaAutomation.Test.Case, only: [plug_in: 2]

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.Hooks.PipeMenu
  alias MishkaAutomation.{PipeKind, Plugins}
  alias MishkaAutomation.Test.Hooks.ColouredPipes
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Builder.{Audit, Document, PipeRail, WorkflowKind}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Op
  alias MishkaCmsBuilderWeb.Live.KindParts
  alias MishkaCmsCore.Builder.Kind.Info

  defmodule Otherwise do
    use MishkaAutomation.PipeKind,
      key: "test.otherwise",
      label: "Otherwise",
      summary: "Taken when no other pipe of its group is.",
      tone: "plain",
      icon: "route"

    @impl true
    def offered?(_pipe, ctx), do: ctx[:back?] != true
    @impl true
    def apply(_pipe, _params, _ctx), do: {:ok, %{}}
    @impl true
    def badge(_pipe, _ctx), do: "Otherwise"
  end

  defmodule SiteProbe do
    @moduledoc "A pipe kind that tells the test the site its ctx names."
    use MishkaAutomation.PipeKind,
      key: "test.site_probe",
      label: "Site probe",
      summary: "Says the site it is made in.",
      tone: "plain",
      icon: "route"

    @impl true
    def offered?(_pipe, ctx), do: ctx[:back?] != true

    @impl true
    def apply(_pipe, _params, ctx) do
      send(self(), {:site_probe, ctx[:site_id]})
      {:ok, %{}}
    end

    @impl true
    def badge(_pipe, _ctx), do: nil
  end

  defmodule OnTimeout do
    @moduledoc "An extension's kind with its own words and outcome select."
    use MishkaAutomation.PipeKind,
      key: "test.on_timeout",
      label: "On timeout",
      summary: "Taken when the step before it timed out.",
      tone: "no",
      icon: "clock",
      make_words: "Make it the timeout path",
      made_words: "Made it the timeout path"

    @impl true
    def offered?(_pipe, _ctx), do: true
    @impl true
    def apply(_pipe, %{"on" => on}, _ctx), do: {:ok, %{on: on}}
    def apply(_pipe, _params, _ctx), do: {:ok, %{on: "error"}}
    @impl true
    def badge(_pipe, _ctx), do: "If it times out"
    @impl true
    def outcomes(_ctx), do: ["error"]
  end

  defmodule While do
    @moduledoc "An extension's kind for a pipe that goes back."
    use MishkaAutomation.PipeKind,
      key: "test.while",
      label: "While",
      summary: "Goes back while a condition holds.",
      tone: "loop",
      icon: "loop",
      back?: true

    @impl true
    def offered?(_pipe, _ctx), do: true
    @impl true
    def apply(pipe, _params, _ctx), do: {:ok, %{max_visits: pipe["max_visits"] || 2}}
    @impl true
    def badge(_pipe, _ctx), do: "While"
  end

  # Ask (an approval) → Ship, Ask → Fix, and Fix → Ask back.
  @draft %{
    "meta" => %{"name" => "Kinds"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "ask", "name" => "Ask", "x" => 40, "y" => 40},
      %{"key" => "ship", "name" => "Ship", "x" => 420, "y" => 40},
      %{"key" => "fix", "name" => "Fix", "x" => 420, "y" => 300}
    ],
    "steps" => [
      %{
        "id" => "approve",
        "group" => "ask",
        "type" => "approval",
        "name" => "Approve",
        "settings" => %{"prompt" => "Ship it?", "answered_by" => ["role:owner"]}
      },
      %{
        "id" => "wait",
        "group" => "ship",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      },
      %{
        "id" => "pause",
        "group" => "fix",
        "type" => "delay",
        "name" => "Pause",
        "settings" => %{"seconds" => 1}
      }
    ],
    "pipes" => [
      %{"from" => "ask", "to" => "ship"},
      %{"from" => "ask", "to" => "fix", "on" => "rejected"},
      %{"from" => "fix", "to" => "ask", "max_visits" => 2}
    ],
    "metadata" => %{"placed" => true, "pipe_ids" => ["go", "redo", "back"]}
  }

  defp graph do
    {:ok, graph} = @draft |> Document.to_graph() |> Graph.builder()
    graph
  end

  defp applied(graph, {:ops, ops, _words}) do
    Enum.reduce(ops, graph, fn params, graph ->
      {:ok, op} = Op.build(params)
      {:ok, next} = Op.apply_to(op, graph)
      next
    end)
  end

  describe "each kind" do
    @approval %{
      outcomes: ["approved", "rejected", "changes", "error"],
      failures: ["error", "rejected"]
    }

    test "success follows the first good outcome, or the one chosen, and says it" do
      assert {:ok, %{on: "approved"}} = PipeKind.Success.apply(%{}, %{}, @approval)

      assert {:ok, %{on: "changes"}} =
               PipeKind.Success.apply(%{}, %{"on" => "changes"}, @approval)

      assert {:error, sentence} = PipeKind.Success.apply(%{}, %{"on" => "rejected"}, @approval)
      assert sentence =~ "approved"
      assert PipeKind.Success.badge(%{"on" => "approved"}, @approval) == "If approved"
      assert PipeKind.Success.badge(%{"on" => "ok"}, %{}) == "If it works"
    end

    test "failure follows every failure of a step type that has its own, else error" do
      assert {:ok, %{on: "any_failure"}} = PipeKind.Failure.apply(%{}, %{}, @approval)

      assert PipeKind.outcomes(PipeKind.Failure, @approval) == [
               "any_failure",
               "rejected",
               "error"
             ]

      assert PipeKind.Failure.badge(%{"on" => "any_failure"}, @approval) ==
               "If it does not go well"

      assert {:ok, %{on: "rejected"}} =
               PipeKind.Failure.apply(%{"on" => "rejected"}, %{}, @approval)

      assert {:ok, %{on: "error"}} =
               PipeKind.Failure.apply(%{}, %{}, %{outcomes: ["ok", "error"], failures: ["error"]})

      assert PipeKind.Failure.badge(%{"on" => "rejected"}, @approval) == "If rejected"
      assert PipeKind.Failure.badge(%{"on" => "error"}, @approval) == "If it fails"
      assert PipeKind.failing(@approval) == ["rejected", "error"]
    end

    test "a condition is kept or taken, and its badge is its line cut to 28 letters" do
      condition = %{"value" => "steps.check.output.status", "is" => "eq", "compared_with" => "ok"}

      assert {:ok, %{condition: ^condition}} =
               PipeKind.Condition.apply(%{"condition" => condition}, %{}, %{})

      assert {:ok, %{condition: nil}} = PipeKind.Condition.apply(%{}, %{"condition" => nil}, %{})
      badge = PipeKind.Condition.badge(%{"condition" => condition}, %{})
      assert String.length(badge) == 28 and String.ends_with?(badge, "…")

      short = %{"value" => "input.ok", "is" => "eq", "compared_with" => "1"}
      assert PipeKind.Condition.badge(%{"condition" => short}, %{}) == ~s(input.ok == "1")
    end

    test "a condition not written the way a condition is has the badge of none" do
      wrong = %{"field" => "steps.approve.output.decision", "op" => "eq"}

      assert PipeKind.Condition.badge(%{"condition" => wrong}, %{}) == "No condition yet"
      assert PipeKind.Condition.badge(%{"condition" => %{}}, %{}) == "No condition yet"
    end

    test "a loop keeps its cap within the ceiling and what it does when its rounds are used up" do
      assert {:ok, %{max_visits: 3, at_cap: "pipe"}} = PipeKind.Loop.apply(%{}, %{}, %{}),
             "a new loop runs its group loops.default + 1 times, the first run counted"

      assert {:error, _sentence} = PipeKind.Loop.apply(%{}, %{"max_visits" => "1"}, %{})

      assert {:ok, %{max_visits: 3, at_cap: "fail"}} =
               PipeKind.Loop.apply(%{}, %{"max_visits" => "3", "at_cap" => "fail"}, %{})

      assert {:error, _sentence} = PipeKind.Loop.apply(%{}, %{"max_visits" => "99"}, %{})
      assert {:error, _sentence} = PipeKind.Loop.apply(%{}, %{"max_visits" => "two"}, %{})
      assert unmarked(PipeKind.Loop.badge(%{"max_visits" => 2}, %{})) == "At most 2 runs"
    end

    test "a Lua loop is a loop that keeps its Lua expression, or starts with none" do
      assert {:ok, %{max_visits: 3, at_cap: "pipe", script: ""}} =
               PipeKind.ScriptLoop.apply(%{}, %{}, %{back?: true})

      assert {:ok, %{max_visits: 3, script: "round < 2"}} =
               PipeKind.ScriptLoop.apply(%{"script" => "round < 2"}, %{"max_visits" => "3"}, %{})

      assert {:ok, %{script: "round < 1"}} =
               PipeKind.ScriptLoop.apply(
                 %{"script" => "round < 2"},
                 %{"script" => "round < 1"},
                 %{}
               )

      assert {:error, _sentence} = PipeKind.ScriptLoop.apply(%{}, %{"max_visits" => "99"}, %{})
      assert unmarked(PipeKind.ScriptLoop.badge(%{"max_visits" => 2}, %{})) == "At most 2 runs"

      assert unmarked(PipeKind.read_kind(%{"script" => "true", "max_visits" => 2}, [])) ==
               "script_loop"
    end

    test "always writes nothing and has no badge" do
      assert {:ok, fields} = PipeKind.Always.apply(%{"on" => "x"}, %{}, %{})
      assert fields == %{}
      assert PipeKind.Always.badge(%{}, %{}) == nil
    end

    test "every kind's pipe inside one line is one the Definition accepts" do
      back = %{"from" => "fix", "to" => "ask"}
      ctx = %{outcomes: @approval.outcomes, failures: @approval.failures, back?: false}

      for kind <- Plugins.all(:pipe_kinds),
          not PipeKind.meets?(kind) and not PipeKind.splits?(kind) do
        {forward, ctx} =
          case PipeKind.back?(kind) do
            true -> {back, %{ctx | back?: true}}
            false -> {%{"from" => "ask", "to" => "ship"}, ctx}
          end

        params =
          if Plugins.key(kind) == "condition",
            do: %{
              "condition" => %{
                "value" => "steps.approve.output.answer",
                "is" => "eq",
                "compared_with" => "approved"
              }
            },
            else: %{}

        assert {:ok, fields} = kind.apply(forward, params, ctx)

        pipe =
          forward
          |> Map.merge(Map.new(fields, fn {key, value} -> {to_string(key), value} end))
          |> Map.merge(%{"kind" => Plugins.key(kind), "tone" => kind.info().tone})
          |> Map.reject(fn {_key, value} -> is_nil(value) end)

        loop = %{
          "from" => "fix",
          "to" => "ask",
          "max_visits" => 2,
          "kind" => "loop",
          "tone" => "loop"
        }

        pipes =
          if PipeKind.back?(kind),
            do: [
              %{"from" => "ask", "to" => "ship"},
              %{"from" => "ask", "to" => "fix", "on" => "rejected"},
              pipe
            ],
            else: [pipe, %{"from" => "ask", "to" => "fix", "on" => "changes"}, loop]

        assert {:ok, _definition} = Draft.definition(%{@draft | "pipes" => pipes}),
               "the #{Plugins.key(kind)} pipe did not compile"
      end
    end
  end

  describe "a pipe on the canvas" do
    test "an approval's paths read If approved and If rejected or expired; a question's If rejected" do
      ctx = Document.pipe_ctx(Graph.dump(graph()), "redo")

      assert {ctx.labels["approved"], ctx.labels["rejected"]} ==
               {"If approved", "If rejected or expired"}

      question = %{
        "id" => "approve",
        "group" => "ask",
        "type" => "question",
        "name" => "Ask",
        "settings" => %{"prompt" => "Why?", "answered_by" => ["role:owner"]}
      }

      steps = [question | tl(@draft["steps"])]
      {:ok, asked} = %{@draft | "steps" => steps} |> Document.to_graph() |> Graph.builder()
      ctx = Document.pipe_ctx(Graph.dump(asked), "redo")

      assert {ctx.labels["rejected"], ctx.labels["timed_out"]} ==
               {"If rejected", "If it times out"}
    end

    test "a stored pipe without a kind is read from what it holds, in its kind's tone" do
      [go, redo, back] = graph().edges

      assert {go.data["kind"], go.tone, go.label} == {"always", :plain, nil}

      assert {redo.data["kind"], redo.tone, redo.label} ==
               {"failure", :no, "If rejected or expired"}

      assert {back.data["kind"], back.tone, back.label} == {"loop", :loop, "At most 2 runs"}
    end

    test "draft to graph to draft keeps every pipe's kind and outcome, and a tone only when picked" do
      pipes = graph() |> Graph.dump() |> Document.to_draft() |> Map.fetch!("pipes")

      assert Enum.map(pipes, &Map.take(&1, ~w(kind on tone))) == [
               %{"kind" => "always"},
               %{"kind" => "failure", "on" => "rejected"},
               %{"kind" => "loop"}
             ]

      {:ok, again} =
        pipes |> then(&%{@draft | "pipes" => &1}) |> Document.to_graph() |> Graph.builder()

      assert Enum.map(again.edges, & &1.data["kind"]) == ~w(always failure loop)
    end

    test "a forward pipe is offered every kind but the loops; a pipe back only the loops" do
      offered = &Enum.map(Document.pipe_kinds(graph(), &1), fn kind -> Plugins.key(kind) end)

      assert offered.("go") == ~w(always condition success failure split)
      assert offered.("back") == ~w(loop script_loop)
    end

    test "making a pipe another kind is one change: its outcome, tone, badge and kind" do
      graph = graph()

      assert {:ops, ops, "Made it the failure path"} =
               Document.convert(graph, "go", "failure", %{})

      assert [%{"kind" => "set_edge"} | data] = ops
      assert Enum.all?(data, &(&1["kind"] == "set_data"))

      failed = applied(graph, {:ops, ops, nil})
      edge = Graph.get(failed, "go")

      assert {edge.on, edge.tone, edge.label, edge.data["kind"]} ==
               {"any_failure", :no, "If it does not go well", "failure"}

      edge = failed |> applied(Document.convert(failed, "go", "success", %{})) |> Graph.get("go")
      assert {edge.on, edge.tone, edge.label} == {"approved", :ok, "If approved"}

      edge = failed |> applied(Document.convert(failed, "go", "always", %{})) |> Graph.get("go")
      assert {edge.on, edge.tone, edge.label, edge.data["kind"]} == {nil, :plain, nil, "always"}
    end

    test "two lines out of a group, each made At the same time, are ways the draft accepts" do
      graph = graph()
      one = applied(graph, Document.convert(graph, "go", "split", %{}))

      assert {:error, [%{rule: "ways_alone", pipe: 1} | _more]} =
               one |> Graph.dump() |> Document.to_draft() |> Draft.builder()

      both =
        one
        |> applied(Document.convert(one, "redo", "split", %{}))
        |> Graph.dump()
        |> Document.to_draft()
        |> Map.update!("pipes", &Enum.take(&1, 2))

      assert [%{"kind" => "split"} = go, %{"kind" => "split"} = redo] = both["pipes"]
      refute is_map_key(go, "on") or is_map_key(redo, "on")
      assert {:ok, _definition} = Draft.definition(both)
    end

    test "a pipe back made a Lua loop keeps its expression in its data; made a loop again drops it" do
      graph = graph()

      lua =
        applied(
          graph,
          Document.convert(graph, "back", "script_loop", %{"script" => "round < 1"})
        )

      edge = Graph.get(lua, "back")

      assert {edge.data["kind"], edge.data["script"], edge.max_visits} ==
               {"script_loop", "round < 1", 2}

      assert [%{"kind" => "script_loop", "script" => "round < 1"}] =
               lua
               |> Graph.dump()
               |> Document.to_draft()
               |> Map.fetch!("pipes")
               |> Enum.filter(&(&1["from"] == "fix"))

      again = applied(lua, Document.convert(lua, "back", "loop", %{}))
      assert Graph.get(again, "back").data["script"] == nil
      assert {:error, _sentence} = Document.convert(graph, "go", "script_loop", %{})
    end

    test "a name replaces the badge's words; a kind the pipe cannot be says why" do
      graph = graph()
      named = applied(graph, Document.convert(graph, "go", "success", %{"name" => "Ship it"}))
      assert Graph.get(named, "go").label == "Ship it"
      assert Graph.get(named, "go").data["name"] == "Ship it"

      assert {:error, sentence} = Document.convert(graph, "back", "always", %{})
      assert sentence =~ "stays a loop"
      assert {:error, _sentence} = Document.convert(graph, "go", "loop", %{})

      assert {:error, _sentence} =
               Document.convert(graph, "go", "success", %{"name" => String.duplicate("x", 29)})

      assert {:error, _sentence} = Document.convert(graph, "go", "nope", %{})
    end

    test "a kind change says so on telemetry once stored, from and to; a refused one does not" do
      ref =
        :telemetry_test.attach_event_handlers(self(), [
          [:mishka_cms, :automation_builder, :pipe_kind, :changed]
        ])

      assert {:ops, _ops, _words} =
               Document.convert(graph(), "go", "failure", %{}, %{workflow_id: "w1"})

      refute_received {[:mishka_cms, :automation_builder, :pipe_kind, :changed], ^ref, _, _}

      assert {:error, "No."} = Document.kind_changed({:error, "No."}, "always", "failure", %{})
      refute_received {[:mishka_cms, :automation_builder, :pipe_kind, :changed], ^ref, _, _}

      stored = {:ok, :session}
      assert ^stored = Document.kind_changed(stored, "always", "failure", %{workflow_id: "w1"})

      assert_received {[:mishka_cms, :automation_builder, :pipe_kind, :changed], ^ref,
                       %{count: 1}, %{from: "always", to: "failure", workflow_id: "w1"}}
    end
  end

  # A, B and C one after the other, with no steps.
  @row %{
    "meta" => %{"name" => "Row"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "a", "name" => "A", "x" => 40, "y" => 40},
      %{"key" => "b", "name" => "B", "x" => 420, "y" => 40},
      %{"key" => "c", "name" => "C", "x" => 800, "y" => 40}
    ],
    "steps" => [],
    "pipes" => [%{"from" => "a", "to" => "b"}, %{"from" => "b", "to" => "c"}],
    "metadata" => %{"placed" => true, "pipe_ids" => ["ab", "bc"]}
  }

  describe "the line's menu" do
    test "What is this path? first, then one item per kind under Pipe kind, each in its kind's tone" do
      {path, rest} = Enum.split_with(PipeMenu.entries(), &(&1.group == "What is this path?"))
      {entries, after_kinds} = Enum.split_with(rest, &Map.has_key?(&1.config, :pipe_kind))

      assert Enum.map(path, &{&1.key, &1.priority}) ==
               [{"pipe_name", 1}, {"pipe_colour", 2}, {"pipe_colour_custom", 3}]

      assert Enum.map(path, &(&1.config[:input] || &1.config[:choices_as])) == [
               :text,
               :dots,
               :colour
             ]

      assert Enum.map(entries, & &1.config.pipe_kind) ==
               ~w(always condition success failure split)

      assert Enum.map(after_kinds, & &1.key) ==
               ~w(pipe_loop pipe_loop_taken pipe_loop_refused pipe_paths_hint)

      assert Enum.all?(after_kinds, &(&1.group == "Pipe kind"))

      assert Enum.take(Enum.map(entries, & &1.label), 5) == [
               "Make it Otherwise",
               "Make it a condition",
               "Make it the success path",
               "Make it the failure path",
               "Make it run at the same time"
             ]

      assert Enum.map(entries, & &1.config.tone) == ~w(plain blue ok no teal)
      assert Enum.all?(entries, &(&1.group == "Pipe kind" and &1.priority < 10))

      assert Enum.all?(
               entries ++ path,
               &(&1.config.on == [:edge] and &1.editors == ["automation.workflow"])
             )
    end

    test "an item makes the pressed pipe its kind" do
      document = Graph.dump(graph())

      press = %{action: "pipe_kind:failure", document: document, ctx: %{}}

      assert {:ops, _ops, "Made it the failure path"} =
               PipeMenu.run(Map.put(press, :target, {:edge, "go"}))

      assert :none = PipeMenu.run(Map.put(press, :target, {:node, "wait"}))
      assert Enum.all?(PipeMenu.entries(), &(&1.run == {PipeMenu, :run}))
    end

    test "the item of the kind the pipe already is is checked and changes nothing" do
      document = Graph.dump(graph())
      payload = %{target: {:edge, "go"}, document: document, ctx: %{}}
      %{"kind" => kind} = Document.pipe_of(document, "go")

      assert :none = PipeMenu.run(Map.put(payload, :action, "pipe_kind:" <> kind))

      checked =
        for entry <- PipeMenu.entries(),
            KindParts.flag?(entry, :checked, %{type: :edge, id: "go", document: document}),
            do: entry.config.pipe_kind

      assert checked == [kind]
    end

    test "only the kinds the pipe may be where it stands show, and none on a pipe back" do
      document = Graph.dump(graph())

      assert shown(document, "go") == ~w(always condition success failure split)
      assert shown(document, "back") == []
    end

    test "Make it a loop adds a loop from the line's target back to its source, with the + Loop defaults" do
      graph = graph()
      press = %{action: "pipe_loop", target: {:edge, "go"}, document: Graph.dump(graph), ctx: %{}}

      assert {:ops, [op], "Made it a loop"} = PipeMenu.run(press)
      assert_received {:kind_flash, :info, said, :undo, {"Edit settings", open}}
      assert unmarked(said) =~ ~s(The loop "Redo" was added: at most 3 runs, no condition.)

      {:ok, built} = Op.build(op)
      {:ok, looped, _focus} = Op.apply_to(built, graph)
      loop = Enum.find(looped.edges, &(&1.from == "ship" and &1.to == "ask"))
      assert open == {:inspect, {:edge, loop.id}, PipeRule.field_id(loop.id)}

      assert {loop.max_visits, loop.tone, loop.data["kind"], loop.data["name"]} ==
               {3, :loop, "loop", "Redo"}

      assert loop.data["condition"] == nil

      assert {:ok, _definition} =
               looped |> Graph.dump() |> Document.to_draft() |> Draft.definition()
    end

    test "Make it a loop offers the line's source first, then every earlier group, and goes back to the one picked" do
      {:ok, graph} = @row |> Document.to_graph() |> Graph.builder()
      document = Graph.dump(graph)
      target = %{action: "pipe_loop", type: :edge, id: "bc", document: document, ctx: %{}}

      assert PipeMenu.loop_choices(target) == [{"b", "B"}, {"a", "A"}]

      press = %{action: "pipe_loop", target: {:edge, "bc"}, document: document, ctx: %{}}

      assert {:ops, [%{"item" => %{"from" => "c", "to" => "a"}}], _label} =
               PipeMenu.run(Map.put(press, :choice, "a"))

      assert {:ops, [%{"item" => %{"from" => "c", "to" => "b"}}], _label} = PipeMenu.run(press)
      assert {:error, _sentence} = PipeMenu.run(Map.put(press, :choice, "c"))
    end

    test "Make it a loop is off where the rules take no loop, checked on a loop, and says why" do
      document = Graph.dump(graph())
      at = fn id -> %{type: :edge, id: id, document: document, ctx: %{}} end

      assert {PipeMenu.disabled?(at.("go")),
              PipeMenu.checked?(Map.put(at.("go"), :action, "pipe_loop"))} ==
               {false, false}

      assert PipeMenu.disabled?(at.("redo"))
      assert notes(document, "redo") == ["pipe_loop_taken"]
      assert PipeMenu.loop_choices(at.("redo")) == []

      press = %{action: "pipe_loop", target: {:edge, "redo"}, document: document, ctx: %{}}
      assert {:error, sentence} = PipeMenu.run(press)
      assert unmarked(sentence) =~ "take no loop"

      assert PipeMenu.checked?(Map.put(at.("back"), :action, "pipe_loop"))
      refute PipeMenu.disabled?(at.("back"))
      assert :none = PipeMenu.run(%{press | target: {:edge, "back"}})
      assert notes(document, "back") == []
    end

    test "a line out of a group with no step says why success and failure are missing" do
      {:ok, graph} = @row |> Document.to_graph() |> Graph.builder()
      document = Graph.dump(graph)

      assert notes(document, "ab") == ["pipe_paths_hint"]
      assert notes(Graph.dump(graph()), "go") == []
    end
  end

  defp shown(document, id) do
    for entry <- PipeMenu.entries(),
        Map.has_key?(entry.config, :pipe_kind),
        KindParts.shown_for?(entry, %{type: :edge, id: id, document: document, ctx: %{}}),
        do: entry.config.pipe_kind
  end

  # The muted rows that show on the line `id`.
  defp notes(document, id) do
    for entry <- PipeMenu.entries(),
        entry.config[:disabled] == true,
        KindParts.shown_for?(entry, %{type: :edge, id: id, document: document, ctx: %{}}),
        do: entry.key
  end

  test "a menu item makes an extension's kind in the workflow's own site, a master's too" do
    :ok = plug_in(:pipe_kinds, MishkaAutomation.Test.Hooks.SitePipe)
    graph = graph()

    {:ok, session} =
      MishkaCmsBuilder.DocumentSession.open(%{
        kind: MishkaAutomationWeb.Builder.WorkflowKind,
        document_module: MishkaCmsBuilder.Document.Graph,
        document: Graph.dump(graph),
        meta: %{site_id: "the-workflows-site"}
      })

    on_exit(fn -> MishkaCmsBuilder.DocumentSession.close(session.token) end)

    PipeMenu.run(%{
      action: "pipe_kind:test.site_probe",
      target: {:edge, "go"},
      document: Graph.dump(graph),
      ctx: %{site_id: nil, token: session.token}
    })

    assert_received {:site_probe, "the-workflows-site"}
  end

  test "an extension's kind says its own words, a kind for a pipe back is offered only there, " <>
         "and the outcome select follows a kind's outcomes" do
    :ok = plug_in(:pipe_kinds, MishkaAutomation.Test.Hooks.OwnWordsPipes)

    graph = graph()

    forward = Enum.map(Document.pipe_kinds(graph, "go"), &Plugins.key(&1))
    back = Enum.map(Document.pipe_kinds(graph, "back"), &Plugins.key(&1))
    assert "test.on_timeout" in forward
    refute "test.while" in forward
    assert "test.while" in back
    refute "test.on_timeout" in back

    assert {:error, _sentence} = Document.convert(graph, "go", "test.while", %{})
    assert {:ops, _ops, made} = Document.convert(graph, "back", "test.while", %{})
    assert unmarked(made) == "Made it: While"

    assert {:ops, _ops, "Made it the timeout path"} =
             Document.convert(graph, "go", "test.on_timeout", %{})

    labels = Map.new(PipeMenu.entries(), &{&1.key, &1.label})
    assert unmarked(labels["pipe_kind:test.on_timeout"]) == "Make it the timeout path"
    refute Map.has_key?(labels, "pipe_kind:test.while")
    refute Map.has_key?(labels, "pipe_kind:loop")

    assert MishkaAutomation.PipeKind.outcomes(OnTimeout, %{}) == ["error"]
    assert MishkaAutomation.PipeKind.outcomes(While, %{}) == []
  end

  test "an extension's kind is offered in the switch and the menu, draws its badge and compiles" do
    :ok = plug_in(:pipe_kinds, MishkaAutomation.Test.Hooks.OtherwisePipe)

    graph = graph()

    assert "test.otherwise" in Enum.map(Document.pipe_kinds(graph, "go"), &Plugins.key(&1))

    assert %{run: {PipeMenu, :run}} =
             Enum.find(PipeMenu.entries(), &(&1.key == "pipe_kind:test.otherwise"))

    answer =
      PipeMenu.run(%{
        action: "pipe_kind:test.otherwise",
        target: {:edge, "go"},
        document: Graph.dump(graph),
        ctx: %{}
      })

    edge = graph |> applied(answer) |> Graph.get("go")
    assert {edge.label, edge.data["kind"]} == {"Otherwise", "test.otherwise"}

    item = Enum.find(PipeMenu.entries(), &(&1.key == "pipe_kind:test.otherwise"))
    target = %{type: :edge, id: "go", ctx: %{}}

    assert KindParts.shown_for?(item, Map.put(target, :document, Graph.dump(graph)))
    refute KindParts.flag?(item, :checked, Map.put(target, :document, Graph.dump(graph)))

    assert KindParts.flag?(
             item,
             :checked,
             Map.put(target, :document, graph |> applied(answer) |> Graph.dump())
           )

    draft = graph |> applied(answer) |> Graph.dump() |> Document.to_draft()
    assert {:ok, _definition} = Draft.definition(draft)
  end

  describe "an extension's kind in a tone of its own" do
    setup do
      :ok = plug_in(:pipe_kinds, ColouredPipes)
    end

    test "the canvas draws its pipe in its own colours, beside the workflow's four, after a reload too" do
      tones = Info.edge_tones(WorkflowKind)

      assert tones["late"] == %{
               line: "#0e7490",
               fill: "#ecfeff",
               border: "#0e7490",
               ink: "#155e75"
             }

      assert tones["redo"] == %{
               line: "#7c3aed",
               fill: "#ffffff",
               border: "#7c3aed",
               ink: "#7c3aed"
             }

      assert Enum.all?([:plain, :ok, :no, :loop], &Map.has_key?(tones, &1))

      graph = graph()
      late = applied(graph, Document.convert(graph, "go", "test.late", %{"on" => "error"}))
      edge = Graph.get(late, "go")

      assert {edge.tone, edge.on, edge.label, edge.data["kind"]} ==
               {"late", "error", "If late", "test.late"}

      assert PipeRail.describe(late, edge).colours == tones["late"]

      draft = late |> Graph.dump() |> Document.to_draft()
      assert {:ok, _definition} = Draft.definition(draft)
      {:ok, again} = draft |> Document.to_graph() |> Graph.builder()

      assert Enum.find(again.edges, &(&1.data["kind"] == "test.late")).tone == "late"
    end

    test "its outcome choices are the kind's own, and an outcome outside them is refused" do
      graph = graph()
      ctx = Document.pipe_ctx(Graph.dump(graph), "go")

      assert PipeKind.outcomes(ColouredPipes.Late, ctx) == ["rejected", "error"]

      edge = graph |> applied(Document.convert(graph, "go", "test.late", %{})) |> Graph.get("go")
      assert edge.on == "rejected"
      assert {:error, said} = Document.convert(graph, "go", "test.late", %{"on" => "approved"})
      assert said =~ "rejected, error"
    end

    test "the right-press menu says its words and leaves its pipe back out" do
      labels = Map.new(PipeMenu.entries(), &{&1.key, &1.label})

      assert labels["pipe_kind:test.late"] == "Make it the late path"
      refute Map.has_key?(labels, "pipe_kind:test.redo")

      press = %{action: "pipe_kind:test.late", target: {:edge, "go"}, ctx: %{}}

      assert {:ops, _ops, "Made it the late path"} =
               PipeMenu.run(Map.put(press, :document, Graph.dump(graph())))

      assert Document.pipe_kinds(graph(), "back") |> Enum.map(&Plugins.key/1) ==
               ~w(loop script_loop test.redo)
    end

    test "the Audit caps its pipe back and keeps it its own kind, in its own tone" do
      pipes = [hd(@draft["pipes"]), Enum.at(@draft["pipes"], 1)]
      redo = %{"from" => "fix", "to" => "fix", "kind" => "test.redo"}

      {:ok, graph} =
        %{@draft | "pipes" => pipes ++ [redo]} |> Document.to_graph() |> Graph.builder()

      document = Graph.dump(graph)

      assert [%{edge: id, fixes: [%{fix: "cap"}]}] =
               document |> Audit.findings(%{}) |> Enum.filter(&(&1.rule == "loop_cap"))

      assert {:ops, ops, _label} = Audit.fix("loop_cap", "cap", [{:edge, id}], document, %{})
      edge = graph |> applied({:ops, ops, nil}) |> Graph.get(id)

      assert {edge.data["kind"], edge.tone, edge.max_visits} == {"test.redo", "redo", 3}
    end
  end
end
