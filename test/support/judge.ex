# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Judge do
  @moduledoc """
  A judge with a record (#333), for the tests that need one: `record!/4` keeps a done run of "Checks and
  judges" in which the site's judge read marked answers against one rule.
  """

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
    %{version: version} = site_id |> Judged.judge() |> Judged.standing(rule)

    verdicts =
      for {person, right, of} <- [{"good", accepted, good}, {"not_good", caught, bad}],
          n <- 1..of//1,
          do: verdict(rule, version, person, n <= right)

    kept!(suite, site_id, verdicts)
    version
  end

  @doc "A run of the same suite in which the judge was asked about none of `count` answers for `rule`: `why`."
  @spec unread!(String.t(), String.t(), pos_integer(), String.t()) :: :ok
  def unread!(site_id, rule, count, why) do
    {:ok, suite} = Evals.suite(Record.subject(), site_id)
    verdict = %{verdict(rule, "none", "good", true) | "status" => "no_result", "reason" => why}
    kept!(suite, site_id, List.duplicate(verdict, count))
  end

  defp kept!(suite, site_id, verdicts) do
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

    :ok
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
