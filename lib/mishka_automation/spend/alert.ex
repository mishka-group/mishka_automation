# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Alert do
  @moduledoc """
  Who hears that a budget is spent or near its line (#272), in the bell: whoever set it, and for a
  workflow's budget the workflow's owner; with neither, everyone on the site who holds all of
  Automation and so may raise it.

  The budget gate tells it once a period, whatever node stopped the call
  (`MishkaAutomation.AI.Hooks.BudgetGate`), after its transaction. Each notice links the budget's
  form, and has a switch on Settings and one of each person's own
  (`MishkaAutomation.Hooks.NoticeSettings`): `automation:budget:held` and
  `automation:budget:near`.

  Two reads, the budget's name and its workflow, then the notices' insert or job.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Spend.Page, as: Money
  alias MishkaAutomationWeb.{Routes, Trust.Budgets.Cells}

  @all "admin:dashboard:automation:*"

  @notices %{
    held: {"automation:budget:held", gettext_noop("A budget is spent"), :error},
    near: {"automation:budget:near", gettext_noop("A budget is near its limit"), :warn}
  }

  @doc "Tells the people of `budget` that it is `:held` or `:near` its line, once `spent` is spent."
  @spec tell(:held | :near, map()) :: :ok
  def tell(moment, %{budget: budget, spent: spent, site_id: site_id}) do
    {type, title, severity} = Map.fetch!(@notices, moment)
    budget = Ash.load!(budget, [:name, :workflow], tenant: site_id, authorize?: false)

    MishkaCmsCore.Notify.deliver(
      %{
        type: type,
        title: title,
        body: body(moment, budget, spent),
        icon: "hero-banknotes",
        severity: severity,
        link: Routes.trust_path(budget: budget.id),
        source: "mishka_automation",
        metadata: %{"budget_id" => budget.id}
      },
      [site_id: site_id] ++ people(budget)
    )

    :ok
  end

  defp people(budget) do
    case Enum.uniq(for id <- [budget.set_by_id, owner(budget)], is_binary(id), do: id) do
      [] -> [tenant_permissions: @all]
      ids -> [users: ids]
    end
  end

  defp owner(%{workflow: %{owner_id: id}}), do: id
  defp owner(_not_a_workflow), do: nil

  defp body(:held, budget, _spent),
    do:
      plain("default", held(budget.period),
        name: Cells.name_of(budget),
        cap: Cells.cap(budget.cap)
      )

  defp body(:near, budget, spent),
    do:
      plain("default", near(budget.period),
        name: Cells.name_of(budget),
        spent: Money.money(spent),
        cap: Cells.cap(budget.cap)
      )

  defp held(:month),
    do:
      gettext_noop(
        "{$name}: its budget of {$cap} a month is spent. Its model calls stop until the budget is raised or the month ends."
      )

  defp held(:day),
    do:
      gettext_noop(
        "{$name}: its budget of {$cap} a day is spent. Its model calls stop until the budget is raised or the day ends."
      )

  defp near(:month), do: gettext_noop("{$name}: {$spent} of {$cap} a month is spent.")
  defp near(:day), do: gettext_noop("{$name}: {$spent} of {$cap} a day is spent.")
end
