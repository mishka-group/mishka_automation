# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gate.LooksWorse do
  @moduledoc """
  Warns of a publish that looks worse and cannot be proven to be (`publish.looks_worse`, #332): more
  examples got worse than better, one of those asked passes on some tries only, or a judge that has not
  proven itself yet (`MishkaAutomation.Evals.Record`) says that one breaks a rule.
  """

  use MishkaAutomation.Evals.Gate,
    key: "publish.looks_worse",
    label: "It looks worse",
    summary: "A publish warns when more examples got worse than better, or one is unsteady.",
    subjects: ["workflow.steps"]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.Sentences
  alias MishkaCmsCore.Localized

  @impl true
  def decide(%{
        why: why,
        unsteady: unsteady,
        report: %{"publish" => %{"worse" => worse, "better" => better, "compared" => of} = kept}
      })
      when is_tried(why) do
    [
      if(worse > better, do: worse |> Sentences.comparison(better, of) |> Localized.unmark()),
      unsteady(unsteady),
      untested(kept["untested"] || 0)
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> {:open, ""}
      said -> {:warn, Enum.join(said, " ")}
    end
  end

  def decide(_run), do: :not_mine

  defp untested(0), do: nil

  defp untested(count) do
    gettext(
      ".input {$count :number}\n.match $count\none {{The judge says 1 example breaks a rule. It has not agreed with enough of your marked answers yet, so it only warns.}}\n* {{The judge says {$count} examples break a rule. It has not agreed with enough of your marked answers yet, so it only warns.}}",
      count: count
    )
    |> Localized.unmark()
  end

  defp unsteady(0), do: nil
  defp unsteady(count), do: count |> Sentences.unsteady() |> Localized.unmark()
end
