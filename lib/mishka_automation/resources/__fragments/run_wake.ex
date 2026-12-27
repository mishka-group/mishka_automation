# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunWake do
  @moduledoc """
  A wake of a bot (#59, `MishkaAutomation.Bots.Wakes`): a run of the workflow the bot runs as, started by
  the bot's own account, named after the bot, with why it woke in `reason`. It waits its turn like a run
  by hand while the bot is busy (`MishkaAutomation.Resources.Changes.StartRun`). Only the system starts
  one.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Changes
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    create :wake_bot do
      description "Wakes a bot: starts a run of its workflow under its account, with the reason."
      accept [:workflow_id, :input, :reason, :started_by_label]
      validate {TenantContext, require_master: false}
      change set_attribute(:started_by_kind, :bot)
      change relate_actor(:started_by)
      change Changes.StartRun
      change Changes.EnqueueAdvance
    end

    update :go_on do
      description "A place of its bot is free: the answered run that waited its turn goes on, its time limit moved by that wait."
      require_atomic? false
      accept []
      change filter(expr(waits_turn))
      change Changes.GoOn
      change {Changes.EnqueueAdvance, successor: true}
    end

    update :forget do
      description "Whoever wrote in a chat asked to be forgotten: an ended run keeps nothing of what started it (`MishkaAutomation.Bots.Forget`)."
      accept []

      change set_attribute(:input, %{})
      change set_attribute(:data, %{})
      change set_attribute(:reason, nil)
      change set_attribute(:started_by_label, nil)
    end
  end

  policies do
    policy action([:wake_bot, :forget]) do
      forbid_if always()
    end
  end

  attributes do
    attribute :turn_since, :utc_datetime_usec do
      public? true

      description "Since when this run of a bot, answered while the bot was at its runs at once, waits its turn to go on; nil once it does."
    end
  end

  calculations do
    calculate :takes_slot,
              :boolean,
              expr(
                state in [:queued, :running] or
                  (state == :waiting and (is_nil(started_by_kind) or started_by_kind != :bot))
              ) do
      public? false

      description "Whether it takes one of its workflow's runs at once: it goes, or it waits and no bot's wake began it."
    end

    calculate :waits_turn, :boolean, expr(state == :waiting and not is_nil(turn_since)) do
      public? false
      description "Whether it is a bot's run that was answered and waits its turn to go on."
    end
  end
end
