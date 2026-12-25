# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SpendHold do
  @moduledoc """
  The worst case of one model call still in flight (#272), so calls sent at once near a cap never
  pass it together, whichever node sends them: a call's cost reaches the day lines
  (`MishkaAutomation.UsageDay`) only once it answered, and until then its hold counts instead.

  `amount` is the call's worst case in US dollars; `workflow_id`, `project_id`, `team_id` and
  `person_id` say what it counts against, the same columns a day line has, `run_id` its run, `groups`
  the groups of the run with a budget of their own and `provider_id` its provider. `until` is the longest the call may take: past it the hold
  counts for nothing, so a call whose node was killed holds its part only that long.

  Written by the budget gate alone (`MishkaAutomation.Spend.InFlight`): `:hold` in the
  transaction that holds the locks of the call's budgets, `:release` once the call ended, and
  `:forget` each hour for the holds past `until` that nobody released. No actor reads or writes
  one, and a hold is not announced.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  @system [:hold, :release, :engine_read, :forget]

  postgres do
    table "mishka_automation_spend_holds"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:site_id, :until], all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :forget do
        action :forget
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(until <= now())
        queue(:automation)
        worker_priority(3)
        scheduler_cron("37 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.SpendHold.Workers.Forget)
        scheduler_module_name(MishkaAutomation.SpendHold.Schedulers.Forget)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The `:forget` trigger's read: every site's holds when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :hold do
      description "Holds the worst case of a call about to be sent."

      accept [
        :amount,
        :until,
        :workflow_id,
        :project_id,
        :team_id,
        :person_id,
        :run_id,
        :groups,
        :provider_id
      ]

      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end

    destroy :release do
      description "Lets the hold of a call that ended go."
    end

    destroy :forget do
      description "Forgets a hold whose call never came back (`:forget`)."
    end
  end

  policies do
    bypass [action(@system), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy always() do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :amount, :decimal do
      allow_nil? false
      constraints greater_than: 0
      description "The most the call may cost, in US dollars."
    end

    attribute :until, :utc_datetime_usec do
      allow_nil? false
      description "When it stops counting, whatever became of its call."
    end

    attribute :workflow_id, :uuid
    attribute :project_id, :uuid
    attribute :team_id, :uuid
    attribute :person_id, :uuid
    attribute :run_id, :uuid

    attribute :groups, {:array, :string} do
      allow_nil? false
      default []
      description "The groups of its run with a budget of their own it counts against."
    end

    attribute :provider_id, :uuid
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
    end
  end
end
