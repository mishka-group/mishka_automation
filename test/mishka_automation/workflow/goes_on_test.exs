# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.GoesOnTest do
  @moduledoc """
  What a step goes on with inside its group and out of it: a step whose outcomes come from its own
  settings goes on with each good one, whatever its switches say, and one with a pipe of its own takes
  only that (ADR 0092).
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.StepType
  alias MishkaAutomation.Test.FilledSteps
  alias MishkaAutomation.Workflow.{Definition, Draft}

  # A For each and its Join are the group's way to run; this condition reads nothing before it.
  @steps FilledSteps.settings()
         |> Map.drop(~w(for_each join))
         |> Map.put("condition", %{
           "match" => "all",
           "rules" => [%{"path" => "input.paid", "op" => "eq", "value" => true}]
         })

  @labels [
    %{"key" => "question", "means" => "It asks something."},
    %{"key" => "praise", "means" => "It says something good."}
  ]

  setup do
    %{site: create_site!()}
  end

  defp sort(unsure),
    do:
      step("sort", "main", "ai.classify", %{
        "prompt" => "Hello",
        "labels" => @labels,
        "unsure" => unsure
      })

  defp log(id, group), do: step(id, group, "flow.log", %{"message" => "Said"})

  defp step(id, group, type, settings),
    do: %{"id" => id, "group" => group, "type" => type, "name" => id, "settings" => settings}

  defp group(key, more \\ %{}), do: Map.merge(%{"key" => key, "name" => String.upcase(key)}, more)

  defp draft(groups, steps, pipes \\ []),
    do: %{
      "meta" => %{"name" => "Sort"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

  defp ways(draft, from, site) do
    assert {:ok, built} = Draft.definition(draft, site.id)
    Enum.sort(for %{from: ^from} = edge <- built.edges, do: {edge.on, edge.to})
  end

  defp warned(draft, site) do
    {:ok, built} = Draft.definition(draft, site.id)

    for %{rule: "no_path", message: message} <- Definition.warnings(built, site.id),
        do: unmarked(message)
  end

  test "a step of every type that builds alone builds with a step after it, whatever its switches",
       %{site: site} do
    for {type, filled} <- @steps, settings <- switched(type, filled) do
      one = step("one", "main", type, settings)

      with {:ok, _built} <- Draft.definition(draft([group("main")], [one]), site.id) do
        after_it = Draft.definition(draft([group("main")], [one, log("two", "main")]), site.id)
        assert {^type, ^settings, {:ok, built}} = {type, settings, after_it}
        {:ok, module} = MishkaAutomation.Plugins.fetch(:step_types, type)
        followed = for %{from: "one", to: "two", on: on} <- built.edges, do: on

        case StepType.own_outcomes(module, settings) do
          [] -> assert {^type, [_first]} = {type, followed}
          own -> assert {type, Enum.sort(followed)} == {type, Enum.sort(own)}
        end
      end
    end
  end

  # The settings as filled, then with each switch of the type (a yes or no) turned the other way.
  defp switched(type, filled) do
    case Definition.build_step(step("one", "main", type, filled)) do
      {:ok, %{settings: %_{} = built}} ->
        turned =
          for {key, value} when is_boolean(value) <- Map.from_struct(built),
              do: Map.put(filled, to_string(key), not value)

        [filled | turned]

      _no_settings ->
        [filled]
    end
  end

  test "the next step runs whichever label is picked; a refusal and an error go nowhere", ctx do
    for {unsure, more} <- [{true, [{"unsure", "tell"}]}, {false, []}] do
      draft = draft([group("main")], [sort(unsure), log("tell", "main")])

      assert ways(draft, "sort", ctx.site) == [
               {"praise", "tell"},
               {"question", "tell"} | more
             ]

      assert [refused] = warned(draft, ctx.site)
      assert refused =~ "when it is refused:"
    end
  end

  test "each label joins the others side by side, and leaves a group inside a group", ctx do
    together = draft([group("main", %{"mode" => "together"})], [sort(false), log("tell", "main")])

    assert ways(together, "sort", ctx.site) == [
             {"praise", "main__join"},
             {"question", "main__join"}
           ]

    inside =
      draft(
        [group("all"), group("main", %{"parent" => "all", "place" => 0})],
        [log("tell", "all"), sort(false)]
      )

    assert ways(inside, "sort", ctx.site) == [{"praise", "tell"}, {"question", "tell"}]
  end

  describe "a pipe out of its group" do
    defp piped(pipes),
      do:
        draft(
          [group("main"), group("ask"), group("rest")],
          [sort(false), log("answer", "ask"), log("keep", "rest")],
          Enum.map(pipes, &Map.put(&1, "from", "main"))
        )

    @rule %{"value" => "input.paid", "is" => "eq", "compared_with" => "yes"}

    test "a label with a pipe of its own takes only that; the rest take the Otherwise pipe",
         ctx do
      draft = piped([%{"to" => "ask", "on" => "question"}, %{"to" => "rest"}])
      assert ways(draft, "sort", ctx.site) == [{"praise", "keep"}, {"question", "answer"}]
    end

    test "conditions are asked of each label that has no pipe, and after one's own", ctx do
      draft = piped([%{"to" => "ask", "condition" => @rule}, %{"to" => "rest"}])
      assert ways(draft, "sort", ctx.site) == [{"praise", "pipe__1"}, {"question", "pipe__1"}]
      assert ways(draft, "pipe__1", ctx.site) == [{"false", "keep"}, {"true", "answer"}]

      asked =
        piped([
          %{"to" => "ask", "on" => "question", "condition" => @rule},
          %{"to" => "rest"}
        ])

      assert ways(asked, "sort", ctx.site) == [{"praise", "keep"}, {"question", "pipe__1"}]
      assert ways(asked, "pipe__1", ctx.site) == [{"false", "keep"}, {"true", "answer"}]
    end

    test "a loop counts its rounds once, not for each label", ctx do
      draft =
        draft(
          [group("main")],
          [sort(false)],
          [%{"from" => "main", "to" => "main", "max_visits" => 3, "kind" => "loop"}]
        )

      assert ways(draft, "sort", ctx.site) == [{"praise", "pipe__1"}, {"question", "pipe__1"}]
      assert ways(draft, "pipe__1", ctx.site) == [{"true", "sort"}]
    end

    test "a label no pipe takes ends the run, and the Audit says so", ctx do
      draft =
        draft([group("main"), group("ask")], [sort(false), log("answer", "ask")], [
          %{"from" => "main", "to" => "ask", "on" => "question"}
        ])

      assert [ends] = warned(draft, ctx.site)
      assert ends =~ ~s(it ends with "praise")
      refute ends =~ "question"
    end
  end
end
