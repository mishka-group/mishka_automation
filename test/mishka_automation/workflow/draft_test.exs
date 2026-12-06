# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DraftTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @url "https://example.com/hook"

  defp http(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "http",
      "name" => id,
      "settings" => %{"url" => @url}
    }

  defp ask(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "approval",
      "name" => id,
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

  defp group(key, mode \\ "in_order", rules \\ nil) do
    %{"key" => key, "name" => String.capitalize(key), "mode" => mode, "x" => 40, "y" => 80}
    |> then(&if(rules, do: Map.put(&1, "rules", rules), else: &1))
  end

  defp draft(groups, steps, pipes \\ []) do
    %{
      "meta" => %{"name" => "Publish a post"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }
  end

  defp compiled(draft) do
    {:ok, attrs} = Draft.compile(draft)
    attrs
  end

  defp two_starts(triggers, pipes \\ []) do
    groups = [group("orders"), group("pack"), group("refunds"), group("pay")]

    steps = [
      http("take", "orders"),
      http("box", "pack"),
      http("back", "refunds"),
      http("send", "pay")
    ]

    groups
    |> draft(
      steps,
      [%{"from" => "orders", "to" => "pack"}, %{"from" => "refunds", "to" => "pay"}] ++ pipes
    )
    |> Map.put("triggers", triggers)
  end

  defp paths(attrs), do: Enum.map(attrs["edges"], &{&1["from"], &1["to"], &1["on"]})

  describe "compile/1, each mode" do
    test "in order is a chain on each step's first outcome" do
      attrs =
        compiled(
          draft([group("write")], [
            http("fetch", "write"),
            ask("ok", "write"),
            http("send", "write")
          ])
        )

      assert Enum.map(attrs["steps"], & &1["id"]) == ["fetch", "ok", "send"]
      assert paths(attrs) == [{"fetch", "ok", "ok"}, {"ok", "send", "approved"}]
      assert Enum.all?(attrs["edges"], &(&1["group"] == "write"))
      assert {:ok, %Definition{}} = Definition.builder(attrs)
    end

    test "together is a fan-out to every step and a join after them" do
      attrs =
        compiled(
          draft([group("share", "together")], [http("blog", "share"), http("chat", "share")])
        )

      assert Enum.map(attrs["steps"], &{&1["id"], &1["type"]}) == [
               {"share__together", "fan_out"},
               {"blog", "http"},
               {"chat", "http"},
               {"share__join", "join"}
             ]

      assert paths(attrs) == [
               {"share__together", "blog", "ok"},
               {"blog", "share__join", "ok"},
               {"share__together", "chat", "ok"},
               {"chat", "share__join", "ok"}
             ]

      assert {:ok, %Definition{}} = Definition.builder(attrs)
    end

    test "for each is a map over the group's list, its steps in a chain, and a join" do
      rules = %{"items" => "input.urls"}

      attrs =
        compiled(
          draft([group("each", "for_each", rules)], [http("get", "each"), http("save", "each")])
        )

      assert [
               %{
                 "id" => "each__each",
                 "type" => "for_each",
                 "settings" => %{"items" => "input.urls"}
               }
               | _
             ] =
               attrs["steps"]

      assert paths(attrs) == [
               {"each__each", "get", "ok"},
               {"get", "save", "ok"},
               {"save", "each__join", "ok"}
             ]

      assert {:ok, %Definition{}} = Definition.builder(attrs)
    end

    test "a group that runs for each item must name its list" do
      assert {:error, [%{group: "each"}]} =
               Draft.compile(draft([group("each", "for_each")], [http("get", "each")]))
    end
  end

  describe "compile/1, pipes" do
    test "a plain pipe joins the last step of one group to the first of the next" do
      attrs =
        compiled(
          draft(
            [group("collect"), group("decide")],
            [http("fetch", "collect"), ask("approve", "decide")],
            [%{"from" => "collect", "to" => "decide"}]
          )
        )

      assert [%{"from" => "fetch", "to" => "approve", "on" => "ok", "pipe" => 1}] = attrs["edges"]
    end

    test "conditions are tried in order, a plain pipe is the fallback, and a loop keeps its cap" do
      groups = [group("write"), group("decide"), group("publish"), group("back")]

      pipes = [
        %{"from" => "write", "to" => "decide"},
        %{
          "from" => "decide",
          "to" => "publish",
          "on" => "approved",
          "label" => "If approved",
          "condition" => %{
            "value" => "steps.approve.output.answer",
            "is" => "eq",
            "compared_with" => "approved"
          }
        },
        %{
          "from" => "decide",
          "to" => "write",
          "on" => "approved",
          "tone" => "loop",
          "max_visits" => 2
        },
        %{"from" => "decide", "to" => "back", "on" => "rejected"}
      ]

      steps = [
        http("draft", "write"),
        ask("approve", "decide"),
        http("post", "publish"),
        http("tell", "back")
      ]

      attrs = compiled(draft(groups, steps, pipes))

      assert %{"id" => "pipe__2", "type" => "condition", "pipe" => 2, "name" => "If approved"} =
               Enum.find(attrs["steps"], &(&1["id"] == "pipe__2"))

      assert {"approve", "pipe__2", "approved"} in paths(attrs)
      assert {"pipe__2", "post", "true"} in paths(attrs)
      assert {"approve", "tell", "rejected"} in paths(attrs)

      assert %{"max_visits" => 2, "pipe" => 3} =
               Enum.find(attrs["edges"], &(&1["from"] == "pipe__2" and &1["on"] == "false"))

      assert {:ok, _definition} = Definition.builder(attrs)
    end

    test "a pipe to its own group needs a cap, and pipes join filled groups" do
      groups = [group("write"), group("empty")]
      steps = [http("draft", "write")]

      assert {:error, [%{pipe: 1, message: message}]} =
               Draft.compile(draft(groups, steps, [%{"from" => "write", "to" => "write"}]))

      assert message =~ "loop"

      assert {:ok, _} =
               Draft.compile(
                 draft(groups, steps, [%{"from" => "write", "to" => "write", "max_visits" => 2}])
               )

      assert {:error, [%{pipe: 1}]} =
               Draft.compile(draft(groups, steps, [%{"from" => "write", "to" => "empty"}]))

      assert {:error, [%{pipe: 1}]} =
               Draft.compile(draft(groups, steps, [%{"from" => "write", "to" => "ghost"}]))

      too_many = [%{"from" => "write", "to" => "write", "max_visits" => 6}]
      assert {:error, [%{pipe: 1} | _]} = Draft.compile(draft(groups, steps, too_many))
    end

    test "a step sits in a known group, and its id is not one compile/1 makes" do
      assert {:error, [%{step: "draft"}]} =
               Draft.compile(draft([group("write")], [http("draft", "ghost")]))

      assert {:error, [%{step: "a__b"}]} =
               Draft.compile(draft([group("write")], [http("a__b", "write")]))
    end
  end

  describe "every problem at once (E-06)" do
    test "two unset steps and a pipe into a group with no step are all named" do
      one = put_in(http("one", "write"), ["settings", "url"], "nope")
      two = put_in(http("two", "write"), ["settings", "url"], "nope")
      pipes = [%{"from" => "write", "to" => "later"}]

      assert {:error, errors} =
               Draft.definition(draft([group("write"), group("later")], [one, two], pipes))

      assert Enum.any?(errors, &(&1[:step] == "one"))
      assert Enum.any?(errors, &(&1[:step] == "two"))
      assert Enum.any?(errors, &(&1[:rule] == "empty_group" and &1[:group] == "later"))
    end

    test "the start group may hold no step: the run starts where its pipe leads" do
      groups = [group("start"), group("decide")]

      {:ok, plain} =
        Draft.definition(
          draft(groups, [ask("ok", "decide")], [%{"from" => "start", "to" => "decide"}])
        )

      assert %{id: "ok"} = Definition.start(plain)

      checked = [
        %{
          "from" => "start",
          "to" => "decide",
          "condition" => %{"value" => "input.go", "is" => "eq", "compared_with" => "yes"}
        }
      ]

      {:ok, gated} = Draft.definition(draft(groups, [ask("ok", "decide")], checked))
      assert %{type: "condition"} = Definition.start(gated)

      into = [%{"from" => "decide", "to" => "later"}]

      {:error, errors} =
        Draft.definition(draft([group("decide"), group("later")], [ask("ok", "decide")], into))

      assert Enum.any?(errors, &(&1[:rule] == "empty_group" and &1[:group] == "later"))
    end

    test "a bad item of each list is named, not only the first" do
      bad = %{"key" => "Bad Key", "name" => "x"}

      assert {:error, errors} =
               Draft.compile(draft([bad, group("write"), bad], [http("s", "write")]))

      assert [1, 3] == errors |> Enum.map(& &1[:group]) |> Enum.uniq()
    end

    test "an unknown pipe kind and a condition with nothing in When are its kind's findings" do
      pipes = [
        %{"from" => "write", "to" => "later", "kind" => "otherwise"},
        %{"from" => "write", "to" => "later", "kind" => "condition"}
      ]

      steps = [http("s", "write"), http("t", "later")]

      assert {:error, errors} =
               Draft.compile(draft([group("write"), group("later")], steps, pipes))

      assert [1, 2] == errors |> Enum.filter(&(&1[:rule] == "pipe_kind")) |> Enum.map(& &1.pipe)
    end
  end

  describe "definition/1 names the group, step or pipe of a Definition error" do
    test "a person's step keeps its id and gains its group" do
      bad = put_in(http("fetch", "write"), ["settings", "url"], "nope")

      assert {:error, [%{step: "fetch", group: "write"} | _]} =
               Draft.definition(draft([group("write")], [bad]))
    end

    test "a rule's bad path is said whether the other steps build or the draft compiles" do
      choose = %{
        "id" => "choose",
        "group" => "write",
        "type" => "condition",
        "name" => "Choose",
        "settings" => %{
          "rules" => [
            %{"path" => "input.title", "op" => "empty"},
            %{"path" => "trigger.x", "op" => "empty"}
          ]
        }
      }

      unset = put_in(ask("ok", "write"), ["settings", "prompt"], "")
      stray = %{choose | "group" => "nowhere"}

      for steps <- [[choose, unset], [stray]] do
        {:error, errors} = Draft.definition(draft([group("write")], steps))

        assert [%{step: "choose", rule_at: 2, message: message}] =
                 Enum.filter(errors, &(&1[:rule] == "rule_path"))

        assert message =~ "trigger.x"
      end
    end

    test "a pipe's condition that reads no step is shown on the pipe" do
      pipes = [
        %{
          "from" => "write",
          "to" => "send",
          "condition" => %{"value" => "steps.ghost.output", "is" => "empty"}
        }
      ]

      result =
        Draft.definition(
          draft([group("write"), group("send")], [http("a", "write"), http("b", "send")], pipes)
        )

      assert {:error, [%{pipe: 1} = error]} = result
      refute Map.has_key?(error, :step)
    end

    test "a pipe on an outcome the group's last step never has is shown on the pipe" do
      pipes = [%{"from" => "write", "to" => "send", "on" => "maybe"}]

      result =
        Draft.definition(
          draft([group("write"), group("send")], [http("a", "write"), http("b", "send")], pipes)
        )

      assert {:error, [%{pipe: 1} = error]} = result
      refute Map.has_key?(error, :edge)
      assert error.message =~ "its group's last step, a,"
      assert error.message =~ "one of: ok"
    end

    test "a success path with no outcome says where on comes from" do
      pipes = [%{"from" => "write", "to" => "send", "kind" => "success"}]
      steps = [http("a", "write"), http("b", "send")]

      assert {:error, errors} =
               Draft.compile(draft([group("write"), group("send")], steps, pipes))

      assert [error] = Enum.filter(errors, &(&1[:rule] == "pipe_kind"))
      assert error.message =~ "group's last step"
    end

    test "a group nothing leads to is shown on the group" do
      groups = [group("write"), group("share", "together")]
      result = Draft.definition(draft(groups, [http("a", "write"), http("b", "share")]))
      assert {:error, [%{group: "share"} = error]} = result
      refute Map.has_key?(error, :step)
    end

    test "the workflow's problems carry the same places" do
      pipes = [%{"from" => "write", "to" => "send", "on" => "maybe"}]

      assert [%{"pipe" => 1, "message" => _}] =
               Changes.Draft.problems(
                 draft(
                   [group("write"), group("send")],
                   [http("a", "write"), http("b", "send")],
                   pipes
                 )
               )
    end

    test "a pipe's condition with keys a condition does not have says to set When again" do
      pipes = [
        %{"from" => "write", "to" => "send", "condition" => %{"field" => "x", "op" => "eq"}}
      ]

      groups = [group("write"), group("send")]

      problems =
        Changes.Draft.problems(draft(groups, [http("a", "write"), http("b", "send")], pipes))

      assert [_ | _] = problems

      for problem <- problems do
        assert %{"pipe" => 1, "message" => message} = problem
        assert message =~ "set When again"
        refute message =~ ~s("op")
      end
    end
  end

  describe "starts and lines" do
    @second %{"type" => "webhook", "key" => "trigger_2", "group" => "refunds"}

    test "each trigger's entry is its start group's first step; the main one's is first" do
      {:ok, built} = Draft.definition(two_starts([%{"type" => "manual"}, @second]))

      assert [%{key: "trigger", entry: "take"}, %{key: "trigger_2", entry: "back"}] =
               built.triggers

      assert Definition.start(built).id == "take"
      assert Definition.start(built, "trigger_2").id == "back"
      assert Definition.line(built, "trigger_2") == MapSet.new(["back", "send"])

      moved = [%{"type" => "manual", "group" => "refunds"}, %{@second | "group" => "orders"}]
      {:ok, swapped} = Draft.definition(two_starts(moved))
      assert Definition.start(swapped).id == "back"
      assert Definition.start(swapped, "trigger_2").id == "take"

      refute Enum.any?(Draft.of(built)["triggers"], &Map.has_key?(&1, "entry"))
    end

    test "lines/1 is each start's groups" do
      lines = Draft.lines(two_starts([%{"type" => "manual"}, @second]))

      assert lines == %{
               "trigger" => MapSet.new(["orders", "pack"]),
               "trigger_2" => MapSet.new(["refunds", "pay"])
             }
    end

    test "a group two starts reach by pipes is refused" do
      {:error, errors} =
        Draft.definition(
          two_starts([%{"type" => "manual"}, @second], [%{"from" => "pay", "to" => "pack"}])
        )

      assert [%{group: "pack", message: message}] = Enum.filter(errors, &(&1[:group] == "pack"))
      assert message =~ "Orders" and message =~ "Refunds"

      {:error, into_start} =
        Draft.definition(
          two_starts([%{"type" => "manual"}, @second], [%{"from" => "pack", "to" => "refunds"}])
        )

      assert Enum.any?(into_start, &(&1[:group] == "refunds"))
    end

    test "every other trigger has its own key and its own top-level group" do
      for bad <- [Map.delete(@second, "key"), Map.delete(@second, "group")] do
        {:error, errors} = Draft.definition(two_starts([%{"type" => "manual"}, bad]))
        assert Enum.any?(errors, &(&1[:trigger] == 2))
      end

      {:error, errors} =
        Draft.definition(two_starts([%{"type" => "manual"}, %{@second | "key" => "trigger"}]))

      assert Enum.any?(errors, &(&1[:field] == :triggers))

      {:error, errors} =
        Draft.definition(two_starts([%{"type" => "manual"}, %{@second | "group" => "orders"}]))

      assert Enum.any?(errors, &(&1[:group] == "orders"))

      nested = two_starts([%{"type" => "manual"}, %{@second | "group" => "inner"}])

      nested =
        Map.update!(nested, "groups", &(&1 ++ [Map.put(group("inner"), "parent", "refunds")]))

      {:error, errors} = Draft.definition(nested)
      assert Enum.any?(errors, &(&1[:trigger] == 2))
    end
  end

  test "a draft survives a dump and builder round trip, and of/1 gives it back" do
    groups = [
      group("collect"),
      group("share", "together"),
      group("each", "for_each", %{"items" => "input.urls"})
    ]

    steps = [
      http("fetch", "collect"),
      http("blog", "share"),
      http("chat", "share"),
      http("get", "each")
    ]

    pipes = [
      %{"from" => "collect", "to" => "share", "label" => "Share", "tone" => "ok"},
      %{"from" => "share", "to" => "each"},
      %{"from" => "each", "to" => "collect", "tone" => "loop", "max_visits" => 2}
    ]

    {:ok, built} = Draft.definition(draft(groups, steps, pipes))
    stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()

    assert {:ok, ^built} = Definition.builder(stored)
    assert [%{key: "collect"}, %{key: "share", mode: "together"}, %{key: "each"}] = built.groups
    assert length(built.pipes) == 3

    again = Draft.of(stored)
    assert Enum.map(again["steps"], & &1["id"]) == ["fetch", "blog", "chat", "get"]
    assert {:ok, ^built} = Draft.definition(again)
  end
end
