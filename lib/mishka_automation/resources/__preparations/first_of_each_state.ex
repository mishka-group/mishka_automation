# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.FirstOfEachState do
  @moduledoc """
  The Board's read of `MishkaAutomation.Workflow`: with `per_state` set, only the newest that many
  workflows of each Board column, under the read's own filters. The columns are failing, waiting,
  running and healthy, and one for paused and drafts together.

  It reads the ids of each column first, one small read each (five, `id` only, as the same actor
  and tenant), and then keeps the read to them. Without `per_state` the read is left as it is.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @columns [[:failing], [:waiting], [:running], [:healthy], [:paused, :draft]]

  @doc "The Board's columns, each the shown states it holds."
  @spec columns() :: [[atom()]]
  def columns, do: @columns

  @impl true
  def prepare(query, _opts, context) do
    case Ash.Query.get_argument(query, :per_state) do
      per_state when is_integer(per_state) ->
        Ash.Query.before_action(query, &firsts(&1, per_state, context))

      _all ->
        query
    end
  end

  defp firsts(query, per_state, context) do
    @columns
    |> Enum.reduce_while({:ok, []}, fn states, {:ok, ids} ->
      case column_ids(query, states, per_state, context) do
        {:ok, rows} -> {:cont, {:ok, ids ++ Enum.map(rows, & &1.id)}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> keep(query)
  end

  defp keep({:ok, ids}, query), do: Ash.Query.filter(query, id in ^ids)
  defp keep({:error, error}, query), do: Ash.Query.add_error(query, error)

  defp column_ids(query, states, per_state, context) do
    query.resource
    |> Ash.Query.new()
    |> within(query.filter)
    |> Ash.Query.filter(shown_state in ^states)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(per_state)
    |> Ash.Query.select([:id])
    |> Ash.Query.for_read(query.action.name, %{},
      actor: context.actor,
      tenant: query.tenant,
      authorize?: context.authorize?
    )
    |> Ash.read()
  end

  defp within(column, nil), do: column
  defp within(column, filter), do: Ash.Query.do_filter(column, filter)
end
