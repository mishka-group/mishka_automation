# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LoopRoundsTest do
  @moduledoc """
  A loop that keeps its rounds (#131, the pipe's `keep_rounds`): every step it runs again keeps
  each round under `steps.<id>.rounds` (`round`, `outcome`, `output`) beside the last round's
  answer, in a real run and in the sandbox; a loop that does not keep them holds only the last;
  and a step reads `round`, 1 the first time it runs.
  """
  # The engine's jobs are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.Workflow.Draft

  setup :automation_site

  defp draft(keep?) do
    loop =
      %{
        "from" => "poll",
        "to" => "poll",
        "kind" => "loop",
        "max_visits" => 3,
        "at_cap" => "pipe",
        "condition" => %{"value" => "steps.ask.outcome", "is" => "eq", "compared_with" => "ok"}
      }

    %{
      "meta" => %{"name" => "Poll three times"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "poll", "name" => "Poll"},
        %{"key" => "pick", "name" => "Pick"}
      ],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "poll",
          "type" => "flow.log",
          "name" => "Ask",
          "settings" => %{"message" => "round {{round}}"}
        },
        %{
          "id" => "pick",
          "group" => "pick",
          "type" => "flow.log",
          "name" => "Pick",
          "settings" => %{"message" => "picked at round {{round}}"}
        }
      ],
      "pipes" => [
        if(keep?, do: Map.put(loop, "keep_rounds", true), else: loop),
        %{"from" => "poll", "to" => "pick"}
      ]
    }
  end

  defp run!(ctx, draft, sandbox?) do
    workflow = create_workflow!([project_id: ctx.project.id, draft: draft], opts(ctx))

    workflow =
      if sandbox?,
        do: workflow,
        else: MishkaAutomation.publish_workflow!(workflow, %{}, opts(ctx))

    run = start_run!(%{workflow_id: workflow.id, sandbox: sandbox?}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  for sandbox? <- [false, true] do
    test "a loop that keeps its rounds holds every round in order (sandbox: #{sandbox?})", ctx do
      run = run!(ctx, draft(true), unquote(sandbox?))

      assert run.state == :succeeded
      ask = Data.resolve(run.data["steps"], opts(ctx))["ask"]

      assert Enum.map(ask["rounds"], &{&1["round"], &1["outcome"], &1["output"]["message"]}) == [
               {1, "ok", "round 1"},
               {2, "ok", "round 2"},
               {3, "ok", "round 3"}
             ]

      assert ask["output"]["message"] == "round 3"
      assert run.data["steps"]["pick"]["output"]["message"] == "picked at round 1"
    end
  end

  test "a loop that does not keep its rounds holds only the last", ctx do
    run = run!(ctx, draft(false), false)

    assert run.state == :succeeded
    refute Map.has_key?(run.data["steps"]["ask"], "rounds")
    assert run.data["steps"]["ask"]["output"]["message"] == "round 3"
  end

  test "only the steps the loop runs again keep their rounds, and the draft read back drops the mark" do
    {:ok, attrs} = Draft.compile(draft(true))
    marked = for step <- attrs["steps"], step["keep_rounds"], do: step["id"]
    assert marked == ["ask"]

    {:ok, definition} = Draft.definition(draft(true))
    refute Enum.any?(Draft.of(definition)["steps"], &Map.has_key?(&1, "keep_rounds"))
  end
end
