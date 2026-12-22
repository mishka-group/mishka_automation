# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitBudget do
  @moduledoc """
  The budget wait of `MishkaAutomation.Wait` (#287): a step whose model call a held budget, or a
  provider's cap that asks with a card, had no room for waits (`purpose: :budget`, kind `:timer`),
  and its run keeps its place, its data and what it already paid for.

  It keeps what gives it room again (`held_by_id`: the budget's or the provider's id, with no
  foreign key, since either may be deleted while it waits), what the call may cost
  (`held_amount`), and how much of its run's time limit was left (`run_left_ms`). Time held does
  not count against that limit: when the wait ends, the run's limit is at least that far away
  again (`MishkaAutomation.Resources.Changes.EmitWaitEnded`). Only the time limit of its own group
  ends it (`until`), as it ends a person's card.

  `:release` ends it once there is room: its run goes on at the same step, the same visit and the
  same attempt, and the step's call passes the budget gate again. `:release_held` finds the ones
  there is room for, every minute and at once after a change
  (`MishkaAutomation.Resources.Actions.ReleaseBudgetHeld`), so a new day or month needs no job of its
  own.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer, AshOban]

  postgres do
    custom_indexes do
      # the open budget waits of what holds them, the oldest run first
      index [:site_id, :held_by_id, :run_id, :id],
        name: "mishka_automation_waits_open_budget_index",
        where: "state = 'open' AND purpose = 'budget'",
        all_tenants?: true
    end
  end

  oban do
    scheduled_actions do
      schedule :release_held, "* * * * *" do
        action :release_held
        queue(:automation)
        worker_module_name(MishkaAutomation.Engine.Workers.ReleaseBudgetHeld)
      end
    end
  end

  actions do
    action :release_held, :integer do
      description "Every minute, and at once after a budget or a provider's cap changed: the oldest runs that wait for room go on, as many as fit. Answers how many."
      run MishkaAutomation.Resources.Actions.ReleaseBudgetHeld
    end

    update :release do
      description "What held the call has room again: its run goes on, and the call passes the budget gate once more."
      require_atomic? false
      change filter(expr(state == :open and purpose == :budget))
      change set_attribute(:state, :answered)
      change set_attribute(:answered_at, &DateTime.utc_now/0)
      change set_attribute(:answer, %{"budget" => "room"})
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
    end
  end

  attributes do
    attribute :held_by_id, :uuid do
      public? true

      description "On a budget wait: the budget, or the model provider at its cap, that had no room for the call."
    end

    attribute :held_amount, :decimal do
      public? true

      description "On a budget wait: the most its call may cost, in US dollars, by which it is let go once there is room."
    end

    attribute :run_left_ms, :integer do
      public? true
      constraints min: 0

      description "On a budget wait: what was left of its run's time limit when it began to wait; nil for a run with no limit."
    end
  end
end
