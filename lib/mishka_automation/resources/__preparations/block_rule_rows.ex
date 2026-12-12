# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.BlockRuleRows do
  @moduledoc """
  The read of the Trust page's Never allowed (`MishkaAutomation.BlockRule :rows` and its master
  twin): the oldest rule first, each with how many steps it refused this month
  (`refused_since`, counted in the same query as the rules, from the first moment of the reader's
  month, `MishkaAutomation.Workflow.Trust.month_start/2`). A master on All sites counts by the
  default zone's month.
  """

  use Ash.Resource.Preparation

  alias MishkaAutomation.Workflow.Trust

  @impl true
  def prepare(query, _opts, context) do
    since = Trust.month_start(site_id(context.actor))

    query
    |> Ash.Query.load(refused_since: %{since: since})
    |> sorted()
  end

  defp sorted(%Ash.Query{sort: []} = query),
    do: Ash.Query.sort(query, inserted_at: :asc, id: :asc)

  defp sorted(query), do: query

  defp site_id(%{site_id: site_id}), do: site_id
  defp site_id(_nobody), do: nil
end
