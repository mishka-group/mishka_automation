# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.BotTeamNumbers do
  @moduledoc """
  What a page says of a team of bots in numbers: `:bots`, `:mail` (the open items of its mailbox), `:working` (those
  a bot is on), `:person` (those that wait for a person), `:woke_today`, `:done_today`, and its
  `budgets`, each with its `:id`, `:cap`, `:spent`, `:period`, `:warn_at` and `:state`
  (`MishkaAutomation.Spend.state/2`), the month's first. A day is the site's own. Two queries for each site
  among the teams.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Bots.Wakes
  alias MishkaAutomation.{BotTeam, Spend}

  require Ash.Query

  @none %{bots: 0, mail: 0, working: 0, person: 0, woke_today: 0, done_today: 0, budgets: []}

  @impl true
  def load(_query, _opts, _context), do: [:id, :site_id]

  @impl true
  def calculate(teams, _opts, _context) do
    numbers =
      teams
      |> Enum.group_by(& &1.site_id, & &1.id)
      |> Enum.flat_map(fn {site_id, ids} -> of_site(site_id, ids) end)
      |> Map.new()

    Enum.map(teams, &Map.get(numbers, &1.id, @none))
  end

  defp of_site(site_id, ids) do
    today = Wakes.today(site_id)
    budgets = site_id |> Spend.of_teams(ids) |> Enum.group_by(& &1.scope_id, &budget/1)

    BotTeam
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id])
    |> counted(:bots, :bots, expr(is_nil(archived_at)))
    |> counted(:mail, :items, expr(state in [:waiting, :taken, :person]))
    |> counted(:working, :items, expr(state == :taken))
    |> counted(:person, :items, expr(state == :person))
    |> counted(:woke_today, :items, expr(taken_at >= ^today))
    |> counted(:done_today, :items, expr(ended_at >= ^today and state == :answered))
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(&{&1.id, Map.put(&1.aggregates, :budgets, Map.get(budgets, &1.id, []))})
  end

  defp counted(query, name, of, filter),
    do: Ash.Query.aggregate(query, name, :count, of, query: [filter: filter])

  defp budget(budget) do
    budget
    |> Map.take([:id, :cap, :spent, :period, :warn_at])
    |> Map.put(:state, Spend.state(budget, budget.spent))
  end
end
