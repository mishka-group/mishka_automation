# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Judged do
  @moduledoc """
  Which step a person's answer on a card was about (#338): the step that asked a model and ran last
  before the card opened, in the card's own branch or before the branches parted. Its type is one a
  suite judges (`MishkaAutomation.Evals.Provide.step_types/0`), so an extension's AI step counts too.

  A card with no such step before it is about no model's work and is in no answer here.
  """

  require Ash.Query

  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.StepRun

  @doc "The id of the step each of `cards` (of one site) judged, by the card's id. One read, none for no card."
  @spec steps([map()]) :: %{optional(String.t()) => String.t()}
  def steps([]), do: %{}

  def steps([%{site_id: site_id} | _more] = cards) do
    runs = cards |> Enum.map(& &1.run_id) |> Enum.uniq()
    types = Provide.step_types()

    wrote =
      StepRun
      |> Ash.Query.filter(run_id in ^runs and type in ^types)
      |> Ash.Query.select([:id, :run_id, :branch_id, :step_id, :inserted_at])
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.group_by(& &1.run_id)

    for card <- cards,
        step = Enum.find(Map.get(wrote, card.run_id, []), &before?(&1, card)),
        into: %{},
        do: {card.id, step.step_id}
  end

  defp before?(step, card),
    do:
      step.branch_id in [nil, card.branch_id] and
        DateTime.before?(step.inserted_at, card.inserted_at)
end
