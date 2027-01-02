# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalFullRun do
  @moduledoc """
  One run of every eval suite of a site (#329): "Run every suite" on the Evals page, and each
  night. It asks its suites one after the other, so a site never runs more than one of them for it,
  and the runs they make (`MishkaAutomation.EvalRun`, `full_run_id`) are its result: how many
  examples pass, what they cost and how long they took are the sums of those runs, counted when it
  is read, as the person who reads it. A person who may not read a part finds none of its numbers
  in the sum.

  `suite_ids` are the suites it began with, in the order it asks them: those that have an
  example; at night, only those that run each night. `:advance` asks the next
  one, or ends it when none is left. It is called when a run of one of its suites ends, and
  every five minutes for one whose server went away; called twice it does nothing twice. A suite
  that could not run, or that a person stopped, does not hold the others.

  A site has one that runs at a time. Whoever may write Evals starts it, with the suites they may
  run, and stops it: the suites that finished keep their result, and the others the result of
  their last run. Changes are broadcast on `automation:eval_full_run:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Evals.FullRuns
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @write ["admin:dashboard:automation:evals:write", "admin:api:automation:evals:write"]
  @read ["admin:dashboard:automation:evals", "admin:api:automation:evals"] ++ @write
  @system [:engine_read, :night, :advance]
  @sums [
    :by,
    :cases,
    :passing,
    :no_result,
    :worse,
    :cost,
    :unpriced,
    :ms,
    :ran,
    :ended,
    :could_not,
    :reused,
    current: [suite: [:shown_name]]
  ]
  @of_trial [:ended, :cost, :unpriced, current: [suite: [:shown_name]]]

  postgres do
    table "mishka_automation_eval_full_runs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:inserted_at]
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql one_running: "state = 'running'"
  end

  oban do
    triggers do
      trigger :advance do
        action :advance
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :running)
        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Evals.Workers.Advance)
        scheduler_module_name(MishkaAutomation.Evals.Schedulers.Advance)
      end
    end
  end

  actions do
    read :read do
      description "The full runs of the person's own site, with the sums of the runs they may read."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :newest do
      description "The newest full run of the site, running or over, with its sums and the run that runs now."
      get? true
      filter expr(why != "model")

      prepare build(sort: [inserted_at: :desc], limit: 1, load: @sums)
    end

    read :master_newest do
      description "The newest full run of each site that has one, the newest first, with its site, its sums and the run that runs now: a master on All sites."
      multitenancy :bypass_all
      filter expr(why != "model")
      validate {TenantContext, require_master: true}

      prepare build(
                distinct: [:site_id],
                distinct_sort: [inserted_at: :desc],
                sort: [inserted_at: :desc],
                load: [:site | @sums]
              )

      pagination offset?: true,
                 countable: false,
                 default_limit: 10,
                 max_page_size: 50,
                 required?: false
    end

    read :newest_trial do
      description "The newest trial of a model on many suites of the site, running or over, with the run that runs now."
      get? true
      filter expr(why == "model")

      prepare build(sort: [inserted_at: :desc], limit: 1, load: @of_trial)
    end

    read :master_newest_trial do
      description "The newest trial of a model on the suites of each site that has one, the newest first, with its site: a master on All sites."
      multitenancy :bypass_all
      filter expr(why == "model")
      validate {TenantContext, require_master: true}

      prepare build(
                distinct: [:site_id],
                distinct_sort: [inserted_at: :desc],
                sort: [inserted_at: :desc],
                load: [:site | @of_trial]
              )
    end

    read :engine_read do
      description "The trigger's read: every site's full runs when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :start do
      description "Runs every suite of the person's own site they may run, one after the other (Run every suite)."
      accept []
      validate {TenantContext, require_master: false}
      change set_attribute(:why, "hand")
      change relate_actor(:by)
      change FullRuns.Start
    end

    create :master_start do
      description "Runs every suite of the site a master names, one after the other."
      accept [:site_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:why, "hand")
      change relate_actor(:by)
      change FullRuns.Start
    end

    create :try_model do
      description "Tries another model on the suites a person names of their own site, one after the other (Try a model), and switches no model. On one example in five with `share` `fifth`, on the steps of one `job` alone when named, for `cap` US dollars at most together."
      accept [:suite_ids]
      argument :model, :uuid, allow_nil?: false
      argument :job, :string, constraints: [max_length: 80]
      argument :share, :atom, constraints: [one_of: [:all, :fifth]], default: :all
      argument :cap, :decimal, allow_nil?: false, constraints: [min: 0, max: 1000]
      validate {TenantContext, require_master: false}
      change set_attribute(:why, "model")
      change relate_actor(:by)
      change FullRuns.TryModel
      change FullRuns.Start
    end

    create :master_try_model do
      description "Tries another model of the site a master names on suites of that site, and switches no model."
      accept [:site_id, :suite_ids]
      argument :model, :uuid, allow_nil?: false
      argument :job, :string, constraints: [max_length: 80]
      argument :share, :atom, constraints: [one_of: [:all, :fifth]], default: :all
      argument :cap, :decimal, allow_nil?: false, constraints: [min: 0, max: 1000]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change set_attribute(:why, "model")
      change relate_actor(:by)
      change FullRuns.TryModel
      change FullRuns.Start
    end

    create :night do
      description "Runs the suites of a site that run each night: the nightly schedule's own."
      accept []
      change set_attribute(:why, "night")
      change FullRuns.Start
    end

    update :advance do
      description "Asks the next suite once the one before ended, or ends the full run: its job's own."
      require_atomic? false
      accept []
      change FullRuns.Advance
    end

    update :stop do
      description "Stops the full run of the person's own site: the suites that finished keep their result."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change FullRuns.Stop
    end

    update :master_stop do
      description "Stops the full run of any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change FullRuns.Stop
    end
  end

  policies do
    bypass [action(@system), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action_type([:create, :update]) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:eval_full_run"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :why, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
      description "What started it: `hand`, `night`, or `model` for the trial of another model."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :done, :stopped]
    end

    attribute :suite_ids, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      description "The suites it asks, in order."
    end

    attribute :asked_for, :map do
      public? true
      default %{}

      description "What a trial tries on each suite: the `model`, one `job`, the `share` of the examples, and the `cap`."
    end

    attribute :finished_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who started it; nil when the night did."
    end

    has_many :runs, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :full_run_id
      description "The runs its suites made for it."
    end

    has_one :current, MishkaAutomation.EvalRun do
      public? true
      read_action :everywhere
      destination_attribute :full_run_id
      from_many? true
      filter expr(state == :running)
      sort started_at: :desc
      description "The run that runs now, if one does."
    end
  end

  calculations do
    calculate :unpriced,
              :boolean,
              expr(exists(runs, state != :running and unpriced)) do
      public? true

      description "Whether a call of one of its runs has no full price, so `cost` is less than it cost."
    end
  end

  aggregates do
    count :ran, :runs do
      public? true
      filter expr(state == :done)
      description "How many of its suites finished."
    end

    count :ended, :runs do
      public? true

      filter expr(
               state != :running and not replaced and why != "fallback" and
                 (why != "baseline" or state != :done)
             )

      description "How many of its suites had their turn: finished, could not run, or were stopped."
    end

    count :could_not, :runs do
      public? true
      filter expr(state == :failed and why != "fallback")
      description "How many of its suites could not run, so nothing says they pass."
    end

    sum :cases, :runs, :ran do
      public? true
      default 0
      filter expr(state in [:done, :stopped] and not replaced)
      description "How many examples ran, those of a suite that was stopped as well."
    end

    sum :passing, :runs, :passing do
      public? true
      default 0
      filter expr(state in [:done, :stopped] and not replaced)
    end

    sum :no_result, :runs, :no_result do
      public? true
      default 0
      filter expr(state in [:done, :stopped] and not replaced)
    end

    sum :reused, :runs, :reused do
      public? true
      default 0
      filter expr(state in [:done, :stopped] and not replaced)
      description "How many of them were not asked again, as nothing they depend on changed."
    end

    sum :worse, :runs, :worse do
      public? true
      default 0
      filter expr(state == :done)
    end

    sum :cost, :runs, :cost do
      public? true
      filter expr(state != :running)
    end

    sum :ms, :runs, :ms do
      public? true
      default 0
      filter expr(state in [:done, :stopped])
    end
  end

  identities do
    identity :one_running, [:state],
      where: expr(state == :running),
      message: "Every suite is running already, or a model is being tried."
  end
end
