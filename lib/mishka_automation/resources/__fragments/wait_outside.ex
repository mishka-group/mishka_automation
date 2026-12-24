# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitOutside do
  @moduledoc """
  The wait of a step for something outside its run (`purpose: :outside`, kind `:timer`,
  `MishkaAutomation.Engine.Outside`): `outside_key` names what will answer, `outside_for` says to people
  whom the step waits for, and `outside_type` is the type of the step.

  `:outside_done` ends it with an answer. One that was closed, since its run was stopped or its
  branch is not needed any more, is told to its step type once by `:tell_outside`, right after, and by the
  sweep of every minute when that job was lost.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer, AshOban]

  postgres do
    custom_indexes do
      # the open wait an answer from outside ends
      index [:site_id, :outside_key],
        name: "mishka_automation_waits_open_outside_index",
        where: "state = 'open' AND purpose = 'outside'",
        all_tenants?: true

      # the closed ones whose step type has not heard it
      index [:id],
        name: "mishka_automation_waits_untold_outside_index",
        where: "state = 'cancelled' AND purpose = 'outside' AND NOT outside_told",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :tell_outside do
        action :tell_outside
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :cancelled and purpose == :outside and not outside_told)
        queue(:automation)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.TellOutside)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.TellOutside)
      end
    end
  end

  actions do
    update :outside_done do
      description "What its step waited for outside the run answered: the run goes on at that step."
      require_atomic? false
      accept [:answer]
      change filter(expr(state == :open and purpose == :outside))
      change set_attribute(:state, :answered)
      change set_attribute(:answered_at, &DateTime.utc_now/0)
      emit MishkaAutomation.Engine.Signals, :wait_ended, dynamic?: true
      emit MishkaAutomation.Engine.Signals, :branch_wait_ended, dynamic?: true
      change MishkaAutomation.Resources.Changes.EmitWaitEnded
    end

    update :tell_outside do
      description "Tells the step's type that nobody waits for its answer any more."
      require_atomic? false
      accept []
      change filter(expr(not outside_told))
      change set_attribute(:outside_told, true)
      change MishkaAutomation.Resources.Changes.TellOutside
    end
  end

  attributes do
    attribute :outside_key, :string do
      public? true
      constraints max_length: 300
      description "On a wait for something outside the run: what will answer."
    end

    attribute :outside_for, :string do
      public? true
      constraints max_length: 200

      description "On a wait for something outside the run: whom it waits for, as people read it."
    end

    attribute :outside_type, :string do
      constraints max_length: 80
      description "On a wait for something outside the run: the key of its step's type."
    end

    attribute :outside_told, :boolean do
      allow_nil? false
      default false
      description "Whether the step's type heard that the wait was closed."
    end
  end
end
