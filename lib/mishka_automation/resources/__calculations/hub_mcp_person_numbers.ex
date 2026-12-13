# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers do
  @moduledoc """
  What One MCP's People tab (#188) draws for each person on its list: their live keys and
  sign-ins on the MCP (not revoked, not ended) and when one was last used, as
  `%{keys: n, last_used_at: datetime | nil}`. Two reads for every row of a site, whatever their
  count: the keys of their MCPs, then the live clients on them. Both read in the site's own tenant,
  so a master's read of every site (`:master_hub_list`, bypassed) counts the same.

      calculate :numbers, :map, MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.{HubClient, HubMcp}

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :user_id, :mcp_id]

  @impl true
  def calculate(records, _opts, _context) do
    {keys, clients} =
      records
      |> Enum.group_by(& &1.site_id)
      |> Enum.reduce({%{}, []}, fn {site_id, rows}, {keys, clients} ->
        site_keys = keys(site_id, rows)
        {Map.merge(keys, site_keys), live(site_id, Map.values(site_keys), rows) ++ clients}
      end)

    clients = Enum.group_by(clients, &{&1.group, &1.user_id})

    Enum.map(records, fn record ->
      mine = Map.get(clients, {Map.get(keys, record.mcp_id), record.user_id}, [])

      %{
        keys: length(mine),
        last_used_at: mine |> Enum.map(& &1.last_used_at) |> Enum.reject(&is_nil/1) |> latest()
      }
    end)
  end

  defp keys(site_id, rows) do
    ids = rows |> Enum.map(& &1.mcp_id) |> Enum.uniq()

    HubMcp
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :key])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1.key})
  end

  defp live(_site_id, [], _rows), do: []

  defp live(site_id, keys, rows) do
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
