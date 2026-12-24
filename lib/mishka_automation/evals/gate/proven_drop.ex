# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gate.ProvenDrop do
  @moduledoc """
  Stops a publish when more examples got worse than better and that is unlikely to be luck
  (`publish.proven_drop`, #332): 6 against 0, 8 against 1, 10 against 2
  (`MishkaAutomation.Evals.Numbers.proven?/2`), over at least 10 examples both versions answered.
  """

  use MishkaAutomation.Evals.Gate,
    key: "publish.proven_drop",
    label: "A drop that is not luck",
    summary: "A publish stops when it made more examples worse than luck would.",
    subjects: ["workflow.steps"]

  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.{Numbers, Sentences}
  alias MishkaCmsCore.Localized

  @least 10

  @impl true
  def decide(%{
        why: why,
        report: %{"publish" => %{"worse" => worse, "better" => better, "compared" => of}}
      })
      when is_tried(why) do
    if of >= @least and worse > better and Numbers.proven?(worse, better),
      do: {:stop, worse |> Sentences.comparison(better, of) |> Localized.unmark()},
      else: {:open, ""}
  end

  def decide(_run), do: :not_mine
end
