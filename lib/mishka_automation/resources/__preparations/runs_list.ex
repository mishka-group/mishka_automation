# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.RunsList do
  @moduledoc """
  The Runs list's read of `MishkaAutomation.Run` (`:list`, `:master_list`): keeps the runs its
  arguments name (`MishkaAutomation.Run.List.filter/2`), loads what a row draws, and, when the
  query has no sort of its own, sorts as #29 orders the list (`list_rank`, then newest first).
  With `rows?: false` (the runs file's `:export` reads) it only keeps the runs, and the caller
  loads what it shows.
  """

  use Ash.Resource.Preparation

  alias MishkaAutomation.Run.List, as: RunList

  @impl true
  def prepare(query, opts, context) do
    query
    |> RunList.filter(query.arguments)
    |> rows(Keyword.get(opts, :rows?, true), context.actor)
  end

  defp rows(query, false, _actor), do: query

  defp rows(query, true, actor) do
    query
    |> Ash.Query.load(RunList.loads(actor))
    |> sorted()
  end

  defp sorted(%Ash.Query{sort: []} = query),
    do: Ash.Query.sort(query, list_rank: :asc, inserted_at: :desc, id: :desc)

  defp sorted(query), do: query
end
