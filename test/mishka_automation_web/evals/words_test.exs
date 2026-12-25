# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.WordsTest do
  @moduledoc """
  What the Evals page says of a suite and of a run (`MishkaAutomationWeb.Evals.Words`, #329): a
  share always with its counts, and green only for what was checked and stands at its bar.
  """

  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomationWeb.Evals.Words

  doctest Words, only: [floored: 2, passed: 1]

  @run %{
    state: :done,
    cases: 40,
    no_result: 0,
    passing: 37,
    worse: 0,
    bar: 90,
    under_bar: false,
    passed: true
  }

  defp row(run, suite \\ %{}) do
    %{unready: nil, cases_count: 40, last_run: run && Map.merge(@run, run)}
    |> Map.merge(suite)
    |> Words.passing()
    |> then(&{unmarked(&1.share), unmarked(&1.line), &1.tone})
  end

  test "a share leads its line with the counts it stands on" do
    assert row(%{}) == {"92%", "37 of 40, steady", :ok}
    assert row(%{worse: 2}) == {"92%", "37 of 40, 2 got worse", :warn}
    assert row(%{passing: 39, cases: 42, no_result: 2}) == {"97%", "39 of 40, steady", :ok}

    assert row(%{no_result: 5, passing: 30, passed: nil}) ==
             {"85%", "30 of 35, 5 gave no result", :warn}
  end

  test "under its bar it says the bar, or that so few examples prove nothing" do
    assert row(%{passing: 20, under_bar: true, passed: false}) ==
             {"50%", "20 of 40, needs 90%", :warn}

    assert row(%{passing: 35, under_bar: true, passed: false}) ==
             {"87%", "35 of 40, not proven", :warn}
  end

  test "what was not checked has no share and is never green" do
    for {run, suite, words} <- [
          {%{}, %{unready: %{why: "no model"}}, {"Not checked", "no model", :mute}},
          {%{}, %{unready: %{gone?: true, why: "x"}}, {"n/a", "not installed", :mute}},
          {nil, %{cases_count: 0}, {"n/a", "no example yet", :mute}},
          {nil, %{cases_count: 0, unready: %{why: "no model"}}, {"n/a", "no example yet", :mute}},
          {nil, %{}, {"not run", "run it once", :mute}},
          {%{no_result: 40, passing: 0}, %{}, {"No result", "run it again", :mute}}
        ] do
      assert row(run, suite) == words
    end
  end

  test "a run at its bar is green only when nothing got worse" do
    assert Words.tone(@run) == :ok
    assert Words.tone(%{@run | worse: 1}) == :warn
    assert unmarked(Words.pill(@run).label) == "Passed"
    assert unmarked(Words.pill(%{@run | worse: 1}).label) == "37 of 40"
  end
end
