# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Report.Comparison do
  @moduledoc """
  What changed since the run it is compared with: how many got worse and how many got better, and
  whether that is unlikely to be luck (`MishkaAutomation.Evals.Numbers.compare/3`), over the
  examples both runs measured the same way; the rest are counted by why they were left out
  (`MishkaAutomation.Evals.Comparison`). A run with nothing to compare with keeps nothing.
  """

  use MishkaAutomation.Evals.Report,
    key: "comparison",
    label: "What changed",
    summary: "What got better and worse since the run before, and whether that can be luck."

  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.{Comparison, Sentences}

  @impl true
  def measure(_results, %{run: %{against_id: nil}}), do: %{}
  def measure(_results, %{run: %{why: why}}) when is_tried(why), do: %{}

  def measure(results, _context) do
    counts = Enum.frequencies_by(results, & &1.change)

    %{
      broke: Map.get(counts, :broke, 0),
      fixed: Map.get(counts, :fixed, 0),
      of: counts |> Map.take(Comparison.compared()) |> Map.values() |> Enum.sum(),
      left_out: Map.drop(counts, [nil | Comparison.compared()])
    }
  end

  @impl true
  def say(%{"broke" => broke, "fixed" => fixed, "of" => of} = kept, _context) do
    [Sentences.comparison(broke, fixed, of), Sentences.left_out(kept["left_out"] || %{})]
    |> Enum.reject(&is_nil/1)
  end

  def say(_kept, _context), do: []
end
