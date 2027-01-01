# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.JobLimitsTest do
  # The app config and a global event are changed.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Limits
  alias MishkaAutomation.Test.Work

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    Work.reset()
    before = Application.get_env(:mishka_automation, :engine, [])
    on_exit(fn -> Application.put_env(:mishka_automation, :engine, before) end)
  end

  setup :automation_site

  defp work(id, group),
    do: %{"id" => id, "type" => "test.work", "name" => id, "group" => group}

  defp run!(ctx, groups, steps, input \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Jobs"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" => steps
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "a job past its slice stops before the next step, and its successor goes on from there",
       ctx do
    Application.put_env(:mishka_automation, :engine, slice_seconds: 0)

    ref =
      watch_telemetry([[:mishka_cms, :automation_walk, :yielded]])

    run =
      run!(ctx, [%{"key" => "main", "name" => "Main"}], [
        work("one", "main"),
        work("two", "main"),
        work("three", "main")
      ])

    assert run.state == :succeeded
    assert run.steps_done == 3
    assert Enum.all?(Work.effects(), fn {_key, calls} -> calls == 1 end)
    run_id = run.id

    assert_received {[:mishka_cms, :automation_walk, :yielded], ^ref, _,
                     %{run_id: ^run_id, step_id: "two", branch_id: nil}}

    assert_received {[:mishka_cms, :automation_walk, :yielded], ^ref, _,
                     %{run_id: ^run_id, step_id: "three"}}
  end

  test "a branch's job yields the same way", ctx do
    Application.put_env(:mishka_automation, :engine, slice_seconds: 0)

    ref =
      watch_telemetry([[:mishka_cms, :automation_walk, :yielded]])

    each = %{
      "key" => "each",
      "name" => "Each",
      "mode" => "for_each",
      "rules" => %{"items" => "input.items"}
    }

    run = run!(ctx, [each], [work("get", "each"), work("save", "each")], %{"items" => [1]})
    assert run.state == :succeeded
    assert Work.effects() |> Map.values() |> Enum.sum() == 2

    [%{id: branch_id}] =
      ctx |> opts() |> MishkaAutomation.list_branches!() |> Enum.filter(&(&1.run_id == run.id))

    assert_received {[:mishka_cms, :automation_walk, :yielded], ^ref, _,
                     %{step_id: "save", branch_id: ^branch_id}}
  end

  test "one attempt of a step is held to attempt_max, and no limit means attempt_max" do
    assert Limits.attempt_ms(%{"timeout_seconds" => 86_400}, %{}) == :timer.seconds(1200)
    assert Limits.attempt_ms(%{"timeout_seconds" => 0}, %{}) == :timer.seconds(1200)

    assert Limits.attempt_ms(%{"timeout_seconds" => nil}, %{step_seconds: 30}) ==
             :timer.seconds(30)
  end

  test "times that would let a job outlive Lifeline are refused, loudly" do
    ref =
      watch_telemetry([
        [:mishka_cms, :automation_engine, :unsafe_limits]
      ])

    assert Limits.check() == :ok
    Application.put_env(:mishka_automation, :engine, job_timeout_seconds: 1790)
    assert {:error, reason} = Limits.check()
    assert reason =~ "rescue_after"

    assert_received {[:mishka_cms, :automation_engine, :unsafe_limits], ^ref, _,
                     %{reason: ^reason}}

    assert_raise ArgumentError, ~r/refuses/, fn -> MishkaAutomation.Engine.Advance.safe!() end
  end
end
