# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DraftTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Workflow.{Definition, Draft}

  doctest MishkaAutomation.Workflow.Draft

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

    test "a group's join is named after its join rule unless it waits for every branch" do
      join_name = fn attrs ->
        Enum.find(attrs["steps"], &(unmarked(&1["type"]) == "join"))["name"]
      end

      counted = %{"join" => "approvals", "count" => 2}

      approvals =
        compiled(
          draft([group("teams", "together", counted)], [ask("one", "teams"), ask("two", "teams")])
        )

      every = compiled(draft([group("share", "together")], [http("blog", "share")]))

      assert unmarked(join_name.(approvals)) == "Teams: Done when (Enough approvals)"
      assert unmarked(join_name.(every)) == "Share: all branches finished"
    end

    test "the steps a group or a loop makes say what they are in the builder's words" do
      names = fn attrs -> Map.new(attrs["steps"], &{&1["id"], &1["name"]}) end

      groups = [
        group("check", "together", %{
          "join" => "script",
          "join_options" => %{"expression" => "ok == total"}
        }),
        group("pages", "for_each", %{"items" => "input.urls"}),
        group("score")
      ]

      loop = %{
        "from" => "score",
        "to" => "check",
        "kind" => "loop",
        "label" => "Score again",
        "max_visits" => 2,
        "condition" => %{"value" => "input.again", "is" => "eq", "compared_with" => "yes"}
      }

      attrs =
        compiled(
          draft(
            groups,
            [
              http("one", "check"),
              http("two", "check"),
              http("get", "pages"),
              http("rate", "score")
            ],
            [%{"from" => "check", "to" => "pages"}, %{"from" => "pages", "to" => "score"}, loop]
          )
        )

      named = names.(attrs)
      assert unmarked(named["check__together"]) == "Check: start the branches at the same time"
      assert unmarked(named["check__join"]) == "Check: Done when (An expression)"
      assert unmarked(named["pages__each"]) == "Pages: one run for each item"
      assert unmarked(named["pages__join"]) == "Pages: all items finished"
      assert unmarked(named["pipe__3"]) == "Score again (loop back to Check)"

      unlabelled = put_in(loop, ["label"], nil)

      forwards =
        compiled(
          draft(
            [group("check"), group("score")],
            [http("one", "check"), http("rate", "score")],
            [Map.merge(unlabelled, %{"from" => "check", "to" => "score", "kind" => "condition"})]
          )
        )

      assert unmarked(names.(forwards)["pipe__1"]) == "Pipe 1 (the pipe to Score)"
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

      assert %{
               "id" => "pipe__2",
               "type" => "condition",
               "pipe" => 2,
               "name" => "If approved (the pipe to Publish)"
             } =
               Enum.find(attrs["steps"], &(&1["id"] == "pipe__2"))

      assert {"approve", "pipe__2", "approved"} in paths(attrs)
      assert {"pipe__2", "post", "true"} in paths(attrs)
      assert {"approve", "tell", "rejected"} in paths(attrs)

      assert %{"max_visits" => 1, "pipe" => 3} =
               Enum.find(
                 attrs["edges"],
                 &(unmarked(&1["from"]) == "pipe__2" and unmarked(&1["on"]) == "false")
               ),
             "a cap of 2 runs counts the first, so the edge goes back once"

      assert {:ok, _definition} = Definition.builder(attrs)
    end

    test "a pipe for every way it may not go well is an edge for each failure no other pipe follows" do
      any = %{"from" => "check", "to" => "fix", "on" => "any_failure"}
      groups = [group("check"), group("ship"), group("fix"), group("tell")]

      steps = [
        ask("ask", "check"),
        http("send", "ship"),
        http("mend", "fix"),
        http("say", "tell")
      ]

      on = %{"from" => "check", "to" => "ship"}

      attrs = groups |> draft(steps, [on, any]) |> compiled()

      assert Enum.sort(paths(attrs)) ==
               [
                 {"ask", "mend", "error"},
                 {"ask", "mend", "rejected"},
                 {"ask", "send", "approved"}
               ]

      assert Enum.map(attrs["pipes"], & &1["on"]) == [nil, "any_failure"]

      own = %{"from" => "check", "to" => "tell", "on" => "rejected"}
      attrs = groups |> draft(steps, [on, any, own]) |> compiled()

      assert {"ask", "say", "rejected"} in paths(attrs)
      assert {"ask", "mend", "error"} in paths(attrs)
      refute {"ask", "mend", "rejected"} in paths(attrs)
    end

    test "a together group fails as one: the pipe for every failure follows its error" do
      any = %{"from" => "both", "to" => "fix", "on" => "any_failure"}
      steps = [http("a", "both"), http("b", "both"), http("mend", "fix")]
      attrs = [group("both", "together"), group("fix")] |> draft(steps, [any]) |> compiled()

      assert [{_join, "mend", "error"}] = Enum.filter(paths(attrs), &(elem(&1, 1) == "mend"))
    end

    test "a group that tries again keeps its error: only its last fallback takes the pipe" do
      any = %{"from" => "check", "to" => "fix", "on" => "any_failure"}
      rules = %{"retry" => %{"times" => 1, "then" => "pipe"}}
      steps = [ask("ask", "check"), http("mend", "fix")]

      attrs =
        [group("check", "in_order", rules), group("fix")] |> draft(steps, [any]) |> compiled()

      edges = attrs["edges"]

      assert {"ask", "mend", "rejected"} in paths(attrs)

      assert [%{"to" => caught}] =
               Enum.filter(edges, &(&1["from"] == "ask" and &1["on"] == "error"))

      assert caught != "mend"
      assert Enum.any?(edges, &(&1["from"] == caught and &1["exhausted_to"] == "mend"))
    end

    test "a pipe keeps its own number after a group that catches its errors itself" do
      rules = %{"retry" => %{"times" => 1, "then" => "pipe"}}
      groups = [group("check", "in_order", rules), group("fix"), group("ship")]
      steps = [http("ask", "check"), http("mend", "fix"), http("send", "ship")]
      met = %{"value" => "steps.ask.output.nope", "is" => "eq", "compared_with" => "yes"}

      pipes = [
        %{"from" => "check", "to" => "fix", "on" => "error"},
        %{"from" => "check", "to" => "ship", "condition" => met},
        %{"from" => "check", "to" => "fix"}
      ]

      attrs = groups |> draft(steps, pipes) |> compiled()

      assert [%{"id" => "pipe__2", "pipe" => 2, "name" => name}] =
               Enum.filter(attrs["steps"], &(&1["type"] == "condition"))

      assert unmarked(name) =~ "Pipe 2 (the pipe to"

      assert Enum.sort(for %{"pipe" => n} = edge <- attrs["edges"], do: {n, edge["to"]}) ==
               [{2, "pipe__2"}, {2, "send"}, {3, "mend"}]

      wrong = put_in(pipes, [Access.at(1), "condition", "value"], "steps.gone.output.x")
      assert {:error, [%{pipe: 2}]} = groups |> draft(steps, wrong) |> Draft.definition()
    end

    test "a pipe for every failure carries no condition and no rounds" do
      steps = [ask("ask", "check"), http("mend", "fix")]

      for extra <- [
            %{"max_visits" => 2},
            %{
              "condition" => %{
                "value" => "steps.ask.output.answer",
                "is" => "eq",
                "compared_with" => "approved"
              }
            }
          ] do
        pipe = Map.merge(%{"from" => "check", "to" => "fix", "on" => "any_failure"}, extra)

        assert {:error, errors} =
                 Draft.compile(draft([group("check"), group("fix")], steps, [pipe]))

        assert Enum.any?(errors, &(unmarked(&1.message) =~ "Name one outcome instead"))
      end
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

      assert {:ok, _skipped} =
               Draft.compile(draft(groups, steps, [%{"from" => "write", "to" => "empty"}]))

      failing = %{"from" => "write", "to" => "empty", "kind" => "failure", "on" => "error"}
      assert {:error, [%{pipe: 1}]} = Draft.compile(draft(groups, steps, [failing]))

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

  describe "an empty group" do
    defp gap(pipes, groups \\ [group("later")], steps \\ [http("file", "later")]) do
      draft(
        [group("write"), group("gap")] ++ groups,
        [http("send", "write")] ++ steps,
        pipes
      )
    end

    defp other(pipes),
      do:
        gap(pipes, [group("later"), group("other")], [
          http("file", "later"),
          http("tell", "other")
        ])

    defp empty_error?(errors, key),
      do: Enum.any?(errors, &(&1[:rule] == "empty_group" and &1[:group] == key))

    test "with one pipe in and one out is skipped: the pipe in goes on to the group after" do
      pipes = [%{"from" => "write", "to" => "gap"}, %{"from" => "gap", "to" => "later"}]
      attrs = compiled(gap(pipes))

      refute Enum.any?(attrs["steps"], &(&1["group"] == "gap"))
      assert paths(attrs) == [{"send", "file", "ok"}]
      assert {:ok, %Definition{}} = Draft.definition(gap(pipes))
    end

    test "with one pipe in and none out is skipped: the run ends there" do
      ends = gap([%{"from" => "write", "to" => "gap"}], [], [])

      assert paths(compiled(ends)) == []
      assert {:ok, %Definition{}} = Draft.definition(ends)
    end

    test "a condition on the pipe out still decides, and two empty groups in a row pass through" do
      when_ = %{"value" => "input.go", "is" => "eq", "compared_with" => "yes"}

      checked = [
        %{"from" => "write", "to" => "gap"},
        %{"from" => "gap", "to" => "later", "condition" => when_}
      ]

      attrs = compiled(gap(checked))
      assert {"send", "pipe__2", "ok"} in paths(attrs)
      assert {"pipe__2", "file", "true"} in paths(attrs)
      assert {:ok, %Definition{}} = Draft.definition(gap(checked))

      chain = [
        %{"from" => "write", "to" => "gap"},
        %{"from" => "gap", "to" => "gap2"},
        %{"from" => "gap2", "to" => "later"}
      ]

      two = gap(chain, [group("gap2"), group("later")])
      assert paths(compiled(two)) == [{"send", "file", "ok"}]
      assert {:ok, %Definition{}} = Draft.definition(two)
    end

    test "a group holding only an inner group with a step is filled: the pipe enters that step" do
      groups = [group("write"), group("outer"), Map.put(group("inner"), "parent", "outer")]

      inner =
        draft(groups, [http("send", "write"), http("deep", "inner")], [
          %{"from" => "write", "to" => "outer"}
        ])

      assert MapSet.new(["write", "outer", "inner"]) == Draft.filled(groups, inner["steps"])
      assert {"send", "deep", "ok"} in paths(compiled(inner))
      assert {:ok, %Definition{}} = Draft.definition(inner)
    end

    test "a group holding only an empty inner group is empty, and follows the empty-group rule" do
      groups = [
        group("write"),
        group("outer"),
        Map.put(group("hollow"), "parent", "outer"),
        group("later"),
        group("other")
      ]

      steps = [http("send", "write"), http("file", "later"), http("tell", "other")]

      through = [
        %{"from" => "write", "to" => "outer"},
        %{"from" => "outer", "to" => "later"},
        %{"from" => "later", "to" => "other"}
      ]

      refute MapSet.member?(Draft.filled(groups, steps), "outer")
      attrs = compiled(draft(groups, steps, through))
      refute Enum.any?(attrs["steps"], &(&1["group"] in ["outer", "hollow"]))
      assert {"send", "file", "ok"} in paths(attrs)
      assert {:ok, %Definition{}} = Draft.definition(draft(groups, steps, through))

      split = [
        %{"from" => "write", "to" => "outer"},
        %{"from" => "outer", "to" => "later"},
        %{"from" => "outer", "to" => "other"}
      ]

      assert {:error, errors} = Draft.definition(draft(groups, steps, split))
      assert empty_error?(errors, "outer")
    end

    test "where pipes split or join, or an If it fails pipe or a loop touches it, is an error" do
      shapes = [
        split: [
          %{"from" => "write", "to" => "gap"},
          %{"from" => "gap", "to" => "later"},
          %{"from" => "gap", "to" => "other"}
        ],
        join: [
          %{"from" => "write", "to" => "gap"},
          %{"from" => "other", "to" => "gap"},
          %{"from" => "gap", "to" => "later"}
        ],
        failure: [
          %{"from" => "write", "to" => "gap", "kind" => "failure", "on" => "error"},
          %{"from" => "gap", "to" => "later"}
        ],
        loop: [
          %{"from" => "write", "to" => "gap"},
          %{"from" => "gap", "to" => "write", "kind" => "loop", "max_visits" => 2}
        ]
      ]

      for {shape, pipes} <- shapes do
        assert {:error, errors} = Draft.definition(other(pipes)), "#{shape} published"
        assert empty_error?(errors, "gap"), "#{shape} has no empty_group error"
        refute Draft.skipped?("gap", pipes)
      end
    end
  end

  describe "every problem at once (E-06)" do
    test "two unset steps and a pipe into a group with no step are all named" do
      one = put_in(http("one", "write"), ["settings", "url"], "nope")
      two = put_in(http("two", "write"), ["settings", "url"], "nope")
      pipes = [%{"from" => "write", "to" => "later", "kind" => "failure", "on" => "error"}]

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

      into = [
        %{"from" => "decide", "to" => "later"},
        %{"from" => "decide", "to" => "later", "on" => "rejected"}
      ]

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
      assert unmarked(error.message) =~ "its group's last step, a,"
      assert unmarked(error.message) =~ "one of: ok"
    end

    test "a success path with no outcome says where on comes from" do
      pipes = [%{"from" => "write", "to" => "send", "kind" => "success"}]
      steps = [http("a", "write"), http("b", "send")]

      assert {:error, errors} =
               Draft.compile(draft([group("write"), group("send")], steps, pipes))

      assert [error] = Enum.filter(errors, &(&1[:rule] == "pipe_kind"))
      assert error.message =~ "group's last step"
    end

    test "a group nothing leads to is said on the group by its name, in any mode" do
      for mode <- ["together", "in_order"] do
        groups = [group("write"), group("share", mode)]
        steps = [http("a", "write"), http("b", "share"), http("c", "share")]
        result = Draft.definition(draft(groups, steps))

        assert {:error, [%{group: "share", rule: "unreached"} = error]} = result
        refute Map.has_key?(error, :step)

        assert unmarked(error.message) ==
                 "Nothing leads to the group Share. Draw a pipe into it from the start group or another group."

        refute unmarked(error.message) =~ "__"
      end
    end

    test "a group nothing leads to is said, unless the start is empty: a run then begins in it" do
      each =
        Map.merge(group("each"), %{"mode" => "for_each", "rules" => %{"items" => "input.rows"}})

      both = draft([group("write"), each], [http("a", "write"), http("b", "each")])
      assert {:error, [%{group: "each", rule: "unreached"}]} = Draft.definition(both)

      alone = draft([group("write"), each], [http("b", "each")])
      assert {:ok, definition} = Draft.definition(alone)
      assert %{group: "each"} = Definition.start(definition, nil)
    end

    test "a group inside a group nothing leads to says the pipe goes into the group on the canvas" do
      groups = [
        group("write"),
        group("wrap"),
        Map.put(group("middle"), "parent", "wrap"),
        Map.put(group("inner"), "parent", "middle")
      ]

      steps = [http("a", "write"), http("b", "inner")]

      assert {:error, [%{group: "inner", rule: "unreached"} = error]} =
               Draft.definition(draft(groups, steps))

      assert unmarked(error.message) ==
               "Nothing leads to the group Inner. It runs inside Wrap, so draw a pipe into Wrap from the start group or another group."

      assert {:ok, _definition} =
               Draft.definition(draft(groups, steps, [%{"from" => "write", "to" => "wrap"}]))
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

  describe "a line that joins another line" do
    @meet_start %{"type" => "webhook", "key" => "refund", "group" => "b1"}

    # Line A is a1 → a2 → a3 from the main trigger, line B is b1 → b2 (and b3 on b1's failure
    # when `branch?`) from a webhook; `pipes` are added after them.
    defp meeting(pipes, branch? \\ false) do
      keys = ~w(a1 a2 a3 b1 b2) ++ if(branch?, do: ["b3"], else: [])
      own = if branch?, do: [failure("b1", "b3")], else: []

      keys
      |> Enum.map(&group/1)
      |> draft(
        Enum.map(keys, &http(&1 <> "_step", &1)),
        [
          %{"from" => "a1", "to" => "a2"},
          %{"from" => "a2", "to" => "a3"},
          %{"from" => "b1", "to" => "b2"}
        ] ++ own ++ pipes
      )
      |> Map.put("triggers", [%{"type" => "manual"}, @meet_start])
    end

    defp meet(from, to), do: %{"from" => from, "to" => to, "kind" => "meet"}

    defp failure(from, to),
      do: %{"from" => from, "to" => to, "kind" => "failure", "on" => "error"}

    defp messages(errors, n), do: for(%{pipe: ^n, message: message} <- errors, do: message)

    test "from one line's last group into another line it builds, and the run's line goes on there" do
      draft = meeting([meet("b2", "a3")])

      assert Draft.lines(draft) == %{
               "trigger" => MapSet.new(~w(a1 a2 a3)),
               "refund" => MapSet.new(~w(b1 b2))
             }

      assert {:ok, built} = Draft.definition(draft)

      assert Definition.line(built, "refund") == MapSet.new(~w(b1_step b2_step a3_step))
      assert Definition.line(built, "trigger") == MapSet.new(~w(a1_step a2_step a3_step))
    end

    test "inside one line it is refused" do
      draft = %{
        (meeting([])
         |> Map.put("triggers", [%{"type" => "manual"}]))
        | "pipes" => [
            %{"from" => "a1", "to" => "a2"},
            %{"from" => "a1", "to" => "a3"},
            meet("a2", "a3")
          ]
      }

      assert {:error, errors} = Draft.definition(draft)
      assert [message] = messages(errors, 3)
      assert message =~ "into a group of another trigger's line"
    end

    test "a line leaves to another line once" do
      assert {:error, errors} =
               Draft.definition(meeting([meet("b2", "a3"), meet("b3", "a2")], true))

      assert messages(errors, 5) == []
      assert [message] = messages(errors, 6)
      assert message =~ "leaves to another line once"
    end

    test "it leaves its line's last group, though a failure path may leave it too" do
      assert {:error, errors} = Draft.definition(meeting([meet("b1", "a3")]))
      assert [message] = messages(errors, 4)
      assert message =~ "from its last group" and message =~ "B1"

      assert {:ok, _built} =
               Draft.definition(meeting([meet("b2", "a3"), failure("b2", "b3")], true))
    end

    test "it has no rounds" do
      capped = Map.put(meet("b2", "a3"), "max_visits", 2)

      assert {:error, errors} = Draft.definition(meeting([capped]))
      assert [message] = messages(errors, 4)
      assert message =~ "no rounds"
    end

    test "two meets that would make a loop are refused as a loop without a cap" do
      assert {:error, errors} = Draft.definition(meeting([meet("b2", "a3"), meet("a3", "b1")]))
      assert Enum.any?(errors, &(&1[:rule] == "loop_cap"))
      assert Enum.all?(errors, &(&1[:rule] == "loop_cap"))
    end

    test "after the meet a step reads only what its start's line passed, said for that start" do
      reading = fn draft, path ->
        check = %{
          "id" => "check",
          "group" => "a3",
          "type" => "condition",
          "name" => "Check",
          "settings" => %{"rules" => [%{"path" => path, "op" => "not_empty"}]}
        }

        Map.update!(draft, "steps", &(&1 ++ [check]))
      end

      met = meeting([meet("b2", "a3")])

      assert {:error, [error]} = Draft.definition(reading.(met, "steps.a2_step.output"))

      assert %{step: "check", group: "a3", rule: "line_read", message: message} = error
      assert unmarked(message) == "Check reads a2_step, but runs from B1 never pass a2_step."

      assert {:error, [%{step: "check", message: other}]} =
               Draft.definition(reading.(met, "steps.b1_step.output"))

      assert unmarked(other) =~ "runs from A1 never pass b1_step"

      assert {:ok, _built} = Draft.definition(reading.(met, "trigger.start"))
      assert {:ok, _built} = Draft.definition(reading.(met, "steps.a3_step.output"))

      one_start = Map.put(met, "triggers", [%{"type" => "manual"}])

      one_line = %{
        one_start
        | "pipes" => Enum.reject(met["pipes"], &(unmarked(&1["kind"]) == "meet"))
      }

      assert {:ok, _built} =
               one_line
               |> Map.update!("groups", &Enum.reject(&1, fn g -> g["key"] in ~w(b1 b2) end))
               |> Map.update!("steps", &Enum.reject(&1, fn s -> s["group"] in ~w(b1 b2) end))
               |> Map.update!("pipes", &Enum.reject(&1, fn p -> unmarked(p["from"]) == "b1" end))
               |> reading.("steps.a2_step.output")
               |> Draft.definition()
    end

    test "a pipe's condition or a for-each list that reads past the line is said on the pipe or group" do
      piped =
        meeting([
          meet("b2", "a3"),
          %{
            "from" => "a3",
            "to" => "a4",
            "condition" => %{
              "value" => "steps.a1_step.output.ok",
              "is" => "eq",
              "compared_with" => "1"
            }
          }
        ])
        |> Map.update!("groups", &(&1 ++ [group("a4")]))
        |> Map.update!("steps", &(&1 ++ [http("a4_step", "a4")]))

      assert {:error, [error]} = Draft.definition(piped)
      assert %{pipe: 5, rule: "line_read", message: message} = error
      refute Map.has_key?(error, :step)
      assert unmarked(message) =~ "reads a1_step, but runs from B1 never pass a1_step."

      each =
        meeting([meet("b2", "a3"), %{"from" => "a3", "to" => "a4"}])
        |> Map.update!(
          "groups",
          &(&1 ++ [group("a4", "for_each", %{"items" => "steps.a2_step.output.items"})])
        )
        |> Map.update!("steps", &(&1 ++ [http("a4_step", "a4")]))

      assert {:error, [%{group: "a4", rule: "line_read", message: words}]} =
               Draft.definition(each)

      assert unmarked(words) =~ "runs from B1 never pass a2_step"
    end

    test "a plain pipe into another line is still refused, and says what joins it" do
      assert {:error, errors} = Draft.definition(meeting([%{"from" => "b2", "to" => "a3"}]))
      assert [%{message: message}] = Enum.filter(errors, &(&1[:group] == "a3"))
      assert message =~ "A1" and message =~ "B1" and message =~ "a pipe that joins another line"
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
