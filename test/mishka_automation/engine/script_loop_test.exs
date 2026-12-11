# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ScriptLoopTest do
  @moduledoc """
  A Lua loop (#94, `MishkaAutomation.PipeKind.ScriptLoop`) through the engine: a run goes round
  while its expression says true and on once it says false, the loop's cap still stops it, and
  an expression that calls what the sandbox refuses fails the run with one short sentence.
  """
  # The job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Workflow.Draft

  setup :automation_site

  defp draft(script, cap \\ 5, at_cap \\ "pipe") do
    %{
      "meta" => %{"name" => "Lua loops"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "check", "name" => "Check"},
        %{"key" => "ask", "name" => "Ask"}
      ],
      "steps" => [
        %{
          "id" => "check",
          "group" => "check",
          "type" => "condition",
          "name" => "Check",
          "settings" => %{"rules" => [%{"path" => "input.go", "op" => "empty"}]}
        },
        %{
          "id" => "ask",
          "group" => "ask",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
        }
      ],
      "pipes" => [
        %{
          "from" => "check",
          "to" => "check",
          "on" => "true",
          "kind" => "script_loop",
          "max_visits" => cap,
          "at_cap" => at_cap,
          "script" => script
        },
        %{"from" => "check", "to" => "ask", "on" => "true"}
      ]
    }
  end

  defp run!(ctx, draft) do
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Oban.drain_queue(queue: :automation, with_recursion: true)
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "goes round while the expression says true, then takes the next pipe", ctx do
    run = run!(ctx, draft("round < 2"))

    assert run.state == :waiting
    assert run.current_step_id == "ask"
    assert run.data["visits"]["check"] == 3
  end

  test "reads the run's data: a false answer the first time takes the next pipe at once", ctx do
    run = run!(ctx, draft("steps.check.output.holds == false"))

    assert run.current_step_id == "ask"
    assert run.data["visits"]["check"] == 1
  end

  test "the loop's cap still stops an expression that always says true", ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_loop, :exhausted]])
    run = run!(ctx, draft("true", 2))

    assert run.current_step_id == "ask"

    assert run.data["visits"]["check"] == 2,
           "a cap of 2 runs its group twice, the first run counted"

    run_id = run.id

    assert_received {[:mishka_cms, :automation_loop, :exhausted], ^ref, _,
                     %{run_id: ^run_id, to: "check", exhausted_to: "ask"}}
  end

  test "a cap that fails the run fails it, whatever the expression says", ctx do
    run = run!(ctx, draft("true", 2, "fail"))

    assert run.state == :failed
    assert run.error =~ "limit"
  end

  test "a Lua loop with no next pipe ends its path at its cap, as a false answer does", ctx do
    draft =
      draft("true", 2)
      |> Map.update!("groups", &Enum.take(&1, 1))
      |> Map.update!("steps", &Enum.take(&1, 1))
      |> Map.update!("pipes", &Enum.take(&1, 1))

    run = run!(ctx, draft)

    assert run.state == :succeeded
    assert run.data["visits"]["check"] == 2
  end

  test "an expression that calls what the sandbox refuses fails the run with a short sentence",
       ctx do
    run = run!(ctx, draft("os.execute('ls') == nil"))

    assert run.state == :failed
    assert run.error =~ "The Lua expression calls os.execute, which it may not call"
  end

  test "compiles to the pipe's condition step holding the expression" do
    assert {:ok, compiled} = Draft.compile(draft("round < 2"))
    step = Enum.find(compiled["steps"] || compiled.steps, &(field(&1, :id) == "pipe__1"))

    assert field(step, :type) == "condition"
    assert field(step, :settings) == %{"script" => "round < 2"}
  end

  test "a Lua loop's expression, and a Choose a path step's, are Lua only a script writer writes" do
    draft = %{
      "steps" => [
        %{"id" => "c", "type" => "condition", "settings" => %{"script" => "round < 1"}},
        %{"id" => "r", "type" => "condition", "settings" => %{"rules" => []}}
      ],
      "pipes" => [
        %{"from" => "a", "to" => "b"},
        %{"from" => "b", "to" => "a", "script" => "true", "max_visits" => 2}
      ]
    }

    assert ScriptWriter.scripts(draft) == %{
             {:step, "c"} => "round < 1",
             {:pipe, "b>a"} => ["true"]
           }
  end

  test "a second Lua loop between the same groups is a write, whichever order the pipes are in" do
    held = %{"from" => "b", "to" => "a", "script" => "true", "max_visits" => 2}
    added = %{held | "script" => "os.time() > 0"}
    before = ScriptWriter.scripts(%{"pipes" => [held]})

    assert ScriptWriter.written?(ScriptWriter.scripts(%{"pipes" => [added, held]}), before)
    assert ScriptWriter.written?(ScriptWriter.scripts(%{"pipes" => [held, added]}), before)
    assert ScriptWriter.written?(ScriptWriter.scripts(%{"pipes" => [held, held]}), before)

    both = ScriptWriter.scripts(%{"pipes" => [held, added]})
    refute ScriptWriter.written?(ScriptWriter.scripts(%{"pipes" => [added, held]}), both)
    refute ScriptWriter.written?(ScriptWriter.scripts(%{"pipes" => [added]}), both)
    refute ScriptWriter.written?(%{}, both)
  end

  test "the help of a Lua loop's expression lists what it reads, and nothing to call" do
    entries = MishkaAutomation.Script.Help.entries(:loop, nil)

    assert Enum.map(entries, & &1.name) == ~w(round input steps trigger)
    assert Enum.all?(entries, &is_binary(&1.summary))
    assert MishkaAutomation.Script.Help.callable(:loop, nil) == []
  end

  defp field(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))
end
