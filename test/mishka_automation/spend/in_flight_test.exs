# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.InFlightTest do
  @moduledoc """
  The holds of calls in flight (#258, #272), one row each: a hold counts against what its call
  counts against, whichever node or process wrote it, until it is released or its time is over;
  a process lets go only its own; a hold nobody released is forgotten by its trigger.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.Spend.InFlight
  alias MishkaAutomation.SpendHold

  setup :automation_site

  defp dollars(value), do: Decimal.new("#{value}")

  # The row a call on another node wrote, or one that never came back: no process here holds it.
  defp elsewhere!(site, amount, attrs \\ %{}) do
    SpendHold
    |> Ash.Changeset.for_create(
      :hold,
      Map.merge(
        %{amount: dollars(amount), until: DateTime.add(DateTime.utc_now(), 60)},
        Map.new(attrs)
      ),
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp assert_held(site, budget, amount) do
    held = site.id |> InFlight.held() |> InFlight.against(budget)
    assert Decimal.equal?(held, dollars(amount)), "#{held} is held, not #{amount}"
  end

  test "a hold counts against the budgets its call counts against, and no other", ctx do
    workflow_id = Ecto.UUID.generate()
    person_id = Ecto.UUID.generate()

    site = %{scope: :site, scope_id: nil}
    workflow = %{scope: :workflow, scope_id: workflow_id}
    person = %{scope: :person, scope_id: person_id}
    project = %{scope: :project, scope_id: ctx.project.id}

    elsewhere!(ctx.site, "1.25", workflow_id: workflow_id, project_id: ctx.project.id)
    elsewhere!(ctx.site, "0.75", workflow_id: workflow_id, person_id: person_id)

    assert_held(ctx.site, site, 2)
    assert_held(ctx.site, workflow, 2)
    assert_held(ctx.site, project, "1.25")
    assert_held(ctx.site, person, "0.75")
    assert_held(ctx.site, %{workflow | scope_id: Ecto.UUID.generate()}, 0)

    other = automation_site(%{})
    assert_held(other.site, site, 0)
  end

  test "a process lets go its own hold alone, and a hold of nothing is not kept", ctx do
    site = %{scope: :site, scope_id: nil}
    elsewhere!(ctx.site, 2)

    assert :ok = InFlight.hold(%{site_id: ctx.site.id}, dollars(3), 60_000)
    assert_held(ctx.site, site, 5)
    assert {:ok, ["mishka_automation_spend_holds"]} = queries(&InFlight.release/0)
    assert_held(ctx.site, site, 2)

    assert {:ok, []} = queries(&InFlight.release/0)
    assert :ok = InFlight.hold(%{site_id: ctx.site.id}, dollars(0), 60_000)
    assert {:ok, []} = queries(&InFlight.release/0)
    assert_held(ctx.site, site, 2)
  end

  test "a hold past its time counts for nothing, and its trigger deletes it", ctx do
    budget = budget!(ctx.site, cap: 10)
    late = elsewhere!(ctx.site, 4, until: DateTime.add(DateTime.utc_now(), -1))
    going = elsewhere!(ctx.site, 1)
    assert_held(ctx.site, budget, 1)

    AshOban.Test.schedule_and_run_triggers({SpendHold, :forget}, with_recursion: true)

    kept = SpendHold |> Ash.read!(tenant: ctx.site.id, authorize?: false) |> Enum.map(& &1.id)
    assert kept == [going.id]
    refute late.id in kept
  end

  test "no person reads or writes one, a master included", ctx do
    assert {:ok, []} = Ash.read(SpendHold, actor: ctx.admin, tenant: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             SpendHold
             |> Ash.Changeset.for_create(
               :hold,
               %{amount: dollars(1), until: DateTime.utc_now()},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.create()
  end
end
