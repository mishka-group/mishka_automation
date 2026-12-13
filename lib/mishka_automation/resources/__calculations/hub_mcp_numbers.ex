# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubMcpNumbers do
  @moduledoc """
  What the hub page's "Made here" table (#188) draws for each MCP: its live keys and sign-ins, the
  people they act as and its calls today (`MishkaAutomation.Hub.Numbers.by_group/3`). Two queries
  for every MCP of a site in the read, whatever their count; a master's read on All sites adds two
  for each other site it holds.

      calculate :numbers, :map, MishkaAutomation.Resources.Calculations.HubMcpNumbers
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Hub.Numbers

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :key]

  @impl true
  def calculate(records, _opts, context) do
    tenant = context.tenant

    numbers =
      records
      |> Enum.group_by(&(tenant || &1.site_id), & &1.key)
      |> Map.new(fn {site_id, keys} -> {site_id, read(site_id, keys)} end)

    Enum.map(records, fn record ->
      numbers |> Map.get(tenant || record.site_id, %{}) |> Map.get(record.key)
    end)
  end

  defp read(site_id, keys) do
    case Numbers.by_group(site_id, keys) do
      {:ok, numbers} -> numbers
      {:error, _error} -> %{}
    end
  end
end
