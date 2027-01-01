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

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Resources.Preparations.MayAnswer

  @as_they_came [inserted_at: :asc, id: :asc]

  @impl true
  def prepare(query, _opts, %{actor: %{id: id} = actor}) when is_binary(id) do
    person = args(actor)

    Ash.Query.sort(query, [
      {:deck_group, {person, :asc}},
      {:deck_end, {person, :asc}} | @as_they_came
    ])
  end

  def prepare(query, _opts, _context), do: Ash.Query.sort(query, @as_they_came)

  @doc """
  The arguments `deck_group` and `deck_end` take for `actor`: who they are
  (`MishkaAutomation.Decisions.Audience.args/1`) and whether they read every card.
  """
  @spec args(map()) :: %{
          person_id: String.t(),
          person_site_id: String.t() | nil,
          reads_all: boolean()
        }
  def args(actor),
    do: actor |> Audience.args() |> Map.put(:reads_all, MayAnswer.reads_all?(actor))

  @doc "The cards of the deck `query` before `card` for `person`; `card` is read with its `deck_group` and `deck_end`."
  @spec before(Ash.Query.t(), map(), map()) :: Ash.Query.t()
  def before(query, %{deck_group: group, inserted_at: at, id: id} = card, person) do
    group_now = group_of(person)
    came_first = expr(inserted_at < ^at or (inserted_at == ^at and id < ^id))

    Ash.Query.filter(
      query,
      ^group_now < ^group or
        (^group_now == ^group and ^ends_first(card, came_first))
    )
  end

  @doc "The cards of the deck `query` after `card`, as `before/3` says those before it."
  @spec later(Ash.Query.t(), map(), map()) :: Ash.Query.t()
  def later(query, %{deck_group: group, inserted_at: at, id: id} = card, person) do
    group_now = group_of(person)
    came_later = expr(inserted_at > ^at or (inserted_at == ^at and id > ^id))

    Ash.Query.filter(
      query,
      ^group_now > ^group or
        (^group_now == ^group and ^ends_later(card, came_later))
    )
  end

  defp group_of(person) do
    %{person_id: id, person_site_id: site_id, reads_all: reads_all} = args(person)
    expr(deck_group(person_id: ^id, person_site_id: ^site_id, reads_all: ^reads_all))
  end

  defp ends_first(%{deck_end: nil}, came_first), do: came_first

  defp ends_first(%{deck_end: ends}, came_first),
    do: expr(until < ^ends or (until == ^ends and ^came_first))

  defp ends_later(%{deck_end: nil}, came_later), do: came_later

  defp ends_later(%{deck_end: ends}, came_later),
    do: expr(until > ^ends or (until == ^ends and ^came_later))
end
