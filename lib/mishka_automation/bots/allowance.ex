# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Allowance do
  @moduledoc """
  What a team may spend on the work a workflow gave it (`MishkaAutomation.Bots.Errand`): the limits of the run that gave
  it hold there too, beside the team's own budget, so the stricter one stops.

  A step with a limit, its run's `max_cost` or the budget of a group it sits in, gives an item the least that is left of
  them (`max_cost` of `MishkaAutomation.BotItem`), and each part handed on carries it. Before each model call of a wake,
  `MishkaAutomation.Hooks.BotAllowance` hands the budget gate what is left once all wakes for that run are counted. Wakes
  side by side may pass it by the calls that are out at that moment, never by more.
  """

  alias MishkaAutomation.{BotItem, Usage}
  alias MishkaAutomation.Spend.GroupCap

  require Ash.Query

  @doc "What a step with `context` may let a team spend, nil for no limit, or why nothing is left. Two queries, none without a limit."
  @spec of_step(map()) :: {:ok, Decimal.t() | nil} | {:error, String.t()}
  def of_step(%{group_budgets: [_one | _more] = budgets, site_id: site_id, run_id: run_id}) do
    budgets =
      for %{"group" => group, "name" => name, "cap" => cap} <- budgets,
          do: %{group: group, name: name, cap: cap}

    %{budget: budget, left: left} =
      site_id
      |> GroupCap.standing(run_id, budgets, [])
      |> Enum.map(&Map.put(&1, :left, Decimal.sub(GroupCap.cap(&1.budget), &1.spent)))
      |> Enum.min_by(& &1.left, Decimal)

    case left |> Decimal.sub(spent(site_id, run_id, nil)) |> Decimal.gt?(0) do
      true -> {:ok, left}
      false -> {:error, GroupCap.said(budget, Decimal.new(0))}
    end
  end

  def of_step(_context), do: {:ok, nil}

  @doc "What is left for the wake that goes for `item`, its own spend not counted; nil for no limit. Up to three queries, none for no limit."
  @spec left(BotItem.t()) :: Decimal.t() | nil
  def left(%{max_cost: nil}), do: nil

  def left(%{max_cost: most} = item) do
    most
    |> Decimal.sub(spent(item.site_id, item.for_run_id, item.run_id))
    |> Decimal.max(Decimal.new(0))
  end

  # What every wake for the run `for_run_id` cost, the ones that still go too, but not `own`.
  defp spent(_site_id, nil, _own), do: Decimal.new(0)

  defp spent(site_id, for_run_id, own) do
    items = Ash.Query.filter(BotItem, for_run_id == ^for_run_id)

    going =
      items
      |> Ash.Query.filter(state == :taken and not is_nil(run_id))
      |> Ash.Query.select([:id, :run_id])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(& &1.run_id)

    items |> sum(site_id) |> Decimal.add(of_runs(going -- [own], site_id))
  end

  defp of_runs([], _site_id), do: Decimal.new(0)

  defp of_runs(run_ids, site_id),
    do: Usage |> Ash.Query.filter(run_id in ^run_ids) |> sum(site_id)

  defp sum(query, site_id),
    do: Ash.sum!(query, :cost, tenant: site_id, authorize?: false, default: Decimal.new(0))
end
