# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.EditsTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Builder.{AddPipe, ConditionSetup, MoveStep, PipeRule, Rename}
  alias MishkaAutomation.StepType.Condition
  alias MishkaAutomationWeb.Builder.FormWindow
  alias MishkaCmsBuilder.Graph

  defp make(resource, action, params) do
    resource
    |> Ash.Changeset.for_create(action, params, authorize?: false)
    |> Ash.create(authorize?: false)
  end

  defp messages({:error, %{errors: errors}}),
    do: Enum.map(errors, &{&1.field, Exception.message(&1)})

  describe "the values a pipe's rule may read" do
    test "the trigger is offered as the run's input, which the draft compiles, never as a step" do
      graph = %Graph{
        containers: [%Graph.Container{id: "main", label: "Main"}],
        nodes: [
          %Graph.Node{id: "trigger", type: "trigger", label: "Webhook", container: "main"},
          %Graph.Node{id: "fetch", type: "http", label: "Fetch", container: "main"}
        ]
      }

      values = readable(:add_pipe, graph, "main")

      assert "input" in values
      assert "steps.fetch.output" in values
      refute "steps.trigger.output" in values
    end

    # collect -> each (for each) -> decide -> publish, and publish loops back to decide.
    # collect holds a together group inside it; decide holds an in-order group inside it.
    defp flow do
      group = fn id, parent, mode ->
        %Graph.Container{
          id: id,
          label: String.capitalize(id),
          parent: parent,
          data: %{"mode" => mode}
        }
      end

      step = fn id, container ->
        %Graph.Node{id: id, type: "delay", label: id, container: container}
      end

      %Graph{
        containers: [
          group.("collect", nil, "in_order"),
          group.("both", "collect", "together"),
          group.("each", nil, "for_each"),
          group.("decide", nil, "in_order"),
          group.("inner", "decide", "in_order"),
          group.("publish", nil, "in_order")
        ],
        nodes: [
          %Graph.Node{id: "trigger", type: "trigger", label: "Webhook", container: "collect"},
          step.("fetch", "collect"),
          step.("left", "both"),
          step.("item", "each"),
          step.("check", "decide"),
          step.("deep", "inner"),
          step.("post", "publish")
        ],
        edges: [
          %Graph.Edge{id: "p1", from: "collect", to: "each"},
          %Graph.Edge{id: "p2", from: "each", to: "decide"},
          %Graph.Edge{id: "p3", from: "decide", to: "publish"},
          %Graph.Edge{
            id: "p4",
            from: "publish",
            to: "decide",
            max_visits: 2,
            data: %{"kind" => "loop"}
          }
        ]
      }
    end

    defp readable(form, graph, from) do
      form
      |> FormWindow.defaults(graph, nil)
      |> Map.fetch!(:readable)
      |> Map.fetch!(from)
      |> Enum.map(&elem(&1, 1))
    end

    test "a pipe joins top-level groups only, starting on the group that holds the chosen part" do
      defaults = FormWindow.defaults(:add_pipe, flow(), "deep")

      assert Enum.map(defaults.groups, &elem(&1, 1)) == ~w(collect each decide publish)
      assert defaults.from == "decide"

      assert :move_step |> FormWindow.defaults(flow(), "deep") |> Map.fetch!(:groups) |> length() ==
               6
    end

    test "a rule reads steps of its group and the groups before it, never a later or for-each one" do
      at_decide = readable(:add_pipe, flow(), "decide")

      assert at_decide ==
               ~w(input steps.fetch.output steps.left.output steps.check.output steps.deep.output)

      refute "steps.item.output" in at_decide
      refute "steps.post.output" in at_decide

      assert readable(:add_loop, flow(), "collect") ==
               ~w(input steps.fetch.output steps.left.output)

      assert "steps.post.output" in readable(:add_loop, flow(), "publish")
      assert readable(:add_pipe, flow(), "each") == ~w(input steps.fetch.output steps.left.output)
    end

    test "the value offered follows the group chosen as From" do
      defaults = FormWindow.defaults(:add_pipe, flow(), nil)
      state = %{defaults: Map.put(defaults, :from, "collect")}

      assert Enum.map(AddPipe.values(state), &elem(&1, 1)) ==
               ~w(input steps.fetch.output steps.left.output)
    end
  end

  describe "Rename the step and the group" do
    test "a step's name is a rename op and #33's sentence" do
      assert {:ok, edit} = make(Rename, :rename, %{subject: "fetch", name: "Fetch the page"})
      assert edit.op == %{"kind" => "rename", "id" => "fetch", "label" => "Fetch the page"}
      assert unmarked(edit.said) =~ ~s(The step is called "Fetch the page" now.)
      assert edit.select == {:node, "fetch"}
    end

    test "a step takes 40 characters, a group 24" do
      long = String.duplicate("a", 30)
      assert {:ok, _} = make(Rename, :rename, %{subject: "s", name: long})

      refused = make(Rename, :rename, %{subject: "g", of: "group", name: long})

      assert Enum.any?(messages(refused), fn {_field, message} ->
               unmarked(message) =~ "At most 24 characters."
             end)

      assert {:ok, %{said: said, select: {:container, "g"}}} =
               make(Rename, :rename, %{subject: "g", of: "group", name: "Write"})

      assert unmarked(said) =~ ~s(The group is called "Write" now.)
    end
  end

  test "a step is not moved to the group it is in" do
    refused =
      make(MoveStep, :move, %{subject: "fetch", name: "Fetch", from: "collect", to: "collect"})

    assert Enum.any?(messages(refused), fn {_f, m} ->
             unmarked(m) =~ "It is already in this group."
           end)

    assert {:ok, %{op: %{"kind" => "move_node", "container" => "write"}, said: said}} =
             make(MoveStep, :move, %{
               subject: "fetch",
               name: "Fetch",
               from: "collect",
               to: "write"
             })

    assert unmarked(said) =~ ~s("Fetch" was moved.)
  end

  describe "Add a condition and a pipe, Add a loop" do
    @pipe %{
      from: "decide",
      to: "publish",
      value: "steps.approve.output",
      is: "eq",
      compared_with: "approved",
      name: "If approved"
    }

    test "a pipe is a green edge with its condition" do
      assert {:ok, edit} = make(AddPipe, :add, @pipe)
      %{"kind" => "add_edge", "item" => item} = edit.op

      assert %{"from" => "decide", "to" => "publish", "tone" => "blue", "label" => "If approved"} =
               item

      assert item["data"]["condition"] == %{
               "value" => "steps.approve.output",
               "is" => "eq",
               "compared_with" => "approved"
             }

      assert unmarked(edit.said) =~ ~s(The pipe "If approved" was added to the draft.)
    end

    test "a path in the value reads a key inside it, and a path that is not one is refused" do
      assert {:ok, edit} = make(AddPipe, :add, Map.put(@pipe, :path, "result.level"))

      assert edit.op["item"]["data"]["condition"]["value"] ==
               "steps.approve.output.result.level"

      bad = make(AddPipe, :add, Map.put(@pipe, :path, "result level"))
      assert Enum.any?(messages(bad), fn {field, _m} -> field == :path end)
    end

    test "#33's errors: the same group, a name too long, nothing to compare with" do
      same = make(AddPipe, :add, %{@pipe | to: "decide"})
      assert Enum.any?(messages(same), fn {_f, m} -> m =~ "For the same group, add a loop." end)

      long = make(AddPipe, :add, %{@pipe | name: String.duplicate("a", 29)})
      assert Enum.any?(messages(long), fn {_f, m} -> m =~ "At most 28 characters." end)

      bare = make(AddPipe, :add, %{@pipe | compared_with: nil})
      assert Enum.any?(messages(bare), fn {_f, m} -> m =~ "compared with" end)

      assert {:ok, _} = make(AddPipe, :add, %{@pipe | compared_with: nil, is: "empty"})
    end

    test "a pipe given no name reads its condition, whatever step it leaves" do
      unnamed = Map.delete(@pipe, :name) |> Map.merge(%{value: "steps.fetch.output.status"})
      assert {:ok, edit} = make(AddPipe, :add, %{unnamed | compared_with: "200"})
      item = edit.op["item"]

      assert item["label"] ==
               MishkaAutomation.PipeKind.fit(~s(steps.fetch.output.status == "200"))

      refute item["data"]["name"]
      refute edit.said =~ "If approved"
    end

    test "a loop may go to its own group, keeps its cap on the pipe and says it on the label" do
      loop = %{@pipe | to: "decide", name: "Redo"} |> Map.merge(%{rounds: 2})
      assert {:ok, edit} = make(AddPipe, :add, loop)
      item = edit.op["item"]
      assert %{"tone" => "loop", "max_visits" => 2, "label" => "Redo, at most 2 runs"} = item
      assert unmarked(item["data"]["at_cap"]) == "pipe"
      assert unmarked(edit.said) =~ ~s(The loop "Redo" was added to the draft.)

      for rounds <- [1, 6] do
        refused = make(AddPipe, :add, Map.put(loop, :rounds, rounds))

        assert [{:rounds, sentence}] = messages(refused)
        assert unmarked(sentence) =~ "A loop runs its group from 2 to 5 times"
      end
    end

    test "a loop that goes round while a Lua expression is true is a Lua loop with its script" do
      loop = %{from: "decide", to: "decide", name: "Redo", rounds: 3, while: "lua"}
      assert {:ok, edit} = make(AddPipe, :add, Map.put(loop, :script, "round < 2"))
      item = edit.op["item"]

      assert %{"tone" => "loop", "max_visits" => 3} = item
      assert unmarked(item["data"]["kind"]) == "script_loop"
      assert unmarked(item["data"]["script"]) == "round < 2"
      assert unmarked(item["data"]["at_cap"]) == "pipe"
      refute item["data"]["condition"]
      assert unmarked(edit.said) =~ ~s(The loop "Redo" was added to the draft.)

      empty = make(AddPipe, :add, Map.put(loop, :script, " "))
      assert Enum.any?(messages(empty), fn {field, _m} -> field == :script end)
    end

    test "a Lua loop asks for no value to compare, and a value loop still does" do
      lua = %{@pipe | to: "decide", compared_with: nil} |> Map.merge(%{rounds: 2, while: "lua"})
      assert {:ok, edit} = make(AddPipe, :add, Map.put(lua, :script, "true"))
      assert edit.op["item"]["data"]["kind"] == "script_loop"

      value = make(AddPipe, :add, %{lua | while: "value"})
      assert Enum.any?(messages(value), fn {_f, m} -> m =~ "compared with" end)

      odd = make(AddPipe, :add, %{lua | while: "python"})
      assert Enum.any?(messages(odd), fn {field, _m} -> field == :while end)
    end

    test "a pipe or a loop with no value chosen is refused, under When this value" do
      for params <- [
            %{@pipe | value: nil},
            %{@pipe | value: " ", to: "decide"} |> Map.merge(%{rounds: 2})
          ] do
        assert {:value, message} =
                 params |> then(&make(AddPipe, :add, &1)) |> messages() |> List.keyfind(:value, 0)

        assert unmarked(message) =~ "Choose the value the rule reads."
      end
    end

    test "When this value says to add a step first when the From group has nothing to read" do
      empty = %{defaults: %{readable: %{"start" => []}, from: "start"}}

      some = %{
        defaults: %{
          readable: %{"start" => [{"Fetch · result", "steps.fetch.output"}]},
          from: "start"
        }
      }

      assert AddPipe.no_values?(empty)
      refute AddPipe.no_values?(some)
      assert unmarked(AddPipe.value_words(empty)) =~ "Add a step before this pipe first"

      assert unmarked(AddPipe.value_words(some)) =~
               "A value that a step before this pipe handed on"
    end

    test "a Choose a path step with nothing before it says to add a step first" do
      assert unmarked(ConditionSetup.rules_words(%{defaults: %{readable?: false}})) =~
               "Add a step before this one first"

      refute ConditionSetup.rules_words(%{defaults: %{readable?: true}})
    end

    test "only a person with the script permission is offered the Lua expression" do
      loop = %{loop: true}

      assert AddPipe.offers_lua?(%{defaults: Map.put(loop, :script_writer?, true)})
      refute AddPipe.offers_lua?(%{defaults: Map.put(loop, :script_writer?, false)})
      refute AddPipe.offers_lua?(%{defaults: %{loop: false, script_writer?: true}})
    end
  end

  describe "what a pipe's rule may read and how it compares" do
    test "a pipe and a Choose a path rule share one list of operators, each read back from its line" do
      ops = Enum.map(Condition.operators(), &elem(&1, 1))
      assert Enum.sort(ops) == Enum.sort(~w(eq neq gt gte lt lte contains one_of empty not_empty))

      for {line, is} <- [
            {"steps.fetch.output.status >= 200", "gte"},
            {"steps.fetch.output.status <= 299", "lte"},
            {~s(steps.fetch.output.tag one of "a, b"), "one_of"},
            {"steps.fetch.output.body is not empty", "not_empty"},
            {"steps.fetch.output.body is empty", "empty"}
          ] do
        assert {:ok, %{"is" => ^is} = condition} = PipeRule.read(line, ["fetch"])
        assert PipeRule.text(condition) =~ "steps.fetch.output"
      end

      refute Condition.valued?("empty")
      refute Condition.valued?("not_empty")
      assert Condition.valued?("one_of")
    end
  end
end
