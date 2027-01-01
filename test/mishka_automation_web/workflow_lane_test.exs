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
    %{"id" => "post", "type" => "condition", "name" => "Post", "retry" => %{"max_attempts" => 3}}
  ]

  defp step_run(step_id, state, extra \\ %{}) do
    Map.merge(
      %{
        step_id: step_id,
        type: Enum.find_value(@steps, &(&1["id"] == step_id && &1["type"])),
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

  defp lane(run_state, step_runs, waits \\ [], at \\ nil) do
    %{
      shown_state: :running,
      live_version: %{definition: %{"steps" => @steps}},
      latest_run: %{state: run_state, step_runs: step_runs, waits: waits, current_step_id: at}
    }
    |> Page.lane()
    |> Map.new(&{&1.id, &1})
  end

  test "the check of a loop is in the lane and is no step of the count" do
    steps =
      List.insert_at(@steps, 1, %{"id" => "pipe__1", "type" => "condition", "name" => "Again"})

    lane =
      Page.lane(%{
        shown_state: :draft,
        live_version: %{definition: %{"steps" => steps}},
        latest_run: nil
      })

    assert Enum.map(lane, &{&1.id, &1.number}) ==
             [{"read", 1}, {"pipe__1", nil}, {"each", 2}, {"wait", 3}, {"post", 4}]

    assert Page.step_count(lane) == 4
  end

  test "a step that waits says for what: its time, a person, a budget" do
    runs = [step_run("read", :succeeded), step_run("wait", :waiting)]

    for {wait, words} <- [
          {%{kind: :timer, purpose: :delay}, "Waits for its time"},
          {%{kind: :timer, purpose: :budget}, "Waits for room in a budget"},
          {%{kind: :decision, purpose: nil}, "Waits for a person"}
        ] do
      lane = lane(:waiting, runs, [Map.put(wait, :step_id, "wait")], "wait")
      assert lane["wait"].state == :wait
      assert Page.lane_word(lane["wait"]) == words
      assert lane["post"].state == :todo
    end
  end

  test "a failed try with another one to come waits for it, and has failed once none is" do
    runs = [step_run("post", :failed, %{attempt: 2, error: "503"})]
    pause = %{kind: :timer, purpose: :retry, step_id: "post"}

    waits = lane(:waiting, runs, [pause], "post")["post"]
    assert waits.state == :wait
    assert unmarked(Page.lane_word(waits)) == "Waiting for try 3 of 3"

    failed = lane(:failed, runs, [], "post")["post"]
    assert failed.state == :fail
    assert Page.lane_word(failed) == "Failed here"
  end

  test "a step shows its newest round and try, and a group its branches" do
    lane =
      lane(:succeeded, [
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
    lane = lane(:cancelled, [step_run("read", :kept), step_run("each", :cancelled)])

    assert lane["read"].state == :kept
    assert lane["each"].state == :stopped
    assert Page.lane_word(:kept) == "Kept from before"
    assert Page.lane_word(:stopped) == "Stopped here"
  end
end
