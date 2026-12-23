# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Report.Range do
  @moduledoc """
  How often it works, said of every run: "27 of 30 passed. On similar work expect between 74 and 97
  in 100.", how it stands at its bar, how many are unsteady or gave no result, and how many of its
  verdicts are from before (`MishkaAutomation.Evals.Sentences`).
  """

  use MishkaAutomation.Evals.Report,
    key: "range",
    label: "How often it works",
    summary: "The share that passed, and what to expect of similar work."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.Sentences

  @impl true
  def measure(_results, %{run: run}) do
    %{
      passing: run.passing,
      of: run.cases - run.no_result,
      unsteady: run.unsteady,
      no_result: run.no_result
    }
  end

  @impl true
  def say(%{"passing" => passing, "of" => of} = kept, %{run: run, suite: suite}) do
    [
      Sentences.range(passing, of, Evals.work(suite.subject)),
      Sentences.bar(passing, of, run.bar),
      unsteady(kept["unsteady"]),
      no_result(kept["no_result"]),
      kept_from(run)
    ]
    |> Enum.reject(&is_nil/1)
  end

  def say(_kept, _context), do: []

  defp unsteady(count) when count in [0, nil], do: nil

  defp unsteady(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 is unsteady: it passes on some tries only.}}\n* {{{$count} are unsteady: they pass on some tries only.}}",
        count: count
      )

  defp no_result(count) when count in [0, nil], do: nil

  defp no_result(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 gave no result and is not counted.}}\n* {{{$count} gave no result and are not counted.}}",
        count: count
      )

  defp kept_from(%{reused: reused, reused_from: %DateTime{} = from} = run) when reused > 0,
    do:
      gettext(
        "{$asked} were asked now, {$reused} did not change and keep their result of {$date}.",
        asked: run.cases - reused,
        reused: reused,
        date: Calendar.strftime(from, "%-d %b %Y")
      )

  defp kept_from(_run), do: nil
end
