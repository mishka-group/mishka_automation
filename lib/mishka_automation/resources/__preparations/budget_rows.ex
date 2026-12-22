# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.BudgetRows do
  @moduledoc """
  The read of the budgets of Trust and budgets (#267, `MishkaAutomation.Budget :rows` and its
  master twin): every budget but the site's own (the page's month block draws those), the newest
  first, each with what it spent in its own period (`spent`, summed from the day lines in the same
  query as the budgets: the site's today for a day's, its month so far for a month's), how many
  of its calls no price is known for (`unpriced_calls`, which its cap cannot count), how many
  runs wait for room in it (`waiting_runs`, #287) and the name of what it is for (`name`, joined in the same query). A master on All sites counts by the
  default zone's day, as `MishkaAutomation.Spend.Page` does.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Spend

  @impl true
  def prepare(query, _opts, context) do
    today = context.actor |> site_id() |> Spend.today()
    period = %{today: today, first: Date.beginning_of_month(today)}

    query
    |> Ash.Query.filter(scope != :site)
    |> Ash.Query.load(spent: period, unpriced_calls: period)
    |> Ash.Query.load([:name, :waiting_runs])
    |> sorted()
  end

  defp sorted(%Ash.Query{sort: []} = query),
    do: Ash.Query.sort(query, inserted_at: :desc, id: :desc)

  defp sorted(query), do: query

  defp site_id(%{site_id: site_id}), do: site_id
  defp site_id(_nobody), do: nil
end
