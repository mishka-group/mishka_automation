# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.UsedBy do
  @moduledoc """
  A connection's `used_by` (#72): how many workflows of its site name it in their steps
  (`Workflow.connections`, in lower case), archived ones left out. It is one read for every
  connection the page loads, whatever their sites (a master on All sites reads many), of the
  workflows that name any of them, counted here.
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.Workflow

  @impl true
  def load(_query, _opts, _context), do: [:name, :site_id]

  @impl true
  def calculate([], _opts, _context), do: []

  def calculate(connections, _opts, _context) do
    sites = connections |> Enum.map(& &1.site_id) |> Enum.uniq()
    names = connections |> Enum.map(&lower(&1.name)) |> Enum.uniq()

    counts =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> Ash.Query.filter(
        site_id in ^sites and state != :archived and
          fragment("? && ?::text[]", connections, ^names)
      )
      |> Ash.Query.select([:site_id, :connections])
      |> Ash.Query.unset([:load])
      |> Ash.read!(authorize?: false, page: false)
      |> Enum.flat_map(fn workflow -> Enum.map(workflow.connections, &{workflow.site_id, &1}) end)
      |> Enum.frequencies()

    Enum.map(connections, &Map.get(counts, {&1.site_id, lower(&1.name)}, 0))
  end

  defp lower(name), do: name |> to_string() |> String.trim() |> String.downcase()
end
