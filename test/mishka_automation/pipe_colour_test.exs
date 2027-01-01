# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.BrandColour do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PipeColourTest.Brand]}}
end

defmodule MishkaAutomation.PipeColourTest do
  @moduledoc """
  A line's colour is the person's and its meaning its kind's: the palette on
  `automation:pipe_colours`, a colour of its own as `#rrggbb`, the draft keeping a colour only
  when it was picked, the paths out of one group (Otherwise, the order a run tries them in, the
  quick picks Success, Reject and Otherwise), and the draft's and the Audit's checks of them.
  """
  # `plug_in/2` rebuilds a global event.
  use ExUnit.Case, async: false

  import MishkaCmsCore.Test.Text
  import MishkaAutomation.Test.Case, only: [plug_in: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.{PipeColour, Plugins}
  alias MishkaAutomation.Test.PluginCase
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Builder.{Audit, Document, Nodes}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Op

  defmodule Brand do
    use MishkaAutomation.PipeColour,
      key: "test.brand",
      label: "Brand",
      summary: "The shop's own colour.",
      colours: %{line: "var(--pb-teal-solid)", fill: "var(--pb-teal-soft)"}
  end

  # Start, with no step, and two lines out of it: the owner's case.
  @two %{
    "meta" => %{"name" => "Two"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "start", "name" => "Start", "x" => 40, "y" => 40},
      %{"key" => "left", "name" => "Left", "x" => 420, "y" => 40},
      %{"key" => "right", "name" => "Right", "x" => 420, "y" => 300},
      %{"key" => "third", "name" => "Third", "x" => 420, "y" => 560}
    ],
    "steps" => [],
    "pipes" => [%{"from" => "start", "to" => "left"}],
    "metadata" => %{"placed" => true, "pipe_ids" => ["sl"]}
  }

  # Ask, with an approval, so its lines may be the success and the failure paths.
  @ask %{
    "meta" => %{"name" => "Ask"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "ask", "name" => "Ask", "x" => 40, "y" => 40},
      %{"key" => "ship", "name" => "Ship", "x" => 420, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "approve",
        "group" => "ask",
        "type" => "approval",
        "name" => "Approve",
        "settings" => %{"prompt" => "Ship it?", "answered_by" => ["role:owner"]}
      }
    ],
    "pipes" => [%{"from" => "ask", "to" => "ship"}],
    "metadata" => %{"placed" => true, "pipe_ids" => ["as"]}
  }

  # Sort, with a classify step of two labels, and one line out of it.
  @sort %{
    "meta" => %{"name" => "Sort"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "ask", "name" => "Sort", "x" => 40, "y" => 40},
      %{"key" => "mail", "name" => "Mail", "x" => 420, "y" => 40},
      %{"key" => "ship", "name" => "Ship", "x" => 420, "y" => 400}
    ],
    "steps" => [
      %{
        "id" => "sort",
        "group" => "ask",
        "type" => "ai.classify",
        "name" => "Sort",
        "settings" => %{
          "prompt" => "Sort it",
          "labels" => [
            %{"key" => "refund", "means" => "Money back"},
            %{"key" => "a_question", "means" => "Something else"}
          ]
        }
      }
    ],
    "pipes" => [%{"from" => "ask", "to" => "mail"}],
    "metadata" => %{"placed" => true, "pipe_ids" => ["am"]}
  }

  defp graph(draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    graph
  end

  defp applied(graph, {:ops, ops, _words}) do
    Enum.reduce(ops, graph, fn params, graph ->
      {:ok, op} = Op.build(params)

      case Op.apply_to(op, graph) do
        {:ok, next} -> next
        {:ok, next, _focus} -> next
      end
    end)
  end

  defp applied(graph, {:ops, ops, words, {:inspect, _part, _field}}),
    do: applied(graph, {:ops, ops, words})

  # The second line out of Start, drawn as the canvas draws it.
  defp drawn(graph, to) do
    {:ok, edge} = Document.new_edge("start", to, Graph.dump(graph), %{})
    {:ok, op} = Op.build(%{"kind" => "add_edge", "item" => Map.put(edge, "id", "s" <> to)})
    {:ok, next, _focus} = Op.apply_to(op, graph)
    next
  end

  # The draft's problems about a pipe's colour.
  defp coloured(draft) do
    case Draft.definition(draft) do
      {:ok, _definition} -> []
      {:error, errors} -> for %{message: m} <- errors, unmarked(m) =~ ~r/colour|Amber/, do: m
    end
  end

  defp edge(graph, id), do: Enum.find(graph.edges, &(&1.id == id))

  describe "the palette" do
    test "seven colours a person may pick, the loop's amber kept back, each named" do
      assert PipeColour.palette() == [
               {"plain", "Grey"},
               {"ok", "Green"},
               {"no", "Red"},
               {"blue", "Blue"},
               {"purple", "Purple"},
               {"teal", "Teal"},
               {"pink", "Pink"}
             ]

      refute PipeColour.pickable?("loop")
      assert PipeColour.name("loop") == "Amber"

      for colour <- Plugins.all(:pipe_colours), do: PluginCase.check!(:pipe_colours, colour)
    end

    test "any #rrggbb colour is one of its own; anything else is refused" do
      assert PipeColour.pickable?("#2f6fd0")
      refute PipeColour.pickable?("#2F6FD0x")
      refute PipeColour.pickable?("red; background: url(x)")
      refute PipeColour.pickable?(nil)
    end

    test "a colour close to the loop's amber is told apart, so the Audit can warn" do
      assert PipeColour.near_loop?("#e0a03a")
      refute PipeColour.near_loop?("#2f6fd0")
      refute PipeColour.near_loop?("amber")
    end

    test "the canvas is handed every colour that is not one of the workflow's four" do
      tones = Document.edge_colours() |> Enum.map(&elem(&1, 0))
      assert ~w(blue purple teal pink) -- tones == []
      refute "loop" in tones
    end

    test "an extension's colour on automation:pipe_colours is offered and drawn" do
      :ok = plug_in(:pipe_colours, MishkaAutomation.Test.Hooks.BrandColour)

      assert {"test_brand", "Brand"} in PipeColour.palette()

      assert {"test_brand", [line: "var(--pb-teal-solid)", fill: "var(--pb-teal-soft)"]} in Document.edge_colours()

      PluginCase.check!(:pipe_colours, Brand)
    end
  end

  describe "a picked colour on the pipe" do
    test "is one undo step, kept through the draft, and a colour equal to the kind's is not stored" do
      graph = graph(@two)
      document = Graph.dump(graph)

      assert {:ops, [op], said} = Document.recolour(document, "sl", "pink")
      assert said == "Changed the pipe's colour"
      pink = applied(graph, {:ops, [op], said})
      assert edge(pink, "sl").tone == "pink"

      [pipe] = pink |> Graph.dump() |> Document.to_draft() |> Map.fetch!("pipes")
      assert pipe["tone"] == "pink"
      assert edge(graph(%{@two | "pipes" => [pipe]}), "sl").tone == "pink"

      [plain] = graph |> Graph.dump() |> Document.to_draft() |> Map.fetch!("pipes")
      refute Map.has_key?(plain, "tone")

      own = applied(graph, Document.recolour(document, "sl", "#2F6FD0"))
      assert edge(own, "sl").tone == "#2f6fd0"
      assert own |> Graph.dump() |> Document.to_draft() |> coloured() == []

      assert Document.recolour(Graph.dump(pink), "sl", "pink") == :none
      assert {:error, refused} = Document.recolour(document, "sl", "loop")
      assert unmarked(refused) =~ "#rrggbb"
      assert {:error, _bad} = Document.recolour(document, "sl", "nope")
    end

    test "stays through a change of kind; an unpicked one follows the new kind" do
      graph = graph(@ask)
      pink = applied(graph, Document.recolour(Graph.dump(graph), "as", "pink"))

      failed = applied(pink, Document.convert(Graph.dump(pink), "as", "failure", %{}))
      assert edge(failed, "as").tone == "pink"

      plain_failed = applied(graph, Document.convert(Graph.dump(graph), "as", "failure", %{}))
      assert edge(plain_failed, "as").tone == :no
    end

    test "a loop keeps its amber" do
      graph =
        graph(%{@two | "pipes" => [%{"from" => "start", "to" => "start", "max_visits" => 3}]})

      assert {:error, refused} = Document.recolour(Graph.dump(graph), "sl", "pink")
      assert unmarked(refused) =~ "loop keeps its amber"
    end
  end

  describe "the paths out of one group" do
    test "a second line drawn out of a group is a condition line in a colour no line there has" do
      graph = graph(@two) |> drawn("right")

      assert %{tone: "blue", data: %{"kind" => "condition"}} = edge(graph, "sright")
      assert edge(drawn(graph, "third"), "sthird").tone == "purple"

      assert Document.paths(Graph.dump(graph), edge(graph, "sright")) == %{
               before: 0,
               after: 0,
               otherwise?: true
             }
    end

    test "the owner's case: Success names a green condition, Reject a red Otherwise, in two presses" do
      graph = graph(@two) |> drawn("right")

      success = Document.name_path(Graph.dump(graph), "sright", "Success")
      assert {:ops, _ops, "Named the path"} = success
      graph = applied(graph, success)
      assert {edge(graph, "sright").tone, edge(graph, "sright").data["name"]} == {:ok, "Success"}
      assert edge(graph, "sright").data["kind"] == "condition"

      graph = applied(graph, Document.name_path(Graph.dump(graph), "sl", "reject"))
      assert {edge(graph, "sl").tone, edge(graph, "sl").data["kind"]} == {:no, "always"}
      assert edge(graph, "sl").data["name"] == "reject"
    end

    test "Success and Reject are the success and failure paths where the step before has outcomes" do
      graph = graph(@ask)

      graph = applied(graph, Document.name_path(Graph.dump(graph), "as", "Reject"))
      assert {edge(graph, "as").data["kind"], edge(graph, "as").tone} == {"failure", :no}

      graph = applied(graph, Document.name_path(Graph.dump(graph), "as", "Success"))
      assert {edge(graph, "as").data["kind"], edge(graph, "as").tone} == {"success", :ok}
    end

    test "a line out of a classify step offers each label no other line follows, one press each" do
      graph = graph(@sort)

      chips = fn graph, id ->
        Enum.map(Document.quick_picks(Graph.dump(graph), id), &elem(&1, 1))
      end

      usual = Enum.map(Document.quick_picks(), &elem(&1, 1))

      assert chips.(graph, "am") == ["If refund", "If a question", "If unsure"] ++ usual

      graph = applied(graph, Document.name_path(Graph.dump(graph), "am", "If a question"))

      assert %{on: "a_question", tone: :ok, data: %{"kind" => "success"}} = edge(graph, "am")
      refute edge(graph, "am").data["name"]
      assert unmarked(edge(graph, "am").label) == "If a question"

      # A second line drawn out of it offers what is left, and takes a label's key too.
      {:ok, second} = Document.new_edge("ask", "ship", Graph.dump(graph), %{})
      {:ok, op} = Op.build(%{"kind" => "add_edge", "item" => Map.put(second, "id", "two")})
      {:ok, graph, _focus} = Op.apply_to(op, graph)
      assert chips.(graph, "two") == ["If refund", "If unsure"] ++ usual

      graph = applied(graph, Document.name_path(Graph.dump(graph), "two", "refund"))
      assert edge(graph, "two").on == "refund"
      assert edge(graph, "am").on == "a_question"

      # Beside the line of a label, the plain one says which it is with nothing chosen.
      graph = applied(graph, Document.name_path(Graph.dump(graph), "two", "Otherwise"))
      from = edge(graph, "two").from
      siblings = Enum.filter(graph.edges, &(&1.from == from))

      assert render_component(&Nodes.pipe_label/1, edge: edge(graph, "two"), siblings: siblings) =~
               "Otherwise"

      refute render_component(&Nodes.pipe_label/1,
               edge: edge(graph, "two"),
               siblings: [edge(graph, "two")]
             ) =~ "Otherwise"
    end

    test "a line out of a step whose outcomes are the same for every step offers the usual three" do
      assert Document.quick_picks(Graph.dump(graph(@ask)), "as") == Document.quick_picks()
      assert Document.quick_picks(Graph.dump(graph(@two)), "sl") == Document.quick_picks()
    end

    test "typed words name the line and keep its kind and colour; Otherwise is one per group" do
      graph = graph(@two) |> drawn("right")
      named = applied(graph, Document.name_path(Graph.dump(graph), "sright", "Needs changes"))

      assert %{tone: "blue", data: %{"kind" => "condition", "name" => "Needs changes"}} =
               edge(named, "sright")

      assert Document.name_path(Graph.dump(named), "sright", "Needs changes") == :none
      assert {:error, said} = Document.name_path(Graph.dump(named), "sright", "Otherwise")
      assert unmarked(said) == "Start already has an Otherwise line. Give this one a condition."

      assert {:error, _long} =
               Document.name_path(Graph.dump(named), "sright", String.duplicate("a", 29))
    end

    test "condition lines are numbered on their badges in run order; the plain one reads Otherwise" do
      graph = graph(@two) |> drawn("right") |> drawn("third")
      siblings = Enum.filter(graph.edges, &(&1.from == "start"))

      label = fn id ->
        render_component(&Nodes.pipe_label/1,
          edge: edge(graph, id),
          selected?: false,
          siblings: siblings
        )
      end

      assert label.("sl") =~ "Otherwise"
      assert label.("sright") =~ "1. No condition yet"
      assert label.("sthird") =~ "2. No condition yet"

      refute render_component(&Nodes.pipe_label/1, edge: edge(graph, "sl"), selected?: false) =~
               "Otherwise"
    end

    test "Move earlier and Move later change the order a run tries them in, one undo step each" do
      graph = graph(@two) |> drawn("right") |> drawn("third")

      assert Document.move_path(Graph.dump(graph), "sright", :earlier) == :none
      assert Document.move_path(Graph.dump(graph), "sthird", :later) == :none
      assert {:error, _not_a_condition} = Document.move_path(Graph.dump(graph), "sl", :later)

      moved = applied(graph, Document.move_path(Graph.dump(graph), "sthird", :earlier))
      assert Enum.map(moved.edges, & &1.id) == ~w(sl sthird sright)

      back = applied(moved, Document.move_path(Graph.dump(moved), "sthird", :later))
      assert Enum.map(back.edges, & &1.id) == ~w(sl sright sthird)
    end
  end

  describe "the draft's and the Audit's checks" do
    defp problems(draft) do
      case Draft.definition(draft) do
        {:ok, _definition} -> []
        {:error, errors} -> Enum.map(errors, &unmarked(&1.message))
      end
    end

    test "amber on a line forwards and an unknown colour are refused; a picked one is not" do
      pipes = fn tone ->
        %{@two | "pipes" => [%{"from" => "start", "to" => "left", "tone" => tone}]}
      end

      assert Enum.any?(problems(pipes.("loop")), &(&1 =~ "Amber is the loop's colour."))

      assert Enum.any?(problems(pipes.("nope")), &(&1 =~ ~s(colour "nope")))
      assert coloured(pipes.("#2f6fd0")) == []
      assert coloured(pipes.("teal")) == []
    end

    test "two Otherwise lines on one result say so; the number of condition lines has no limit unless set" do
      two = %{
        @two
        | "pipes" => [%{"from" => "start", "to" => "left"}, %{"from" => "start", "to" => "right"}]
      }

      assert Enum.any?(
               problems(two),
               &(&1 =~ "Start already has an Otherwise line. Give this one a condition.")
             )

      split = [%{"id" => "both", "group" => "start", "type" => "fan_out", "name" => "Both"}]

      assert Enum.any?(
               problems(%{two | "steps" => split}),
               &(&1 =~ "put them in one group and set it to Together.")
             )

      looped = %{
        @two
        | "pipes" => [
            %{"from" => "start", "to" => "start", "max_visits" => 3, "label" => "Again"},
            %{"from" => "start", "to" => "left"}
          ]
      }

      refute Enum.any?(problems(looped), &(&1 =~ "already has an Otherwise line"))

      unnamed = %{
        @two
        | "pipes" => [
            %{
              "from" => "start",
              "to" => "left",
              "condition" => %{"value" => "input.a", "is" => "eq", "compared_with" => "1"}
            },
            %{"from" => "start", "to" => "right"}
          ]
      }

      refute Enum.any?(problems(unnamed), &(&1 =~ "already has an Otherwise line"))

      many =
        for to <- ~w(left right third),
            do: %{
              "from" => "start",
              "to" => to,
              "kind" => "condition",
              "condition" => %{"value" => "input.a", "is" => "eq", "compared_with" => "1"}
            }

      draft = %{@two | "pipes" => many}

      assert problems(draft) == []

      groups = Application.get_env(:mishka_automation, :groups, [])
      Application.put_env(:mishka_automation, :groups, Keyword.put(groups, :max_paths, 2))
      on_exit(fn -> Application.put_env(:mishka_automation, :groups, groups) end)

      assert Enum.any?(
               problems(draft),
               &(&1 =~ "A group has at most 2 condition lines on one result.")
             )
    end

    test "the Audit warns of two lines with one name, condition lines with no Otherwise and an amber colour" do
      graph = graph(@two) |> drawn("right")
      graph = applied(graph, Document.name_path(Graph.dump(graph), "sright", "Done"))
      graph = applied(graph, Document.name_path(Graph.dump(graph), "sl", "Done"))
      graph = applied(graph, Document.recolour(Graph.dump(graph), "sl", "#e0a03a"))

      found = graph |> Graph.dump() |> Audit.findings(%{}) |> Enum.filter(&(&1.rule == "paths"))
      messages = Enum.map(found, &unmarked(&1.message))

      assert "Two lines out of Start are both named Done." in messages
      assert "This line's colour is close to the loop's amber" in messages
      assert Enum.all?(found, &(&1.level in [:warning, :note]))

      lone = graph(@two) |> drawn("right")
      lone = applied(lone, Document.convert(Graph.dump(lone), "sl", "condition", %{}))
      lone_found = lone |> Graph.dump() |> Audit.findings(%{}) |> Enum.map(&unmarked(&1.message))
      assert "When none of the conditions out of Start holds, the run ends there." in lone_found
    end
  end
end
