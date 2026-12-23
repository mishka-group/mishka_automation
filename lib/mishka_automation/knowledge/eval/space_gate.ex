# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.SpaceGate do
  @moduledoc """
  A new embedding space goes live only when its run reaches the suite's bar (`knowledge.space`, a
  `MishkaAutomation.Evals.Gate`): a run asked on a space that builds lets it swap in
  (`MishkaAutomation.Knowledge.Embedding.swap/1`) or holds it with a sentence, and a run that was
  stopped, could not run or has too many questions with no result holds it as not checked.

  The space's own hourly sweep asks again (`MishkaAutomation.Knowledge.Eval.gate/1`), so one whose
  run ended without being settled is not left waiting.
  """

  use MishkaAutomation.Evals.Gate,
    key: "knowledge.space",
    label: "A new model going live",
    summary: "A new embedding model is searched with only when its run reaches the bar.",
    subjects: ["knowledge.search"]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.Gate
  alias MishkaAutomation.Knowledge.Embedding
  alias MishkaAutomation.KnowledgeSpace

  @impl true
  def decide(%{asked_for: %{"space_id" => id}} = run) when is_binary(id) do
    of = run.cases - run.no_result

    case Gate.at_bar(run) do
      :open ->
        {:open,
         said(
           gettext_noop(
             "Its eval suite passed {$passing} of {$cases} cases, at its bar of {$bar}%."
           ),
           passing: run.passing,
           cases: of,
           bar: run.bar
         )}

      :stop ->
        {:stop,
         said(
           gettext_noop(
             "Its eval suite passed {$passing} of {$cases} cases, under its bar of {$bar}%."
           ),
           passing: run.passing,
           cases: of,
           bar: run.bar
         )}

      :not_checked ->
        {:not_checked,
         said(
           gettext_noop("Not checked: {$count} of its suite's {$cases} cases gave no result."),
           count: run.no_result,
           cases: run.cases
         )}
    end
  end

  def decide(_run), do: :not_mine

  @impl true
  def settle(run, {said, why}) do
    case Ash.get(KnowledgeSpace, run.asked_for["space_id"],
           tenant: run.site_id,
           authorize?: false
         ) do
      {:ok, %{state: :building} = space} when said == :open -> Embedding.swap(space)
      {:ok, %{state: :building} = space} -> Embedding.hold(space, why)
      _gone -> :ok
    end
  end

  # Kept on the space as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
