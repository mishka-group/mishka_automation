# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.DeckOrder do
  @moduledoc """
  The one order of the waiting deck (`MishkaAutomation.Wait`'s `:deck_waiting`), in the same query:
  by the group of each card for the person who reads
  (`MishkaAutomation.Resources.Calculations.DeckGroup`), and in each group as the cards came, the
  oldest first. In the group of the cards that end by themselves the one that ends soonest stands
  first (`deck_end`), since it is lost first. Every page that lists a person's cards reads them
  through it, and `before/3` and `later/3` say which cards stand on each side of one.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @as_they_came [inserted_at: :asc, id: :asc]

  @impl true
  def prepare(query, _opts, %{actor: %{id: id}}) when is_binary(id),
    do:
      Ash.Query.sort(query, [
        {:deck_group, {%{person_id: id}, :asc}},
        {:deck_end, {%{person_id: id}, :asc}} | @as_they_came
      ])

  def prepare(query, _opts, _context), do: Ash.Query.sort(query, @as_they_came)

  @doc "The cards of the deck `query` before `card` for the person `person_id`; `card` is read with its `deck_group` and `deck_end`."
  @spec before(Ash.Query.t(), map(), String.t()) :: Ash.Query.t()
  def before(query, %{deck_group: group, inserted_at: at, id: id} = card, person_id) do
    came_first = expr(inserted_at < ^at or (inserted_at == ^at and id < ^id))

    Ash.Query.filter(
      query,
      deck_group(person_id: ^person_id) < ^group or
        (deck_group(person_id: ^person_id) == ^group and ^ends_first(card, came_first))
    )
  end

  @doc "The cards of the deck `query` after `card`, as `before/3` says those before it."
  @spec later(Ash.Query.t(), map(), String.t()) :: Ash.Query.t()
  def later(query, %{deck_group: group, inserted_at: at, id: id} = card, person_id) do
    came_later = expr(inserted_at > ^at or (inserted_at == ^at and id > ^id))

    Ash.Query.filter(
      query,
      deck_group(person_id: ^person_id) > ^group or
        (deck_group(person_id: ^person_id) == ^group and ^ends_later(card, came_later))
    )
  end

  defp ends_first(%{deck_end: nil}, came_first), do: came_first

  defp ends_first(%{deck_end: ends}, came_first),
    do: expr(until < ^ends or (until == ^ends and ^came_first))

  defp ends_later(%{deck_end: nil}, came_later), do: came_later

  defp ends_later(%{deck_end: ends}, came_later),
    do: expr(until > ^ends or (until == ^ends and ^came_later))
end
