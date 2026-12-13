# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers do
  @moduledoc """
  What One MCP's People tab (#188) draws for each person on its list: their live keys and
  sign-ins on the MCP (not revoked, not ended) and when one was last used, as
  `%{keys: n, last_used_at: datetime | nil}`. One read of the live clients for every row of a
  site, whatever their count.

      calculate :numbers, :map, MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.HubClient

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :user_id, mcp: [:key]]

  @impl true
  def calculate(records, _opts, _context) do
    clients =
      records
      |> Enum.group_by(& &1.site_id)
      |> Enum.flat_map(fn {site_id, rows} -> live(site_id, rows) end)
      |> Enum.group_by(&{&1.group, &1.user_id})

    Enum.map(records, fn record ->
      mine = Map.get(clients, {record.mcp.key, record.user_id}, [])

      %{
        keys: length(mine),
        last_used_at: mine |> Enum.map(& &1.last_used_at) |> Enum.reject(&is_nil/1) |> latest()
      }
    end)
  end

  defp live(site_id, rows) do
    keys = rows |> Enum.map(& &1.mcp.key) |> Enum.uniq()
    users = rows |> Enum.map(& &1.user_id) |> Enum.uniq()
    now = DateTime.utc_now()

    HubClient
    |> Ash.Query.filter(
      group in ^keys and user_id in ^users and is_nil(revoked_at) and ends_at > ^now
    )
    |> Ash.Query.select([:group, :user_id, :last_used_at])
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp latest([]), do: nil
  defp latest(times), do: Enum.max(times, DateTime)
end
