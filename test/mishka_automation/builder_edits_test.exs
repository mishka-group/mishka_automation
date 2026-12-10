# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.EditsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.{AddPipe, MoveStep, PipeRule, Rename}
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

      values =
        :add_pipe
        |> FormWindow.defaults(graph, nil)
        |> Map.fetch!(:steps)
        |> Enum.map(&elem(&1, 1))

      assert "input" in values
      assert "steps.fetch.output" in values
      refute "steps.trigger.output" in values
    end
  end

  describe "Rename the step and the group" do
    test "a step's name is a rename op and #33's sentence" do
      assert {:ok, edit} = make(Rename, :rename, %{subject: "fetch", name: "Fetch the page"})
      assert edit.op == %{"kind" => "rename", "id" => "fetch", "label" => "Fetch the page"}
      assert edit.said =~ ~s(The step is called "Fetch the page" now.)
      assert edit.select == {:node, "fetch"}
    end

    test "a step takes 40 characters, a group 24" do
      long = String.duplicate("a", 30)
      assert {:ok, _} = make(Rename, :rename, %{subject: "s", name: long})

      refused = make(Rename, :rename, %{subject: "g", of: "group", name: long})

      assert Enum.any?(messages(refused), fn {_field, message} ->
               message =~ "At most 24 characters."
             end)

      assert {:ok, %{said: said, select: {:container, "g"}}} =
               make(Rename, :rename, %{subject: "g", of: "group", name: "Write"})

      assert said =~ ~s(The group is called "Write" now.)
    end
  end

  test "a step is not moved to the group it is in" do
    refused =
      make(MoveStep, :move, %{subject: "fetch", name: "Fetch", from: "collect", to: "collect"})

    assert Enum.any?(messages(refused), fn {_f, m} -> m =~ "It is already in this group." end)

    assert {:ok, %{op: %{"kind" => "move_node", "container" => "write"}, said: said}} =
             make(MoveStep, :move, %{
               subject: "fetch",
               name: "Fetch",
               from: "collect",
               to: "write"
             })

    assert said =~ ~s("Fetch" was moved.)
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

      assert %{"from" => "decide", "to" => "publish", "tone" => "ok", "label" => "If approved"} =
               item

      assert item["data"]["condition"] == %{
               "value" => "steps.approve.output",
               "is" => "eq",
               "compared_with" => "approved"
             }

      assert edit.said =~ ~s(The pipe "If approved" was added to the draft.)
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
      assert %{"tone" => "loop", "max_visits" => 2, "label" => "Redo, max 2"} = item
      assert item["data"]["at_cap"] == "pipe"
      assert edit.said =~ ~s(The loop "Redo" was added to the draft.)

      too_many = make(AddPipe, :add, Map.put(loop, :rounds, 6))
      assert Enum.any?(messages(too_many), fn {_f, m} -> m =~ "At least 1, at most 5." end)
    end

    test "a loop that goes round while a Lua expression is true is a Lua loop with its script" do
      loop = %{from: "decide", to: "decide", name: "Redo", rounds: 3, while: "lua"}
      assert {:ok, edit} = make(AddPipe, :add, Map.put(loop, :script, "round < 2"))
      item = edit.op["item"]

      assert %{"tone" => "loop", "max_visits" => 3} = item
      assert item["data"]["kind"] == "script_loop"
      assert item["data"]["script"] == "round < 2"
      assert item["data"]["at_cap"] == "pipe"
      refute item["data"]["condition"]
      assert edit.said =~ ~s(The loop "Redo" was added to the draft.)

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
