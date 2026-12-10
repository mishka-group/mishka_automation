# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.LogTest do
  @moduledoc """
  "Write to the log" (`flow.log`, #14): a step writes one line at its level in its step's log and
  the run's journal, its text filled from the run, and hands on what it was given; it writes in a
  sandbox run too, since it changes nothing outside the run.
  """
  # The job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Plugins, Run, RunEvent}
  alias MishkaAutomation.StepType.Log
  alias MishkaAutomation.Test.StepTypeCase

  setup :automation_site

  defp log_step(id, level, message),
    do: %{
      "id" => id,
      "group" => "g",
      "type" => "flow.log",
      "name" => "Note #{id}",
      "settings" => %{"level" => level, "message" => message}
    }

  defp run!(ctx, steps, attrs) do
    draft = %{
      "meta" => %{"name" => "Logs"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => steps
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(Map.put(attrs, :workflow_id, workflow.id), opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp journal(ctx, run) do
    RunEvent
    |> Ash.Query.for_read(:journal, %{run_id: run.id}, opts(ctx))
    |> Ash.read!()
  end

  test "is a core step type of the Logic shelf, with no effect" do
    assert {:ok, Log} = Plugins.fetch(:step_types, "flow.log")
    assert %{kind: :auto, effect: :none, outcomes: ["ok"]} = Plugins.values(Log)
  end

  test "settings take a level among debug, info, warn and error, info when none, and a text" do
    assert {:ok, %{level: "info", message: "Hi"}} = Log.Settings.builder(%{"message" => " Hi "})
    assert {:ok, %{level: "warn"}} = Log.Settings.builder(%{"level" => "WARN", "message" => "x"})
    assert {:error, _} = Log.Settings.builder(%{"level" => "loud", "message" => "x"})
    assert {:error, _} = Log.Settings.builder(%{"level" => "info"})
    assert {:error, _} = Log.Settings.builder(%{"message" => String.duplicate("a", 1901)})
  end

  test "run/2 fills the text from the run, asks for its line and hands on the run's input" do
    {:ok, settings} =
      Log.Settings.builder(%{
        "level" => "warn",
        "message" => "Order {{input.order}} got {{steps.fetch.output.status}}"
      })

    data = %{
      "input" => %{"order" => 42},
      "steps" => %{"fetch" => %{"output" => %{"status" => 503}}}
    }

    assert {:ok, %{outcome: "ok", output: output, log: [line]}} =
             Log.run(%{settings: settings, input: data}, StepTypeCase.context())

    assert line == %{level: "warn", message: "Order 42 got 503"}

    assert output == %{
             "level" => "warn",
             "message" => "Order 42 got 503",
             "input" => %{"order" => 42}
           }
  end

  test "a run writes the line at its level in the step's log and the run's journal", ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_journal, :written]])

    run =
      run!(
        ctx,
        [
          log_step("first", "info", "Order {{input.order}} came in"),
          log_step("second", "error", "Order {{input.order}} has no address")
        ],
        %{input: %{"order" => 7}}
      )

    assert run.state == :succeeded
    assert run.data["steps"]["second"]["output"]["input"] == %{"order" => 7}

    lines = Enum.filter(journal(ctx, run), &String.starts_with?(&1.kind, "log_"))

    assert [
             %{kind: "log_info", message: "Note first: Order 7 came in"},
             %{kind: "log_error", message: "Note second: Order 7 has no address"} = error
           ] = lines

    assert error.step_run_id
    assert error.meta["level"] == "error"
    assert MishkaAutomation.Run.Log.level_of(error.kind) == :error

    assert_received {[:mishka_cms, :automation_journal, :written], ^ref, %{count: 1},
                     %{kind: "log_error"}}
  end

  test "in the sandbox it writes its line for real: it changes nothing outside the run", ctx do
    run = run!(ctx, [log_step("note", "debug", "Tried")], %{sandbox: true})

    assert run.state == :succeeded

    assert [%{kind: "log_debug", message: "Note note: Tried"}] =
             Enum.filter(journal(ctx, run), &String.starts_with?(&1.kind, "log_"))

    [step_run] = step_runs(run, opts(ctx))
    refute step_run.recorded
  end
end
