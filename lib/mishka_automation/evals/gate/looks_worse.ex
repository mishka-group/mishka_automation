# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gate.LooksWorse do
  @moduledoc """
  Warns of a publish that looks worse and cannot be proven to be (`publish.looks_worse`, #332): more
  examples got worse than better, or one of those asked passes on some tries only.
  """

  use MishkaAutomation.Evals.Gate,
    key: "publish.looks_worse",
    label: "It looks worse",
    summary: "A publish warns when more examples got worse than better, or one is unsteady.",
    subjects: ["workflow.steps"]

  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.Sentences
  alias MishkaCmsCore.Localized

  @impl true
  def decide(%{
        why: why,
        unsteady: unsteady,
        report: %{"publish" => %{"worse" => worse, "better" => better, "compared" => of}}
      })
      when is_tried(why) do
    [
      if(worse > better, do: worse |> Sentences.comparison(better, of) |> Localized.unmark()),
      unsteady(unsteady)
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> {:open, ""}
      said -> {:warn, Enum.join(said, " ")}
    end
  end

  def decide(_run), do: :not_mine

  defp unsteady(0), do: nil
  defp unsteady(count), do: count |> Sentences.unsteady() |> Localized.unmark()
end
