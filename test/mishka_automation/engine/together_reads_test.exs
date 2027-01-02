# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.TogetherReadsTest do
  # A run's pieces run in the Jido process, which reaches the sandbox only in shared mode.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Data

  setup :automation_site

  defp log(id, group, message),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "flow.log",
      "name" => id,
      "settings" => %{"level" => "info", "message" => message}
    }

  # From `from`, a pipe to Held when `path` equals `value`, else one to Missed.
  defp pipes(from, path, value),
    do: [
      %{
        "from" => from,
        "to" => "held",
        "condition" => %{"value" => path, "is" => "eq", "compared_with" => value}
      },
      %{"from" => from, "to" => "missed"}
    ]

  defp run!(ctx, groups, steps, pipes, input \\ %{"order" => "A-1"}) do
    draft = %{
      "meta" => %{"name" => "Reads"},
      "triggers" => [%{"type" => "manual"}],
      "groups" =>
        groups ++
          [%{"key" => "held", "name" => "Held"}, %{"key" => "missed", "name" => "Missed"}],
      "steps" =>
        steps ++ [log("held_note", "held", "held"), log("missed_note", "missed", "missed")],
      "pipes" => pipes
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp took(run),
    do: Enum.filter(["held_note", "missed_note"], &Map.has_key?(run.data["steps"], &1))

  test "a pipe after a together group reads a step inside it, and its condition holds", ctx do
    run =
      run!(
        ctx,
        [%{"key" => "score", "name" => "Score", "mode" => "together"}],
        [
          log("risk", "score", "low {{input.order}}"),
          log("fraud", "score", "clean")
        ],
        pipes("score", "steps.risk.output.message", "low A-1")
      )

    assert run.state == :succeeded
    assert run.data["steps"]["risk"]["output"]["message"] == "low A-1"
    assert run.data["steps"]["fraud"]["outcome"] == "ok"
    assert took(run) == ["held_note"]
  end

  test "a group inside a together group: its steps reach the run through both joins", ctx do
    run =
      run!(
        ctx,
        [
          %{"key" => "outer", "name" => "Outer", "mode" => "together"},
          %{
            "key" => "inner",
            "name" => "Inner",
            "mode" => "together",
            "parent" => "outer",
            "place" => 0
          }
        ],
        [
          log("deep", "inner", "deep"),
          log("deep_too", "inner", "deep too"),
          log("side", "outer", "side")
        ],
        pipes("outer", "steps.deep_too.output.message", "deep too")
      )

    assert run.state == :succeeded
    assert run.data["steps"]["deep"]["output"]["message"] == "deep"
    assert run.data["steps"]["side"]["outcome"] == "ok"
    assert took(run) == ["held_note"]
  end

  test "a group inside a branch reads what its branch answered before it", ctx do
    inner = fn key, parent, more ->
      Map.merge(%{"key" => key, "name" => key, "parent" => parent, "place" => 1}, more)
    end

    run =
      run!(
        ctx,
        [
          %{"key" => "outer", "name" => "Outer", "mode" => "together"},
          inner.("line", "outer", %{"place" => 0}),
          inner.("deep", "line", %{"mode" => "together"}),
          inner.("each", "line", %{
            "place" => 2,
            "mode" => "for_each",
            "rules" => %{"items" => "input.items", "lane" => "item"}
          })
        ],
        [
          log("side", "outer", "side"),
          log("first", "line", "first {{input.order}}"),
          log("reads", "deep", "{{steps.first.output.message}}"),
          log("item", "each", "{{steps.first.output.message}} {{item}}")
        ],
        pipes("outer", "steps.reads.output.message", "first A-1"),
        %{"order" => "A-1", "items" => ["a", "b"]}
      )

    assert run.state == :succeeded
    assert took(run) == ["held_note"]

    entries = Data.merged(run.data["steps"]["each__join"]["output"]["$branches"], opts(ctx))
    assert Enum.map(entries, & &1["output"]["message"]) == ["first A-1 a", "first A-1 b"]
  end

  test "a for-each group's steps stay on its branch rows; its join holds every item", ctx do
    run =
      run!(
        ctx,
        [
          %{
            "key" => "each",
            "name" => "Each",
            "mode" => "for_each",
            "rules" => %{"items" => "input.items"}
          }
        ],
        [log("per_item", "each", "item")],
        pipes("each", "steps.per_item.output.message", "item"),
        %{"items" => ["a", "b"]}
      )

    assert run.state == :succeeded
    refute Map.has_key?(run.data["steps"], "per_item")
    assert took(run) == ["missed_note"]
    assert %{"$branches" => _gate, "total" => 2} = run.data["steps"]["each__join"]["output"]
  end
end
