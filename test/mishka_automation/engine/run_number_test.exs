# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.RunNumberTest do
  @moduledoc """
  A step reads the run's number in its site (`run.number`, #286): in a group's steps, in each item
  of a for-each group, walked one by one or in chunks, in a pipe's condition and in a script, and
  a second run reads the next number.
  """
  # The engine's jobs are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Data

  setup :automation_site

  defp log(id, message),
    do: %{
      "id" => id,
      "group" => id,
      "type" => "flow.log",
      "name" => id,
      "settings" => %{"message" => message}
    }

  defp workflow!(ctx, attempts) do
    keys = ~w(first each last other)

    draft = %{
      "meta" => %{"name" => "Numbered"},
      "triggers" => [%{"type" => "manual"}],
      "groups" =>
        Enum.map(keys, fn
          "each" ->
            %{"key" => "each", "name" => "each", "mode" => "for_each", "rules" => %{"times" => 2}}

          key ->
            %{"key" => key, "name" => key}
        end),
      "steps" => [
        log("first", "Run {{run.number}}"),
        Map.put(log("each", "{{item}} of {{run.number}}"), "retry", %{"max_attempts" => attempts}),
        log("last", "The second"),
        log("other", "Another")
      ],
      "pipes" => [
        %{"from" => "first", "to" => "each"},
        %{
          "from" => "each",
          "to" => "last",
          "kind" => "condition",
          "condition" => %{"value" => "run.number", "is" => "eq", "compared_with" => "2"}
        },
        %{"from" => "each", "to" => "other"}
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run = MishkaAutomation.get_run!(run.id, opts(ctx))
    assert run.state == :succeeded
    {run, Data.resolve(run.data["steps"], opts(ctx))}
  end

  # A body with no retries runs in chunks, one with retries in a branch per item.
  for {name, attempts, chunk?} <- [{"in a chunk", 1, true}, {"a branch each", 3, false}] do
    test "in a step, each item and a condition (#{name})", ctx do
      workflow = workflow!(ctx, unquote(attempts))

      for number <- 1..2 do
        {run, steps} = run!(ctx, workflow)
        assert run.number == number
        assert steps["first"]["output"]["message"] == "Run #{number}"

        assert Enum.map(steps["each__join"]["output"], & &1["output"]["message"]) ==
                 ["1 of #{number}", "2 of #{number}"]

        assert [unquote(chunk?)] ==
                 ctx
                 |> opts()
                 |> MishkaAutomation.list_branches!()
                 |> Enum.filter(&(&1.run_id == run.id))
                 |> Enum.map(& &1.chunk)
                 |> Enum.uniq()

        assert Map.has_key?(steps, "last") == (number == 2)
      end
    end
  end

  test "in a Choose a path's expression", ctx do
    draft = %{
      "meta" => %{"name" => "Scripted"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "check", "name" => "Check"}],
      "steps" => [
        %{
          "id" => "check",
          "group" => "check",
          "type" => "condition",
          "name" => "Check",
          "settings" => %{"script" => "run.number == 1"}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    {_run, steps} = run!(ctx, workflow)
    assert steps["check"]["output"] == %{"holds" => true}
  end
end
