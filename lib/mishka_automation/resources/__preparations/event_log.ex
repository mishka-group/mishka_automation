# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.EventLog do
  @moduledoc """
  The Control room's read of `MishkaAutomation.RunEvent` (`:log`, `:master_log`): keeps the lines
  its arguments name (`MishkaAutomation.Run.Log.filter/2`) and, when the query has no sort of its
  own, sorts them newest first.
  """

  use Ash.Resource.Preparation

  alias MishkaAutomation.Run.Log

  @impl true
  def prepare(query, _opts, _context) do
    query
    |> Log.filter(query.arguments)
    |> sorted()
  end

  defp sorted(%Ash.Query{sort: []} = query), do: Ash.Query.sort(query, seq: :desc)
  defp sorted(query), do: query
end
