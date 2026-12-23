# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.List do
  @moduledoc """
  The machines of the page Coding agents: those that were not unpaired, the server runner first,
  then by name, with their state; `q` finds one by its name.
  """

  use Ash.Resource.Preparation

  require Ash.Query
  require Ash.Sort

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> Ash.Query.filter(is_nil(unpaired_at))
    |> named(Ash.Query.get_argument(query, :q))
    |> Ash.Query.sort(Ash.Sort.expr_sort(if(kind == :server, do: 0, else: 1), :integer))
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.load([:state, :seen_at])
  end

  defp named(query, q) when is_binary(q) and q != "",
    do: Ash.Query.filter(query, contains(name, ^q))

  defp named(query, _none), do: query
end
