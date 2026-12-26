# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.BotTeamTiles do
  @moduledoc """
  The bots of a team as its card draws them, its lead first, then by name: a list of `%{id:, name:, state:}`
  (`MishkaAutomation.Bot`'s `:state`), without an archived one. One query for each site among the teams.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Bot
  alias MishkaAutomation.Bots.Numbers

  require Ash.Query

  @impl true
  def load(_query, _opts, _context), do: [:id, :site_id, :lead_id]

  @impl true
  def calculate(teams, _opts, _context) do
    leads = MapSet.new(teams, & &1.lead_id)

    teams
    |> Numbers.by_site([], &of_site/2)
    |> Enum.map(&Enum.sort_by(&1, fn bot -> {bot.id not in leads, bot.name} end))
  end

  defp of_site(site_id, ids) do
    Bot
    |> Ash.Query.filter(team_id in ^ids and is_nil(archived_at))
    |> Ash.Query.select([:id, :name, :team_id])
    |> Ash.Query.load(:state)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.group_by(& &1.team_id, &Map.take(&1, [:id, :name, :state]))
    |> Map.to_list()
  end
end
