# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowLaneTest do
  @moduledoc """
  The lane of One workflow (#56) from its newest run's step records: what each step shows and
  how often it ran.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomationWeb.Workflow.Page

  @steps [
    %{"id" => "read", "type" => "condition", "name" => "Read"},
    %{"id" => "each", "type" => "condition", "name" => "Each comment"},
    %{"id" => "wait", "type" => "delay", "name" => "Wait"},
    %{"id" => "post", "type" => "condition", "name" => "Post"}
  ]

  defp step_run(step_id, state, extra \\ %{}) do
    Map.merge(
      %{
        step_id: step_id,
        state: state,
        visit: 1,
        attempt: 1,
        branches_total: 0,
        branches_ok: 0,
        branches_failed: 0,
        error: nil,
        output: nil
      },
      extra
    )
  end

  defp lane(run_state, step_runs) do
    %{
      shown_state: :running,
      live_version: %{definition: %{"steps" => @steps}},
      latest_run: %{shown_state: run_state, step_runs: step_runs}
    }
    |> Page.lane()
    |> Map.new(&{&1.id, &1})
  end

  test "a step waiting for its time runs, one waiting for a person waits" do
    runs = [step_run("read", :succeeded), step_run("wait", :waiting)]

    assert lane(:timer, runs)["wait"].state == :run
    assert lane(:wait, runs)["wait"].state == :wait
    assert lane(:timer, runs)["post"].state == :todo
  end

  test "a step shows its newest round and try, and a group its branches" do
    lane =
      lane(:ok, [
        step_run("read", :succeeded),
        step_run("each", :succeeded, %{branches_total: 3, branches_ok: 2, branches_failed: 1}),
        step_run("post", :succeeded),
        step_run("post", :failed, %{visit: 2}),
        step_run("post", :succeeded, %{visit: 2, attempt: 2})
      ])

    assert %{state: :done, round: nil, try: nil, branches: nil} = lane["read"]
    assert unmarked(lane["each"].branches) == "3 of 3 branches"
    assert %{state: :done, round: 2, try: 2} = lane["post"]
  end

  test "a kept step and a stopped one say so" do
    lane = lane(:stopped, [step_run("read", :kept), step_run("each", :cancelled)])

    assert lane["read"].state == :kept
    assert lane["each"].state == :stopped
    assert Page.lane_word(:kept) == "Kept from before"
    assert Page.lane_word(:stopped) == "Stopped here"
  end
end
