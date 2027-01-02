# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DraftWaysTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Workflow.{Definition, Draft, Splits}

  defp step(id, group, type \\ "flow.log", settings \\ %{"message" => "done"}),
    do: %{"id" => id, "group" => group, "type" => type, "name" => id, "settings" => settings}

  defp way(from, to), do: %{"from" => from, "to" => to, "kind" => "split"}
  defp pipe(from, to, more \\ %{}), do: Map.merge(%{"from" => from, "to" => to}, more)

  defp condition(value), do: %{"value" => value, "is" => "eq", "compared_with" => "yes"}

  # A group of one step for each key, its step named after it ("write" holds "write_it").
  defp draft(keys, pipes, more \\ %{}) do
    Map.merge(
      %{
        "meta" => %{"name" => "Ways"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => for(key <- keys, do: %{"key" => key, "name" => String.capitalize(key)}),
        "steps" => for(key <- keys, do: step("#{key}_it", key)),
        "pipes" => pipes
      },
      more
    )
  end

  # Read splits to Write, then Check, and to Translate; both lead to Publish.
  defp meeting(more \\ []) do
    draft(
      ~w(read write check translate publish),
      [
        way("read", "write"),
        way("read", "translate"),
        pipe("write", "check"),
        pipe("check", "publish"),
        pipe("translate", "publish")
      ] ++ more
    )
  end

  defp put_group(draft, key, more),
    do:
      Map.update!(
        draft,
        "groups",
        &Enum.map(&1, fn group ->
          if group["key"] == key, do: Map.merge(group, more), else: group
        end)
      )

  defp edges(draft) do
    {:ok, attrs} = Draft.compile(draft)
    MapSet.new(attrs["edges"], &{&1["from"], &1["on"], &1["to"]})
  end

  defp join(draft) do
    {:ok, attrs} = Draft.compile(draft)
    Enum.find(attrs["steps"], &(&1["id"] == "read__ways__join"))
  end

  defp refused(draft) do
    assert {:error, errors} = Draft.builder(draft)
    for error <- errors, do: {error[:pipe], error[:rule], unmarked(error.message)}
  end

  defp warned(draft) do
    {:ok, definition} = Draft.definition(draft)
    Draft.warnings(draft, definition)
  end

  describe "what a split compiles to" do
    test "one start of every way, each way in its own line, and a join before where they meet" do
      assert edges(meeting()) ==
               MapSet.new([
                 {"read_it", "ok", "read__ways__split"},
                 {"read__ways__split", "ok", "write_it"},
                 {"read__ways__split", "ok", "translate_it"},
                 {"write_it", "ok", "check_it"},
                 {"check_it", "ok", "read__ways__join"},
                 {"translate_it", "ok", "read__ways__join"},
                 {"read__ways__join", "ok", "publish_it"}
               ])
    end

    test "the steps stand in the order a run meets them" do
      {:ok, attrs} = Draft.compile(meeting())

      assert Enum.map(attrs["steps"], & &1["id"]) ==
               ~w(read_it read__ways__split write_it check_it translate_it read__ways__join publish_it)
    end

    test "ways that lead to no group in common each end at the join, and nothing follows it" do
      found =
        edges(
          draft(~w(read write check translate), [
            way("read", "write"),
            way("read", "translate"),
            pipe("write", "check")
          ])
        )

      assert {"check_it", "ok", "read__ways__join"} in found
      assert {"translate_it", "ok", "read__ways__join"} in found
      refute Enum.any?(found, &(elem(&1, 0) == "read__ways__join"))
    end

    test "the draft comes back with the same pipes and rules, and builds to the same definition" do
      ways = %{"join" => "count", "count" => 1, "on_failure" => "continue"}
      draft = put_group(meeting(), "read", %{"rules" => %{"ways" => ways}})

      assert {:ok, definition} = Draft.definition(draft)
      back = Draft.of(definition)

      assert Enum.map(back["pipes"], &{&1["from"], &1["to"], &1["kind"]}) ==
               Enum.map(draft["pipes"], &{&1["from"], &1["to"], &1["kind"] || "always"})

      assert back["steps"] |> Enum.map(& &1["id"]) == Enum.map(draft["steps"], & &1["id"])
      assert hd(back["groups"])["rules"]["ways"] |> Map.take(Map.keys(ways)) == ways
      assert {:ok, ^definition} = Draft.definition(back)
      assert {:ok, ^definition} = definition |> Definition.dump() |> Definition.builder()
    end

    test "the join holds the rules of the ways, each empty one filled as a group's is" do
      draft =
        meeting()
        |> put_group("read", %{
          "rules" => %{
            "join" => "all",
            "max_parallel" => 7,
            "ways" => %{"join" => "count", "count" => 1}
          }
        })
        |> Map.put("limits", %{"group_defaults" => %{"on_failure" => "continue"}})

      assert %{
               "join" => "count",
               "count" => 1,
               "on_failure" => "continue",
               "max_parallel" => parallel,
               "retry" => %{"times" => 0, "only" => "all"}
             } = join(draft)["settings"]

      assert parallel != 7
    end

    test "the made steps name the ways in the builder's words" do
      assert unmarked(join(meeting())["name"]) == "Read: all ways finished"

      first = put_group(meeting(), "read", %{"rules" => %{"ways" => %{"join" => "count"}}})
      assert unmarked(join(first)["name"]) == "Read: Done when (A number of them)"
    end

    test "ways after an approval leave on its yes alone" do
      ask =
        step("read_it", "read", "approval", %{"prompt" => "Go?", "answered_by" => ["role:owner"]})

      draft = Map.update!(meeting(), "steps", &[ask | tl(&1)])

      found = edges(draft)
      assert {"read_it", "approved", "read__ways__split"} in found
      assert [_yes] = Enum.filter(found, &(elem(&1, 2) == "read__ways__split"))
    end

    test "a trigger with no step of its own starts both ways" do
      draft = Map.update!(meeting(), "steps", &tl/1)

      assert {:ok, definition} = Draft.definition(draft)
      assert Definition.start(definition).id == "read__ways__split"
    end

    test "the longest key a group may have still names its made steps" do
      long = String.duplicate("a", 24)
      draft = draft([long, "b", "c"], [way(long, "b"), way(long, "c")])

      draft = %{draft | "steps" => [step("one", long), step("two", "b"), step("three", "c")]}
      assert {:ok, _definition} = Draft.definition(draft)
    end

    test "a failed way takes the failure path of the split group, whichever that group has" do
      failing = pipe("read", "tell", %{"on" => "error", "kind" => "failure"})

      draft =
        draft(~w(read write translate tell), [
          way("read", "write"),
          way("read", "translate"),
          failing
        ])

      assert {"read__ways__join", "error", "tell_it"} in edges(draft)
      assert {"read_it", "error", "tell_it"} in edges(draft)

      again = put_group(draft, "read", %{"rules" => %{"retry" => %{"times" => 1}}})
      assert {"read__ways__join", "error", "tell_it"} in edges(again)

      either = List.replace_at(draft["pipes"], 2, %{failing | "on" => "any_failure"})
      assert {"read__ways__join", "error", "tell_it"} in edges(%{draft | "pipes" => either})
    end

    test "a group that goes back keeps its loop beside the ways" do
      again = pipe("read", "read", %{"max_visits" => 3, "condition" => condition("input.again")})

      found = meeting([again]) |> edges()
      assert {"read_it", "ok", "pipe__6"} in found
      assert {"pipe__6", "true", "read_it"} in found
      assert {"pipe__6", "false", "read__ways__split"} in found
    end

    test "a level and a budget of the split group stay its own steps'" do
      draft = put_group(meeting(), "read", %{"level" => 1, "budget" => 2.5})
      assert {:ok, definition} = Draft.definition(draft)
      by_id = Map.new(definition.steps, &{&1.id, &1})

      assert %{level: 1, group_budgets: [%{group: "read", cap: 2.5}]} = by_id["read_it"]
      assert %{level: nil, group_budgets: nil} = by_id["read__ways__split"]
      assert %{level: nil, group_budgets: nil} = by_id["read__ways__join"]
    end
  end

  describe "what a split may not look like" do
    test "one arrow alone is an ordinary one" do
      assert refused(draft(~w(read write), [way("read", "write")])) == [
               {1, "ways_alone",
                "Only one arrow out of Read says \"At the same time\". Draw a second one, or make this an ordinary arrow."}
             ]
    end

    test "no other way onwards stands beside them, and the arrow says what to do" do
      keys = ~w(read write translate publish)
      ways = [way("read", "write"), way("read", "translate")]

      assert refused(
               draft(
                 keys,
                 ways ++ [pipe("read", "publish", %{"condition" => condition("input.a")})]
               )
             ) ==
               [
                 {3, "ways_beside",
                  "Out of Read the run goes either all ways at the same time, or one way by a condition. For both, put a group with a \"Choose a path\" step first."}
               ]

      assert refused(draft(keys, ways ++ [pipe("read", "publish")])) == [
               {3, "ways_beside",
                "Out of Read the run already goes several ways at the same time. Make this arrow \"At the same time\" too, or take it away."}
             ]
    end

    test "two ways enter two groups" do
      assert [{2, "ways_twice", "Two ways out of Read lead straight to Write." <> _what_to_do}] =
               refused(draft(~w(read write), [way("read", "write"), way("read", "write")]))
    end

    test "ways meet at one group" do
      # Check leads to Publish, and by a condition to Archive, where Translate leads too.
      keys = ~w(read write translate publish archive)

      pipes = [
        way("read", "write"),
        way("read", "translate"),
        pipe("write", "publish"),
        pipe("translate", "publish"),
        pipe("write", "archive", %{"condition" => condition("input.a")}),
        pipe("translate", "archive", %{"condition" => condition("input.a")})
      ]

      assert refused(draft(keys, pipes)) == [
               {5, "ways_meet",
                "The ways out of Read already meet at Publish. Lead this arrow there too, or let the way end before it."}
             ]
    end

    test "only its own way leads into a group of a way" do
      sentence =
        "Translate stands in a way that runs at the same time as others. Only arrows of that same way may lead into it."

      assert refused(
               draft(~w(read write translate), [
                 way("read", "write"),
                 way("read", "translate"),
                 pipe("write", "translate")
               ])
             ) == [{3, "ways_entered", sentence}]

      # From before the split, and from after where the ways meet.
      assert refused(
               draft(~w(begin read write translate), [
                 pipe("begin", "read"),
                 pipe("begin", "translate", %{"condition" => condition("input.a")}),
                 way("read", "write"),
                 way("read", "translate")
               ])
             ) == [{2, "ways_entered", sentence}]

      assert {6, "ways_entered", sentence} in refused(
               meeting([pipe("publish", "translate", %{"max_visits" => 2, "kind" => "loop"})])
             )
    end

    test "a way leads nowhere but to its own groups and to where the ways meet" do
      sentence =
        "This arrow leaves its way. A way goes on only to its own groups, or to the group where the ways meet."

      # Back before the split, as a loop and as a plain arrow, and into the other way as a loop.
      for more <- [
            pipe("check", "read", %{"max_visits" => 2, "kind" => "loop"}),
            pipe("check", "read", %{"condition" => condition("input.a")}),
            pipe("check", "translate", %{"max_visits" => 2, "kind" => "loop"})
          ],
          do: assert(refused(meeting([more])) == [{6, "ways_left", sentence}])
    end

    test "a way does not split again" do
      pipes = [
        way("read", "write"),
        way("read", "translate"),
        way("write", "check"),
        way("write", "draw")
      ]

      assert [
               {3, "ways_inside",
                "Write already stands in a way that runs at the same time" <> _what_to_do}
             ] =
               refused(draft(~w(read write translate check draw), pipes))
    end

    test "a way may split again after the ways met" do
      draft =
        draft(~w(read write translate publish tell post), [
          way("read", "write"),
          way("read", "translate"),
          pipe("write", "publish"),
          pipe("translate", "publish"),
          way("publish", "tell"),
          way("publish", "post")
        ])

      assert {:ok, _definition} = Draft.definition(draft)
    end

    test "a loop inside one way and one around the whole split are fine" do
      again = %{"max_visits" => 2, "kind" => "loop", "condition" => condition("input.again")}
      inside = pipe("check", "write", again)
      around = pipe("publish", "read", again)

      assert {:ok, _definition} = Draft.definition(meeting([inside, around]))
    end

    test "an arrow of a way holds nothing that could stop it" do
      for more <- [%{"condition" => condition("input.a")}, %{"on" => "ok"}, %{"max_visits" => 2}] do
        pipes = [Map.merge(way("read", "write"), more), way("read", "translate")]

        assert {1, "pipe_kind", "An arrow \"At the same time\" is always taken:" <> _what} =
                 ~w(read write translate) |> draft(pipes) |> refused() |> hd()
      end
    end

    test "an empty group at the start of a way is still to be filled" do
      draft =
        Map.update!(
          meeting(),
          "steps",
          &Enum.reject(&1, fn step -> step["id"] == "translate_it" end)
        )

      assert {2, "empty_group", "Group Translate has no steps yet."} in refused(draft)
    end

    test "a rule no plugin brings is said on the group" do
      draft = put_group(meeting(), "read", %{"rules" => %{"ways" => %{"join" => "nobody"}}})
      assert {:error, [%{group: "read", message: message}]} = Draft.builder(draft)
      assert unmarked(message) == "There is no rule nobody."
    end
  end

  describe "what may surprise" do
    defp first_done(draft),
      do: put_group(draft, "read", %{"rules" => %{"ways" => %{"join" => "count", "count" => 1}}})

    defp reads(draft, id, path),
      do: Map.update!(draft, "steps", fn steps -> Enum.map(steps, &reading(&1, id, path)) end)

    defp reading(%{"id" => id} = step, id, path),
      do: put_in(step, ["settings", "message"], "{{#{path}}}")

    defp reading(step, _id, _path), do: step

    defp rules(warnings, rule), do: Enum.filter(warnings, &(&1[:rule] == rule))

    test "a step that reads a way which may be skipped is warned about, and not when all are waited for" do
      draft = reads(meeting(), "publish_it", "steps.check_it.output.message")
      assert rules(warned(draft), "skipped_read") == []

      assert [%{step: "publish_it", message: message}] =
               draft |> first_done() |> warned() |> rules("skipped_read")

      assert unmarked(message) =~ "publish_it reads check_it, in a way that may not have finished"

      carried = put_group(draft, "read", %{"rules" => %{"ways" => %{"on_failure" => "continue"}}})
      assert [%{step: "publish_it"}] = carried |> warned() |> rules("skipped_read")
    end

    test "a step of the same way reads the one before it with no warning" do
      draft = meeting() |> reads("check_it", "steps.write_it.output.message") |> first_done()
      assert rules(warned(draft), "skipped_read") == []
    end

    test "a step of another way has not run by then" do
      draft = reads(meeting(), "translate_it", "steps.write_it.output.message")
      assert [%{step: "translate_it"}] = draft |> warned() |> rules("later_read")
    end

    test "a way that may be skipped and does what cannot be taken back is said at publish" do
      draft =
        Map.update!(meeting(), "steps", fn steps ->
          Enum.map(
            steps,
            &if(&1["id"] == "write_it", do: Map.put(&1, "effect", "permanent"), else: &1)
          )
        end)

      assert rules(warned(draft), "skipped_effect") == []

      assert [%{step: "write_it", message: message}] =
               draft |> first_done() |> warned() |> rules("skipped_effect")

      assert unmarked(message) =~ "what it did by then cannot be taken back"
    end
  end

  describe "Splits.all/2" do
    test "names each way's groups and where they meet" do
      {:ok, draft} = Draft.builder(meeting())

      assert [%{group: "read", meets: "publish", ways: [write, translate]}] =
               Splits.all(draft.pipes, ["read"])

      assert {write.pipe, write.first, Enum.sort(write.groups)} == {1, "write", ~w(check write)}
      assert {translate.pipe, Enum.to_list(translate.groups)} == {2, ["translate"]}
    end

    test "is empty without a split, and leaves every pipe as it was" do
      {:ok, draft} = Draft.builder(draft(~w(read write), [pipe("read", "write")]))

      assert Splits.all(draft.pipes, ["read"]) == []
      assert %{pipes: [{pipe, 1}], onwards: [pipe]} = Splits.wired(draft.pipes, ["read"])
      assert [pipe] == draft.pipes
    end
  end
end
