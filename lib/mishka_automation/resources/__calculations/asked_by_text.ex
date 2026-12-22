# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.AskedByText do
  @moduledoc """
  Who asked for a card, as the reader may read them: the person its `decision` holds in
  `asked_by_id`, named by `MishkaAutomation.People.by_id/2` (a master as "A master" to a site's
  people), else the name the card kept, nil for a card nobody asked for. One query for every card of
  the read, none when no card has one.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.People

  @impl true
  def load(_query, _opts, _context), do: [:decision]

  @impl true
  def calculate(cards, _opts, context) do
    names = cards |> Enum.map(&asker/1) |> People.by_id(context.actor)

    Enum.map(cards, fn card ->
      case names[asker(card)] do
        %{name: name} -> name
        nil -> card.decision["asked_by"]
      end
    end)
  end

  defp asker(%{decision: %{"asked_by_id" => id}}) when is_binary(id), do: id
  defp asker(_card), do: nil
end
