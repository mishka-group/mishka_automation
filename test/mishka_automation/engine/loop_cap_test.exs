# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LoopCapTest do
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Workflow.Draft

  setup :automation_site

  # "check" always holds, so its loop pipe sends the run back to it until the cap is used up
  defp draft(at_cap) do
    %{
      "meta" => %{"name" => "Loops"},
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
          "max_visits" => 2,
          "at_cap" => at_cap,
          "condition" => %{
            "value" => "steps.check.output.holds",
            "is" => "eq",
            "compared_with" => "true"
          }
        },
        %{"from" => "check", "to" => "ask", "on" => "true"}
      ]
    }
  end

  # the loop is the group's only pipe, and nothing follows its group
  defp last(draft) do
    draft
    |> Map.update!("groups", &Enum.take(&1, 1))
    |> Map.update!("steps", &Enum.take(&1, 1))
    |> Map.update!("pipes", &Enum.take(&1, 1))
  end

  defp plain(draft) do
    Map.update!(last(draft), "pipes", fn [loop] -> [Map.delete(loop, "condition")] end)
  end

  defp run!(ctx, draft) do
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Oban.drain_queue(queue: :automation, with_recursion: true)
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "a cap of 2 runs the check twice, the first run counted, then a person is asked", ctx do
    ref =
      watch_telemetry([[:mishka_cms, :automation_loop, :exhausted]])

    run = run!(ctx, draft("pipe"))

    assert run.state == :waiting
    assert run.current_step_id == "ask"
    assert run.data["visits"]["check"] == 2
    run_id = run.id

    assert_received {[:mishka_cms, :automation_loop, :exhausted], ^ref, _,
                     %{run_id: ^run_id, from: "pipe__1", to: "check", exhausted_to: "ask"}}
  end

  test "a loop whose cap fails the run fails it at its cap", ctx do
    run = run!(ctx, draft("fail"))
    assert run.state == :failed
    assert run.error =~ "limit"
  end

  test "a loop with no next pipe ends its path at its cap, as a false answer does", ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_loop, :exhausted]])
    run = run!(ctx, last(draft("pipe")))

    assert run.state == :succeeded
    assert run.data["visits"]["check"] == 2
    run_id = run.id

    assert_received {[:mishka_cms, :automation_loop, :exhausted], ^ref, _,
                     %{run_id: ^run_id, from: "pipe__1", to: "check", exhausted_to: nil}}
  end

  test "a loop with no next pipe whose cap fails the run still fails it", ctx do
    run = run!(ctx, last(draft("fail")))

    assert run.state == :failed
    assert run.error =~ "limit"
  end

  test "the limit's sentence names the pipe and the step, not their ids", ctx do
    run = run!(ctx, draft("fail"))
    assert run.error =~ "from Pipe 1 (loop back to Check) to Check"
    refute run.error =~ "pipe__1"

    named = put_in(draft("fail"), ["pipes", Access.at(0), "label"], "Again")
    run = run!(ctx, named)
    assert run.error =~ "from Again (loop back to Check) to Check"
  end

  test "a loop with no condition ends its path at its cap when its cap takes the next pipe",
       ctx do
    run = run!(ctx, plain(draft("pipe")))

    assert run.state == :succeeded
    assert run.data["visits"]["check"] == 2
  end

  test "a loop with no condition whose cap fails the run fails it", ctx do
    run = run!(ctx, plain(draft("fail")))

    assert run.state == :failed
    assert run.error =~ "limit"
  end

  test "a loop above the app's ceiling is refused on its pipe" do
    draft = put_in(draft("pipe"), ["pipes", Access.at(0), "max_visits"], 9)
    assert {:error, [%{pipe: 1} = error]} = Draft.compile(draft)
    assert error.message =~ "5"
  end
end
