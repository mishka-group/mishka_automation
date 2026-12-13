# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubServerNumbers do
  @moduledoc """
  What the MCP hub page's Outside servers draw for each server: its calls of each of the last 24
  hours and its usual wait (`MishkaAutomation.Hub.Numbers.server_numbers/0`), counted from the
  call log. One query for every server of the read, one more for each other site a master's read
  holds (a master on All sites has no day's numbers, so those servers carry none).

      calculate :calls_numbers, :map, MishkaAutomation.Resources.Calculations.HubServerNumbers
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Hub.Numbers

  @impl true
  def load(_query, _opts, _context), do: [:site_id, :prefix]

  @impl true
  def calculate(records, _opts, context) do
    tenant = context.tenant

    numbers =
      records
      |> Enum.group_by(&(tenant || &1.site_id), & &1.prefix)
      |> Map.new(fn {site_id, prefixes} -> {site_id, read(site_id, prefixes)} end)

    Enum.map(records, fn record ->
      numbers |> Map.get(tenant || record.site_id, %{}) |> Map.get(record.prefix, %{})
    end)
  end

  defp read(site_id, prefixes) do
    case Numbers.outside(site_id, prefixes) do
      {:ok, numbers} -> numbers
      {:error, _error} -> %{}
    end
  end
end
