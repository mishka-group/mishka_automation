# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubMcpRows do
  @moduledoc """
  The State filter of the hub page's "Made here" table
  (`MishkaAutomation.Resources.Fragments.HubMcpAdmin`): which MCPs each chip keeps and how many
  each counts, in one read.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.HubMcp

  @doc ~s{`query` kept to the MCPs that are on (`"on"`) or paused (`"paused"`); any other word keeps all.}
  @spec in_state(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def in_state(query, "on"), do: Ash.Query.filter(query, is_nil(paused_at))
  def in_state(query, "paused"), do: Ash.Query.filter(query, not is_nil(paused_at))
  def in_state(query, _all), do: query

  @doc ~s{How many MCPs each chip counts, under the reader's site: `"all"`, `"on"`, `"paused"`, never a deleted one; one read.}
  @spec counts(Ash.Query.t()) :: %{String.t() => non_neg_integer()}
  def counts(query) do
    base = Ash.Query.unset(query, [:filter, :sort, :limit, :offset, :load])

    live = Ash.Query.filter(HubMcp, is_nil(archived_at))

    aggregates = [
      {:all, :count, query: live},
      {:on, :count, query: in_state(live, "on")},
      {:paused, :count, query: in_state(live, "paused")}
    ]

    base
    |> Ash.aggregate(aggregates)
    |> Reads.counted()
    |> Map.new(fn {name, count} -> {to_string(name), count || 0} end)
  end
end
