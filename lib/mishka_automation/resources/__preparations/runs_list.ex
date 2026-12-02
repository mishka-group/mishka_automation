# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.RunsList do
  @moduledoc """
  The Runs list's read of `MishkaAutomation.Run` (`:list`, `:master_list`): keeps the runs its
  arguments name (`MishkaAutomation.Run.List.filter/2`), loads what a row draws, and, when the
  query has no sort of its own, sorts as #29 orders the list (`list_rank`, then newest first).
  """

  use Ash.Resource.Preparation

  alias MishkaAutomation.Run.List, as: RunList

  @impl true
  def prepare(query, _opts, context) do
    query
    |> RunList.filter(query.arguments)
    |> Ash.Query.load(RunList.loads(context.actor))
    |> sorted()
  end

  defp sorted(%Ash.Query{sort: []} = query),
    do: Ash.Query.sort(query, list_rank: :asc, inserted_at: :desc, id: :desc)

  defp sorted(query), do: query
end
