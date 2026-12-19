# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers do
  @moduledoc """
  What One MCP's People tab (#188) draws for each person on its list: their live keys and
  sign-ins on the MCP (not revoked, not ended), when one was last used and their calls on it
  today (the UTC day, `MishkaAutomation.Hub.Numbers.calls_today/5`), as
  `%{keys: n, last_used_at: datetime | nil, calls: n}`. Three reads for every site of the rows,
  whatever their count: the keys of their MCPs, then `MishkaAutomation.Hub.Numbers.person_on/3`'s
  two (the live clients, and one aggregate of the calls). Each reads in the site's own tenant,
  so a master's read of every site (`:master_hub_list`, bypassed) counts the same.

      calculate :numbers, :map, MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.HubMcp

  @impl true
  def load(_query, _opts, _context), do: [:id, :site_id, :user_id, :mcp_id]

  @impl true
  def calculate(records, _opts, _context) do
    numbers =
      records
      |> Enum.group_by(& &1.site_id)
      |> Enum.reduce(%{}, fn {site_id, rows}, numbers ->
        keys = keys(site_id, rows)
        pairs = for row <- rows, key = keys[row.mcp_id], do: {key, row.user_id}
        {:ok, on} = Numbers.person_on(site_id, pairs)
        Map.merge(numbers, Map.new(rows, &{&1.id, Map.get(on, {keys[&1.mcp_id], &1.user_id})}))
      end)

    Enum.map(records, &numbers(Map.get(numbers, &1.id)))
  end

  defp numbers(%{} = on),
    do: %{keys: on.keys + on.agents, last_used_at: on.last_used_at, calls: on.calls}

  defp numbers(nil), do: %{keys: 0, last_used_at: nil, calls: 0}

  defp keys(site_id, rows) do
    ids = rows |> Enum.map(& &1.mcp_id) |> Enum.uniq()

    HubMcp
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :key])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1.key})
  end
end
