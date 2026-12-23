# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.BotNumbers do
  @moduledoc """
  What a page says of a bot in numbers: `:woke_today` (its wakes of today), `:asked_today` (how often one of
  its runs asked a person today), `:spent` (what its wakes of this month cost, in US dollars) and `:holds` (the items no bot
  finished yet). A day and a month are the site's own, in its time zone. One query for each site among
  the bots.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.{Bot, Spend}
  alias MishkaAutomation.Knowledge.Sources, as: Clock
  alias MishkaAutomation.Run.List, as: Runs

  require Ash.Query

  @none %{woke_today: 0, asked_today: 0, spent: Decimal.new(0), holds: 0}

  @impl true
  def load(_query, _opts, _context), do: [:id, :site_id]

  @impl true
  def calculate(bots, _opts, _context) do
    numbers =
      bots
      |> Enum.group_by(& &1.site_id, & &1.id)
      |> Enum.flat_map(fn {site_id, ids} -> of_site(site_id, ids) end)
      |> Map.new()

    Enum.map(bots, &Map.get(numbers, &1.id, @none))
  end

  defp of_site(site_id, ids) do
    now = DateTime.utc_now()
    today = Clock.day_start(now, Runs.zone(site_id))
    month = Clock.day_start(now, Runs.zone(site_id), 1 - Spend.today(site_id, now).day)

    Bot
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id])
    |> Ash.Query.aggregate(:woke_today, :count, :items, query: [filter: expr(taken_at >= ^today)])
    |> Ash.Query.aggregate(:asked_today, :count, [:items, :run, :waits],
      query: [filter: expr(kind == :decision and inserted_at >= ^today)]
    )
    |> Ash.Query.aggregate(:holds, :count, :items,
      query: [filter: expr(state in [:waiting, :taken])]
    )
    |> Ash.Query.aggregate(:spent, :sum, :items,
      field: :cost,
      query: [filter: expr(taken_at >= ^month)]
    )
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(&{&1.id, numbers(&1.aggregates)})
  end

  defp numbers(aggregates),
    do: Map.merge(@none, Map.reject(aggregates, fn {_name, value} -> is_nil(value) end))
end
