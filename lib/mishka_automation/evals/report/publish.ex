# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Report.Publish do
  @moduledoc """
  What a run that tried a draft before its publish, another model or a skill's draft version found
  (`publish`, #332, #334): how many answers are as
  good, better, worse or new, which examples were asked again, and which that must pass fail on every
  try, each with the check's sentence. It also names the first that got worse (`worst`) and the first with no
  result (`unanswered`), each with why. The held-back ones among them are one line with their count
  (`MishkaAutomation.Evals.Sealed`). What a judge without a record said (`counts` is false,
  `MishkaAutomation.Evals.Record`) is counted apart (`untested`): it warns and stops nothing. Any other
  run keeps nothing.
  """

  use MishkaAutomation.Evals.Report,
    key: "publish",
    label: "Before and after",
    summary: "What a draft changed on the same examples, and which that must pass fail."

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.{Comparison, Sealed, Sentences}

  @shown 5

  @impl true
  def measure(results, %{run: %{why: why}}) when is_tried(why) do
    asked = Enum.filter(results, &is_nil(&1.reused_id))
    counts = Enum.frequencies_by(results, & &1.change)
    {open, sealed} = asked |> Enum.filter(&(fallen(&1) != [])) |> Sealed.split()
    fallen = Enum.flat_map(open, &fallen/1)
    fallen_sealed = Sealed.one(sealed, &must_fail/1)

    %{
      same: Map.get(counts, :same, 0),
      better: Map.get(counts, :fixed, 0),
      worse: Map.get(counts, :broke, 0),
      new: Map.get(counts, :new, 0) + Map.get(counts, nil, 0),
      compared: counts |> Map.take(Comparison.compared()) |> Map.values() |> Enum.sum(),
      asked: length(asked),
      must: Enum.take(fallen, @shown) ++ fallen_sealed,
      must_count: length(fallen ++ fallen_sealed),
      untested: Enum.count(asked, &untested?/1),
      worst: results |> Enum.filter(&(&1.change == :broke)) |> first("fail", &got_worse/1),
      unanswered:
        results |> Enum.filter(&(&1.state == :no_result)) |> first("no_result", &no_result/1)
    }
  end

  def measure(_results, _context), do: %{}

  defp first(results, status, sealed_say) do
    {open, sealed} = Sealed.split(results)

    for(
      result <- Enum.take(open, @shown),
      do: %{case_id: result.case_id, name: result.name, said: sentence(result, status)}
    ) ++ Sealed.one(sealed, sealed_say)
  end

  defp must_fail(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 of them fails on every try.}}\n* {{{$count} of them fail on every try.}}"
        ),
        count: count
      )

  defp got_worse(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 of them got worse.}}\n* {{{$count} of them got worse.}}"
        ),
        count: count
      )

  defp no_result(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 of them gave no result.}}\n* {{{$count} of them gave no result.}}"
        ),
        count: count
      )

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
