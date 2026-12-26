# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.BotToolCalls do
  @moduledoc """
  How often a bot called each of its tools today (`MishkaAutomation.BotTool`), a day of its site's time zone: the
  hub's log of the calls its account made that ran. Two queries a site.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.{Bot, HubCall}
  alias MishkaAutomation.Bots.Wakes

  require Ash.Query

  @impl true
  def load(_query, _opts, _context), do: [:bot_id, :name, :site_id]

  @impl true
  def calculate(tools, _opts, _context) do
    counts =
      tools |> Enum.group_by(& &1.site_id) |> Enum.flat_map(&counted/1) |> Enum.frequencies()

    Enum.map(tools, &Map.get(counts, {&1.bot_id, &1.name}, 0))
  end

  defp counted({site_id, tools}) do
    ids = tools |> Enum.map(& &1.bot_id) |> Enum.uniq()
    names = tools |> Enum.map(& &1.name) |> Enum.uniq()

    bots =
      Bot
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([:id, :account_id])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.account_id, &1.id})

    HubCall
    |> Ash.Query.filter(user_id in ^Map.keys(bots) and tool in ^names and outcome == :ok)
    |> Ash.Query.filter(inserted_at >= ^Wakes.today(site_id))
    |> Ash.Query.select([:user_id, :tool])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.map(&{bots[&1.user_id], &1.tool})
  end
end
