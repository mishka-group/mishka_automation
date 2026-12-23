# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.Ranks do
  @moduledoc """
  How high the right notes came (`knowledge.ranks`, a `MishkaAutomation.Evals.Report`): recall at 3
  and at 10 and the mean reciprocal rank (`MishkaAutomation.Knowledge.Eval.numbers/1`), over the
  questions with a result.

  Beside them it keeps, in a run with an embedding space, the same numbers of `words` alone; on a
  site that picked a reranker, the numbers without it (`unranked`, #243); and in `memories` those of
  each memory the questions ask, by its id (`"all"` for the ones that name none).
  """

  use MishkaAutomation.Evals.Report,
    key: "knowledge.ranks",
    label: "How high it came",
    summary: "Recall at three and at ten, and the mean reciprocal rank.",
    subjects: ["knowledge.search"]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.Knowledge.Eval

  @impl true
  def measure(results, _context) do
    cases =
      for %{state: state} = result when state != :no_result <- results,
          %{evidence: %{"ranks" => ranks} = found} <- [Verdict.deciding(result.verdicts)],
          do: %{
            ranks: ranks,
            passed: result.passed,
            worse: result.change == :broke,
            words: found["words"],
            unranked: found["unranked"],
            within: found["within"],
            memory: found["memory"] || "all"
          }

    cases
    |> Eval.numbers()
    |> Map.take([:recall_3, :recall_10, :mrr])
    |> Map.merge(%{
      words: beside(cases, :words),
      unranked: beside(cases, :unranked),
      memories:
        cases
        |> Enum.group_by(& &1.memory)
        |> Map.new(fn {memory, asked} -> {memory, Eval.numbers(asked)} end)
    })
  end

  # The numbers of another arm of the same searches, or nil when the run has none.
  defp beside(cases, arm) do
    case for %{^arm => ranks} = asked when is_list(ranks) <- cases, do: {ranks, asked.within} do
      [] ->
        nil

      arms ->
        arms
        |> Enum.map(fn {ranks, within} ->
          %{ranks: ranks, passed: (Eval.best(ranks) || within + 1) <= within}
        end)
        |> Eval.numbers()
        |> Map.delete(:worse)
    end
  end

  @impl true
  def say(%{"recall_3" => recall, "mrr" => mrr}, _context) do
    [
      gettext("Recall at three {$recall}, MRR {$mrr}.",
        recall: "#{round(recall * 100)}%",
        mrr: :erlang.float_to_binary(mrr / 1, decimals: 2)
      )
    ]
  end

  def say(_kept, _context), do: []
end
