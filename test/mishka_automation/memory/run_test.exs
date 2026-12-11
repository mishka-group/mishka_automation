# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.RunTest do
  @moduledoc """
  The memory walker (#142, `MishkaAutomation.Memory.Run`) keeps the durable walker's rules it can:
  an edge per outcome, a failed step tried again at once at most twice (never one whose repeat is
  unsafe, never after a final failure), the `error` edge, a loop's cap with its three ways out,
  rounds, short waits, and the run's deadline and step budget.
  """
  # The step types plugged in are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

  alias MishkaAutomation.Memory.Run

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MemorySteps)
  end

  defp walk(plan, input, opts \\ []),
    do: Run.walk(plan, Map.put(input, "pid", self()), ctx(plan, opts))

  defp tries(id) do
    receive do
      {:tried, ^id, visit, key} -> {visit, key}
    after
      0 -> nil
    end
  end

  test "a choice follows the edge of its outcome and the last step's output is the answer" do
    plan =
      plan!(
        [
          %{
            "id" => "known",
            "type" => "condition",
            "settings" => %{
              "match" => "all",
              "rules" => [%{"path" => "input.currency", "op" => "eq", "value" => "EUR"}]
            }
          },
          %{"id" => "yes", "type" => "flow.log", "settings" => %{"message" => "known"}},
          %{"id" => "no", "type" => "flow.log", "settings" => %{"message" => "unknown"}}
        ],
        [
          %{"from" => "known", "to" => "yes", "on" => "true"},
          %{"from" => "known", "to" => "no", "on" => "false"}
        ]
      )

    assert {:ok, %{output: %{"message" => "known"}, step: "yes", steps: 2}} =
             walk(plan, %{"currency" => "EUR"})

    assert {:ok, %{output: %{"message" => "unknown"}, step: "no"}} =
             walk(plan, %{"currency" => "JPY"})
  end

  test "a step's key is the run's key, its id and its visit" do
    plan = plan!([%{"id" => "a", "type" => "test.memory_tries"}])

    assert {:ok, %{output: %{"visit" => 1}}} = walk(plan, %{}, key: "evt-9")
    assert {1, "evt-9:a:1"} = tries("a")
  end

  test "a failure another try may fix is tried again at once, twice in all, then takes the error edge" do
    plan =
      plan!(
        [
          %{"id" => "a", "type" => "test.memory_tries"},
          %{
            "id" => "caught",
            "type" => "flow.log",
            "settings" => %{"message" => "{{steps.a.output.error}}"}
          }
        ],
        [%{"from" => "a", "to" => "caught", "on" => "error"}]
      )

    assert {:ok, %{output: %{"message" => "Try again."}, step: "caught"}} =
             walk(plan, %{"answer" => "again"})

    assert {1, _first} = tries("a")
    assert {1, _again} = tries("a")
    refute tries("a")
  end

  test "a final failure, or a failed step whose repeat is unsafe, is not tried again" do
    final = plan!([%{"id" => "a", "type" => "test.memory_tries"}])

    assert {:failed, %{error: "It will not work.", step: "a"}} =
             walk(final, %{"answer" => "final"})

    assert tries("a")
    refute tries("a")

    unsafe = plan!([%{"id" => "u", "type" => "test.memory_unsafe"}])
    assert {:failed, %{error: "Try again.", step: "u"}} = walk(unsafe, %{"answer" => "again"})
    assert tries("u")
    refute tries("u")
  end

  test "a loop goes round its cap, then out by its exhausted way, its end, or a failure" do
    steps = [
      %{"id" => "a", "type" => "test.memory_tries", "keep_rounds" => true},
      %{"id" => "out", "type" => "flow.log", "settings" => %{"message" => "out"}}
    ]

    loop = %{"from" => "a", "to" => "a", "on" => "ok", "max_visits" => 2}

    exhausted = plan!(steps, [Map.put(loop, "exhausted_to", "out")])
    assert {:ok, %{step: "out", steps: 4}} = walk(exhausted, %{})
    assert {1, _key} = tries("a")
    assert {2, _key} = tries("a")
    assert {3, "run-1:a:3"} = tries("a")

    ends = plan!(Enum.take(steps, 1), [Map.put(loop, "ends_at_cap", true)])
    assert {:ok, %{step: "a", output: %{"visit" => 3}}} = walk(ends, %{})

    fails = plan!(Enum.take(steps, 1), [loop])
    assert {:failed, %{error: "The loop from a to a reached its limit."}} = walk(fails, %{})
  end

  test "a step that keeps its rounds keeps each, and a later step reads them" do
    plan =
      plan!(
        [
          %{"id" => "a", "type" => "test.memory_tries", "keep_rounds" => true},
          %{
            "id" => "count",
            "type" => "script.lua",
            "settings" => %{"code" => "return #input().steps.a.rounds"}
          }
        ],
        [
          %{
            "from" => "a",
            "to" => "a",
            "on" => "ok",
            "max_visits" => 1,
            "exhausted_to" => "count"
          }
        ]
      )

    assert {:ok, %{output: output, step: "count"}} = Run.walk(plan, %{}, ctx(plan))
    assert output["result"] == 2
  end

  test "a short wait sleeps in the task and the step is called again; a wait for a person fails" do
    plan = plan!([%{"id" => "a", "type" => "test.memory_tries"}])

    assert {:ok, %{output: %{"visit" => 1}}} = walk(plan, %{"answer" => "nap"})
    assert {1, _first} = tries("a")
    assert {1, _again} = tries("a")

    assert {:failed, %{error: "The step waits for a person, which a memory run cannot."}} =
             walk(plan, %{"answer" => "ask"})
  end

  test "past its deadline the run ends as a timeout, past its steps as over budget" do
    plan = plan!([%{"id" => "a", "type" => "test.memory_tries"}])
    assert {:timeout, %{step: "a"}} = walk(plan, %{}, ms: -1)
    refute tries("a")

    looped =
      plan!(
        [%{"id" => "a", "type" => "test.memory_tries"}],
        [%{"from" => "a", "to" => "a", "on" => "ok", "max_visits" => 5}],
        limits: %{"max_steps" => 3}
      )

    assert {:over_budget, %{step: "a"}} = walk(looped, %{})
  end
end
