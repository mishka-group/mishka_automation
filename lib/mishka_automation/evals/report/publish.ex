# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Report.Publish do
  @moduledoc """
  What a run that tried a draft before its publish, another model or a skill's draft version found
  (`publish`, #332, #334): how many answers are as
  good, better, worse or new, which examples were asked again, and which that must pass fail on every
  try, each with the check's sentence. It also names the first that got worse (`worst`) and the first with no
  result (`unanswered`), each with why. What a judge without a record said (`counts` is false,
  `MishkaAutomation.Evals.Record`) is counted apart (`untested`): it warns and stops nothing. Any other
  run keeps nothing.
  """

  use MishkaAutomation.Evals.Report,
    key: "publish",
    label: "Before and after",
    summary: "What a draft changed on the same examples, and which that must pass fail."

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.{Comparison, Sentences}

  @shown 5

  @impl true
  def measure(results, %{run: %{why: why}}) when is_tried(why) do
    asked = Enum.filter(results, &is_nil(&1.reused_id))
    counts = Enum.frequencies_by(results, & &1.change)
    fallen = Enum.flat_map(asked, &fallen/1)

    %{
      same: Map.get(counts, :same, 0),
      better: Map.get(counts, :fixed, 0),
      worse: Map.get(counts, :broke, 0),
      new: Map.get(counts, :new, 0) + Map.get(counts, nil, 0),
      compared: counts |> Map.take(Comparison.compared()) |> Map.values() |> Enum.sum(),
      asked: length(asked),
      must: Enum.take(fallen, @shown),
      must_count: length(fallen),
      untested: Enum.count(asked, &untested?/1),
      worst: results |> Enum.filter(&(&1.change == :broke)) |> first("fail"),
      unanswered: results |> Enum.filter(&(&1.state == :no_result)) |> first("no_result")
    }
  end

  def measure(_results, _context), do: %{}

  defp first(results, status) do
    for result <- Enum.take(results, @shown),
        do: %{case_id: result.case_id, name: result.name, said: sentence(result, status)}
  end

  defp sentence(%{verdicts: verdicts}, status),
    do: Enum.find_value(verdicts, &(&1["status"] == status && &1["reason"]))

  # A check that must pass and fails on every try it judged, with what it said the first time.
  defp fallen(result) do
    result.verdicts
    |> Enum.filter(
      &(&1["must"] == true and &1["counts"] != false and &1["status"] in ["pass", "fail"])
    )
    |> Enum.chunk_by(& &1["try"])
    |> Enum.zip_with(& &1)
    |> Enum.find(fn said -> Enum.all?(said, &(&1["status"] == "fail")) end)
    |> case do
      [first | _rest] -> [%{case_id: result.case_id, name: result.name, said: first["reason"]}]
      _held -> []
    end
  end

  defp untested?(result),
    do: Enum.any?(result.verdicts, &(&1["counts"] == false and &1["status"] == "fail"))

  @impl true
  def say(%{"asked" => asked} = kept, _context) do
    [
      gettext(
        ".input {$count :number}\n.match $count\none {{We asked the new version 1 of your examples.}}\n* {{We asked the new version {$count} of your examples.}}",
        count: asked
      ),
      Sentences.before_after(kept)
    ]
    |> Enum.reject(&is_nil/1)
  end

  def say(_kept, _context), do: []
end
