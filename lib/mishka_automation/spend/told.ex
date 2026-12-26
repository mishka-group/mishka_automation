# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Told do
  @moduledoc """
  Tells that a budget is held or at its warning line, once in each period of it, for all nodes,
  whichever way it got there:

    * a call the budget gate stops, or lets go at the line
      (`MishkaAutomation.AI.Hooks.BudgetGate`);
    * a start that is refused (`MishkaAutomation.AI.Hooks.BudgetStart`);
    * a call whose cost reaches the cap (`MishkaAutomation.AI.Hooks.BudgetGate.Release`);
    * a cap set at or under what is spent already (`MishkaAutomation.Resources.Notifiers.TellHeld`).

  `mark/2` writes the period on the budget (`MishkaAutomation.Budget :told`, one query) and answers
  whether it was the first to; a cap changed in between is not marked. `tell/2` then says it: the
  telemetry below, a line of the site's log (`MishkaAutomation.Run.SiteLines`), the bell or the card (`MishkaAutomation.Spend.Alert`), and the event
  `"automation:budget:held"` or `"automation:budget:near"` (`MishkaAutomation.Events`) with
  `%{budget:, site_id:, spent:, share:}`. A changed cap is told of again.

  ## Telemetry

  `[:mishka_cms, :automation_budget, :held]` and `[:mishka_cms, :automation_budget, :near]`
  (`event/1`), measurement `:share` (percent of the cap), metadata `:site_id`, `:budget_id`,
  `:scope`, `:period`.
  """

  require Ash.Expr

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias MishkaAutomation.{Budget, Events, Spend}
  alias MishkaAutomation.Run.SiteLines
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.{Alert, State}
  alias MishkaInstaller.Event.Hook

  @events %{
    held: [:mishka_cms, :automation_budget, :held],
    near: [:mishka_cms, :automation_budget, :near]
  }
  @fields %{held: :held_told_for, near: :near_told_for}

  @typedoc "What is told of a budget: it is held, or at its warning line."
  @type moment :: :held | :near

  @doc "The telemetry event of a budget held (`:held`) or at its line (`:near`)."
  @spec event(moment()) :: [atom()]
  def event(moment), do: Map.fetch!(@events, moment)

  @doc """
  Marks `budget` as told of for its period; whether this caller is the first to. No query when the
  budget as it was read is marked already.
  """
  @spec mark(moment(), Budget.t()) :: boolean()
  def mark(moment, %{site_id: site_id, cap: cap} = budget) do
    period = period(budget)
    field = Map.fetch!(@fields, moment)

    case Map.fetch!(budget, field) do
      ^period -> false
      _another_or_none -> marked(budget, field, period, site_id, cap)
    end
  end

  defp marked(budget, field, period, site_id, cap) do
    budget
    |> Ash.Changeset.for_update(:told, %{field => period},
      tenant: site_id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.Changeset.filter(
      Ash.Expr.expr(
        cap == ^cap and (is_nil(^Ash.Expr.ref(field)) or ^Ash.Expr.ref(field) != ^period)
      )
    )
    |> Ash.update()
    |> case do
      {:ok, _marked} -> true
      {:error, %Invalid{errors: [%StaleRecord{}]}} -> false
    end
  end

  @doc "Tells the people and the plugins of a budget marked by `mark/2`, outside its transaction."
  @spec tell(moment(), %{
          budget: Budget.t(),
          site_id: String.t(),
          spent: Decimal.t(),
          share: integer()
        }) :: :ok
  def tell(moment, %{budget: budget, site_id: site_id, share: share} = data) do
    budget =
      Ash.load!(budget, [:name, :workflow, :project, :team], tenant: site_id, authorize?: false)

    data = %{data | budget: budget}

    :telemetry.execute(event(moment), %{share: share}, %{
      site_id: site_id,
      budget_id: budget.id,
      scope: budget.scope,
      period: budget.period
    })

    SiteLines.budget(moment, data)
    Alert.tell(moment, data)
    fire(moment, data)
    :ok
  end

  defp fire(:held, data), do: Hook.call(Events.budget_held(), data)
  defp fire(:near, data), do: Hook.call(Events.budget_near(), data)

  @doc """
  Marks and tells each of `budgets` that spent its cap. Each has `spent` loaded
  (`MishkaAutomation.Spend.standing/1`).
  """
  @spec held([Budget.t()]) :: :ok
  def held(budgets) do
    for %{spent: spent, cap: cap, site_id: site_id} = budget <- untold(budgets),
        mark(:held, budget) do
      share = State.share(spent, cap)
      tell(:held, %{budget: budget, site_id: site_id, spent: spent, share: share})
    end

    :ok
  end

  @doc """
  Those of `budgets`, `spent` loaded, that spent their cap and are not told of in their period. A cap
  of 0 is what somebody chose, so nobody is told that it is reached.
  """
  @spec untold([Budget.t()]) :: [Budget.t()]
  def untold(budgets),
    do: Enum.filter(budgets, &(spent?(&1) and &1.held_told_for != period(&1)))

  defp spent?(%{spent: spent, cap: cap}),
    do: Decimal.gt?(cap, 0) and Decimal.compare(spent, cap) != :lt

  @doc """
  Tells of the budgets `subject` counts against (a usage row, as `MishkaAutomation.Spend.applies/2`
  takes it) that its cost brought to their cap. One query; none on a site with Budget off, or for a
  call that cost nothing.
  """
  @spec reached(map()) :: :ok
  def reached(%{site_id: site_id, cost: cost} = subject) do
    if Decimal.gt?(cost, 0) and Installed.budget_on?(site_id),
      do: subject |> Spend.standing() |> held(),
      else: :ok
  end

  @doc """
  Tells of `budget` when its cap is spent as it is set: read again, with what it spent, in one
  query; none on a site with Budget off.
  """
  @spec set(Budget.t()) :: :ok
  def set(%{id: id, site_id: site_id}) do
    if Installed.budget_on?(site_id),
      do: site_id |> Spend.standing([id]) |> held(),
      else: :ok
  end

  defp period(%{site_id: site_id, period: period}),
    do: Spend.days(site_id, {period, Spend.today(site_id)}).first
end
