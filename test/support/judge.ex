# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Judge do
  @moduledoc """
  A judge with a record (#333), for the tests that need one: `record!/4` keeps a done run of "Checks and
  judges" in which the site's judge read marked answers against one rule.
  """

  alias MishkaAutomation.AI.Judge.Rule
  alias MishkaAutomation.{EvalResult, EvalRun, Evals}
  alias MishkaAutomation.Evals.{Judged, Record}

  @said %{
    "good" => {"It greets the reader.", "It is cold."},
    "not_good" => {"Rude to the reader.", "It is kind enough."}
  }

  @doc """
  The record of the judge of `site_id` on `rule`: `{accepted, good}` and `{caught, bad}`. A seed: such a
  run asks a model once for each answer. Answers the version of that reading.
  """
  @spec record!(String.t(), String.t(), tuple(), tuple()) :: String.t()
  def record!(site_id, rule, {accepted, good}, {caught, bad}) do
    {:ok, suite} = Evals.suite(Record.subject(), site_id)
    %{prepared: %{judge: {:ok, judge}}} = Judged.judge(site_id)
    version = Rule.version(judge, rule)

    run =
      Ash.Seed.seed!(EvalRun, %{
        site_id: site_id,
        suite_id: suite.id,
        why: "hand",
        state: :done,
        tries: 1,
        bar: 95,
        finished_at: DateTime.utc_now()
      })

    verdicts =
      for {person, right, of} <- [{"good", accepted, good}, {"not_good", caught, bad}],
          n <- 1..of//1,
          do: verdict(rule, version, person, n <= right)

    Ash.Seed.seed!(EvalResult, %{
      site_id: site_id,
      run_id: run.id,
      name: "What people marked",
      state: :pass,
      passed: true,
      example_key: "a",
      checks_key: "a",
      asked_at: DateTime.utc_now(),
      verdicts: verdicts
    })

    version
  end

  defp verdict(rule, version, person, right?) do
    {said, judge} = @said[person]

    %{
      "check" => Record.check(),
      "check_version" => version,
      "status" => if(right?, do: "pass", else: "fail"),
      "reason" => if(right?, do: "As your people said.", else: judge),
      "evidence" => %{"rule" => rule, "person" => person, "person_said" => said}
    }
  end
end
