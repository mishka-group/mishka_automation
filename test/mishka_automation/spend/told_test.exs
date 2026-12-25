# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.ToldTest do
  @moduledoc """
  A budget's people hear that it is held once in its period, whichever way it becomes held: a cap
  set or lowered to what is spent already, or a call whose cost reaches it. A change of another
  field tells nobody again, a changed cap does, and a mark written while a form was open is cleared
  with the cap. A site with Budget off is told nothing.
  """
  # Budget is switched off for the site through the node's settings memory.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.{Budget, Scope}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.{State, Told}
  alias MishkaCmsCore.Notify.Notification

  require Ash.Query

  setup :automation_site

  setup do
    %{told: watch_telemetry([Told.event(:held)])}
  end

  defp heard(ctx, user) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id and type == "automation:budget:held")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  defp change!(ctx, budget, params) do
    {:ok, changed} =
      Budget
      |> Ash.get!(budget.id, tenant: ctx.site.id, authorize?: false)
      |> Scope.update(:change, params, ctx.admin)

    changed
  end

  defp assert_told(%{told: ref}, %{id: id}),
    do: assert_received({[:mishka_cms, :automation_budget, :held], ^ref, _, %{budget_id: ^id}})

  defp refute_told(%{told: ref}),
    do: refute_received({[:mishka_cms, :automation_budget, :held], ^ref, _, _})

  test "a cap set to what is spent already tells whoever set it at once", ctx do
    usage!(ctx.site, cost: "5.00")
    budget = budget!(ctx.site, cap: 5, actor: ctx.admin)

    assert_told(ctx, budget)
    assert [_once] = heard(ctx, ctx.admin)
  end

  test "a person's cap of 0 is what somebody chose: nobody is told, and it is all used", ctx do
    person = create_user_with_permissions!([], site_id: ctx.site.id)

    budget =
      budget!(ctx.site, scope: :person, scope_id: person.id, cap: 0, actor: ctx.admin)

    change!(ctx, budget, %{why: "They only read"})
    refute_told(ctx)
    assert heard(ctx, ctx.admin) == []
    assert State.share(Decimal.new(0), budget.cap) == 100

    assert {:error, %Ash.Error.Invalid{}} =
             Scope.create(
               Budget,
               :set,
               %{scope: :site, period: :month, cap: 0},
               ctx.admin,
               ctx.site.id
             )
  end

  test "a cap lowered under what is spent tells once; a call after it tells nobody again", ctx do
    budget = budget!(ctx.site, cap: 10, actor: ctx.admin)
    usage!(ctx.site, cost: "5.00")
    refute_told(ctx)

    change!(ctx, budget, %{cap: 4})
    assert_told(ctx, budget)
    usage!(ctx.site, cost: "0.50")
    change!(ctx, budget, %{cap: 4, why: "The release week"})
    refute_told(ctx)
    assert [_once] = heard(ctx, ctx.admin)

    change!(ctx, budget, %{cap: 3})
    assert_told(ctx, budget)
  end

  test "a call whose cost reaches the cap tells of each budget it fills, once", ctx do
    id = ctx.admin.id
    site = budget!(ctx.site, cap: 5, actor: ctx.admin)
    person = budget!(ctx.site, scope: :person, scope_id: id, cap: 5, actor: ctx.admin)
    day = budget!(ctx.site, period: :day, cap: 6, actor: ctx.admin)

    usage!(ctx.site, cost: "4.99", person_id: id)
    refute_told(ctx)
    usage!(ctx.site, cost: "0.01", person_id: id)
    for budget <- [site, person], do: assert_told(ctx, budget)
    usage!(ctx.site, cost: "0.02", person_id: id)
    refute_told(ctx)
    usage!(ctx.site, cost: "0.98", person_id: id)
    assert_told(ctx, day)
    refute_told(ctx)
  end

  test "a cap raised from a form opened before it was told of clears what was told", ctx do
    stale = budget!(ctx.site, cap: 5, actor: ctx.admin)
    usage!(ctx.site, cost: "5.00")
    assert_told(ctx, stale)

    assert {:ok, %{held_told_for: nil}} = Scope.update(stale, :change, %{cap: 9}, ctx.admin)
    refute_told(ctx)
    usage!(ctx.site, cost: "4.00")
    assert_told(ctx, stale)
  end

  test "Budget off for the site tells nobody", ctx do
    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Installed.budget(), false, "Not now")
    budget!(ctx.site, cap: 5)
    usage!(ctx.site, cost: "5.00")
    refute_told(ctx)
  end

  test "one query more for a call that cost, none for one that did not", ctx do
    budget!(ctx.site, cap: 100)

    read = fn cost ->
      {_row, tables} = queries(fn -> usage!(ctx.site, cost: cost) end)
      Enum.count(tables, &(&1 == "mishka_automation_budgets"))
    end

    assert read.("0.10") == 1
    assert read.("0") == 0
  end
end
