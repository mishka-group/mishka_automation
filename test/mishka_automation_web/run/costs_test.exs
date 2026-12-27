# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.CostsTest do
  @moduledoc """
  How a cost is said (#266): the words of `MishkaAutomationWeb.Run.Costs` (a cost that is not
  known is never "free") and of an AI step's calls (`MishkaAutomationWeb.AI.Run.Calls`).
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  alias MishkaAutomationWeb.AI.Run.Calls
  alias MishkaAutomationWeb.Run.Costs

  doctest MishkaAutomationWeb.Run.Costs

  defp spent(cost, unpriced \\ 0), do: %{cost: Decimal.new(cost), unpriced_calls: unpriced}

  test "an unknown price is said, never shown as nothing" do
    assert Costs.text(spent("0")) == "$0.00"
    assert unmarked(Costs.text(spent("0", 1))) == "no price"
    assert Costs.text(spent("0.034", 1), 3) == "$0.034+"
    assert Costs.text(spent("0.00001"), 3) == "<$0.001"
    assert Costs.title(spent("1")) == nil
    assert unmarked(Costs.title(spent("1", 2))) =~ "2 calls"
    assert unmarked(Costs.cost_words(spent("0.034"))) == "cost $0.034"
    assert unmarked(Costs.cost_words(spent("0", 1))) == "its cost is not known"
  end

  test "a workflow's run costs the average of its finished runs, n/a before one" do
    assert Costs.a_run(%{"runs" => 3, "spent" => "0.30", "unpriced" => 1}) == "$0.10+"
    assert unmarked(Costs.a_run(%{"runs" => 0, "spent" => "0", "unpriced" => 0})) == "n/a"
    assert unmarked(Costs.a_run(nil)) == "n/a"
    assert Costs.a_run_title(%{"runs" => 1, "spent" => "0", "unpriced" => 0}) == nil
  end

  test "the budget's bar says where the run stops, while it goes on and once it ended" do
    budget = %{
      scope: :site,
      period: :month,
      cap: Decimal.new(40),
      left: Decimal.new("0.4"),
      stops_at: Decimal.new("0.5")
    }

    run = Map.merge(spent("0.1"), %{state: :running})

    assert %{pct: 20.0} = bar = Costs.bar(run, budget)
    assert unmarked(bar.spent) == "$0.100 spent"
    assert unmarked(bar.limit) == "stops at $0.50"

    assert Costs.bar(%{run | state: :succeeded}, budget) == bar
    assert unmarked(Costs.bar(run, nil).limit) == "no limit set"
  end

  test "a run with nothing left of its budget says so, and one stopped below a cent says where" do
    budget = %{scope: :site, period: :month, cap: Decimal.new(40), left: Decimal.new(0)}
    limit = &unmarked(Costs.bar(spent(&1), Map.put(budget, :stops_at, Decimal.new(&2))).limit)

    assert limit.("0", "0") == "no room left"
    assert limit.("0.5", "0.5") == "no room left"
    assert limit.("0", "0.004") == "stops at $0.004"
  end

  test "a step's chip says no cost yet, nothing for a skipped step, else what its tries cost" do
    tries = [spent("0.01"), spent("0.02")]

    assert unmarked(Costs.chip(%{state: :todo, attempts: []})) == "no cost yet"
    assert Costs.chip(%{state: :skipped, attempts: []}) == "$0.000"
    assert Costs.chip(%{state: :done, attempts: tries}) == "$0.030"
    assert Costs.chip(%{state: :done, attempts: []}) == nil
  end

  test "a step that goes on and spent nothing yet says no cost yet, not $0.000" do
    for state <- [:run, :wait] do
      assert unmarked(Costs.chip(%{state: state, attempts: [spent("0")]})) == "no cost yet"
      assert Costs.chip(%{state: state, attempts: [spent("0.01")]}) == "$0.010"
      assert unmarked(Costs.chip(%{state: state, attempts: [spent("0", 1)]})) == "no price"
    end

    assert Costs.chip(%{state: :done, attempts: [spent("0")]}) == "$0.000"
  end

  defp tile(step, sums, run, key) do
    counted = %{model_calls: 0, tool_calls: 0, tokens_in: 0, tokens_out: 0, cache_read: 0}
    tile = counted |> Map.merge(sums) |> Costs.tiles(step, run) |> Enum.find(&(&1.key == key))
    {unmarked(tile.value), unmarked(tile.note)}
  end

  test "the Cost tile says of what, and that the model has no known price" do
    step = %{state: :done, attempts: []}

    called = &Map.put(spent(&1, &2), :model_calls, 1)

    assert tile(step, called.("0.02", 0), spent("0.05"), "cost") ==
             {"$0.020", "of $0.050 for the run"}

    assert tile(step, called.("0", 1), spent("0", 1), "cost") ==
             {"no price", "its model has no known price"}

    assert tile(step, called.("0", 0), spent("0", 1), "cost") ==
             {"$0.000", "another step's model has no known price"}
  end

  test "the Cost tile of a step that made no model call says so, whatever the run's price" do
    step = %{state: :done, attempts: []}

    for run <- [spent("0"), spent("0.05"), spent("0", 1)] do
      assert tile(step, spent("0"), run, "cost") == {"$0.000", "no model was called"}
    end

    assert tile(%{step | state: :run}, spent("0"), spent("0", 1), "cost") ==
             {"no cost yet", "no model was called yet"}
  end

  test "a try that waited and went on is one try; a retry is another" do
    row = &%{key: &1, attempt: &2, tool: nil}

    assert tile(
             %{state: :done, attempts: [row.("k", 1), row.("k", 1)]},
             spent("0"),
             spent("0"),
             "tries"
           ) ==
             {"1", "no retry"}

    assert tile(
             %{state: :done, attempts: [row.("k", 1), row.("k", 1), row.("k", 2)]},
             spent("0"),
             spent("0"),
             "tries"
           ) == {"2", "1 retry"}
  end

  defp call(attrs),
    do:
      Map.merge(
        %{
          id: "id",
          key: "run:g1:item:step:1:1:0:0",
          job: nil,
          turn: 0,
          model: "m",
          tokens_in: 10,
          tokens_out: 2,
          cache_read: 0,
          cache_write: 0,
          cost: Decimal.new("0.001"),
          cost_from: :price_list,
          fell_back: false,
          refused: false
        },
        attrs
      )

  test "a call is named by what it was for, with its round, its try and its marks" do
    calls = [
      call(%{job: "writing", model: "a"}),
      call(%{job: nil, model: "b", key: "run:step:2:3:1:0", refused: true}),
      call(%{job: "judge", fell_back: true})
    ]

    output = %{"candidates" => [%{"model" => "a", "letter" => "B"}]}
    [first, second, judge] = Calls.rows(calls, "ai.compare", output)

    assert unmarked(first.name) == "Candidate: Writing"
    assert Enum.map(first.chips, &unmarked/1) == ["Answer B"]
    assert unmarked(second.name) == "Candidate"
    assert Enum.map(second.chips, &unmarked/1) == ["round 2", "try 3", "refused"]
    assert unmarked(judge.name) == "Judge"
    assert Enum.map(judge.chips, &unmarked/1) == ["fallback model"]

    assert [%{name: turn}] = Calls.rows([call(%{turn: 4})], "ai.agent", %{})
    assert unmarked(turn) == "Turn 4"
    assert [_first, %{name: name}] = Calls.rows([call(%{}), call(%{})], "ai.generate", %{})
    assert unmarked(name) == "Call 2"
  end

  test "a try that broke off and an attempt that was declined stay in their turn" do
    calls = [
      call(%{turn: 2, key: "run:step:1:1:2:0:try:1"}),
      call(%{turn: 2, key: "run:step:1:1:2:0:declined", refused: true}),
      call(%{turn: 2, key: "run:step:1:1:2:0"})
    ]

    assert [["broke off"], ["refused"], []] =
             for(row <- Calls.rows(calls, "ai.agent", %{}), do: Enum.map(row.chips, &unmarked/1))
  end

  test "why a step made no call: held, in the sandbox, or not yet" do
    none = %{model_calls: 0}

    assert %{key: "held", text: held} =
             Calls.none(none, %{step_run: %{error: "Held: the site spent its cap."}})

    assert unmarked(held) =~ "the site spent its cap."

    assert %{key: "held", text: stopped} =
             Calls.none(none, %{step_run: %{error: "Stopped: one run may spend $1."}})

    assert unmarked(stopped) =~ "one run may spend $1."

    # A row that keeps what stopped its call says so in any language.
    kept = %{error: "Angehalten: das Budget ist verbraucht.", call_stopped_by: %{"id" => "b"}}
    assert %{key: "held", text: text} = Calls.none(none, %{step_run: kept})
    assert unmarked(text) =~ "cost nothing. Angehalten: das Budget ist verbraucht."
    assert %{key: "sandbox"} = Calls.none(none, %{step_run: %{error: nil, recorded: true}})
    assert %{key: "none"} = Calls.none(none, %{step_run: nil})
    assert Calls.none(%{model_calls: 1}, %{step_run: nil}) == nil
  end

  test "each reason a run left its job's model is said once, or how many calls did" do
    said = "The cheaper model was used: the site's budget is at 85%."
    step = &%{output: %{"fell_back" => &1}}

    run = %{
      fell_back_calls: 3,
      step_runs: [
        step.(%{"from" => "big", "why" => "budget", "said" => said}),
        step.(%{"from" => "big", "why" => "budget", "said" => said}),
        step.(%{"from" => "big", "why" => "refusal", "said" => nil}),
        %{output: nil}
      ]
    }

    assert [^said, refused] = Calls.reasons(run)
    assert unmarked(refused) == "The fallback model was used: big refused the request."
    assert [counted] = Calls.reasons(%{run | step_runs: []})
    assert unmarked(counted) == "The fallback model answered 3 calls."
    assert Calls.reasons(%{run | fell_back_calls: 0}) == []
  end
end
