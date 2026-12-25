# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PromptShadow do
  @moduledoc """
  A step of a workflow's draft that runs in shadow beside the live version (#339,
  `MishkaAutomation.Learning.Shadow`): the words it asks its model with (`step`, named by `mark`), the
  live version it stands beside, how many runs it is asked for (`wanted`), and how it ended.

  A person who edits the workflow starts one (`:start`), one a step at a time, and stops it (`:stop`).
  While it runs, the `:look` trigger asks for the runs of the last minute. What each run came to is a
  `MishkaAutomation.PromptShadowAnswer`, counted here.

  Who may read the workflow reads it. Changes are told on `automation:prompt_shadow:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

  alias MishkaAutomation.Learning.Shadow
  alias MishkaAutomation.Resources.Changes.StartShadow
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @people [:start, :master_start, :stop, :master_stop]

  postgres do
    table "mishka_automation_prompt_shadows"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :version, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    identity_wheres_to_sql one_running: "state = 'running'"

    custom_indexes do
      index [:workflow_id, :inserted_at], all_tenants?: true
      index [:version_id], all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :look do
        action :look
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :running)
        queue(:knowledge_eval)
        scheduler_queue(:automation)
        worker_priority(5)
        scheduler_cron("* * * * *")
        lock_for_update?(false)
        max_attempts(1)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Learning.Workers.Shadow)
        scheduler_module_name(MishkaAutomation.Learning.Schedulers.Shadow)
      end
    end
  end

  actions do
    read :read do
      description "The shadow runs of the prompts of the workflows a person may read, with how many answers passed on both sides."
      primary? true
      pagination offset?: true, keyset?: true, default_limit: 25, required?: false
    end

    read :engine_read do
      description "The shadows of every site, for the engine's looks."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :start do
      description "Runs a changed step of a workflow's draft beside the live version for the next `wanted` runs, for whoever edits the workflow. The live answers stay the ones that count; each run asks the model once more."
      accept [:workflow_id, :step_id, :wanted]
      validate {TenantContext, require_master: false}
      change StartShadow
      change relate_actor(:by)
    end

    create :master_start do
      description "Runs a changed step of a draft beside the live version on the site `site_id`: a master."
      accept [:workflow_id, :step_id, :wanted, :site_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change StartShadow
      change relate_actor(:by)
    end

    update :stop do
      description "Ends a shadow of the person's own site before its runs are full; what it found stays."
      accept []
      validate {TenantContext, require_master: false}
      change filter(expr(state == :running))
      change set_attribute(:state, :stopped)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :master_stop do
      description "Ends a shadow of any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change filter(expr(state == :running))
      change set_attribute(:state, :stopped)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :look do
      description "Asks the draft's step for the runs that came since: the engine's own."
      require_atomic? false
      accept []

      change after_transaction(fn _changeset, result, _context ->
               with {:ok, shadow} <- result, do: Shadow.look(shadow)
               result
             end)
    end

    update :counted do
      description "Says that more runs were compared: the engine's own."
      accept []
      change filter(expr(state == :running))
      change set_attribute(:looked_at, &DateTime.utc_now/0)
    end

    update :ended do
      description "Keeps how it ended by itself, and why: the engine's own."
      accept [:state, :why]
      change filter(expr(state == :running))
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    policy action([:engine_read, :look, :counted, :ended]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action(@people) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:workflow]}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:prompt_shadow"

    publish_all :create, [:site_id, "changed"]
    publish :stop, [:site_id, "changed"]
    publish :master_stop, [:site_id, "changed"]
    publish :counted, [:site_id, "changed"]
    publish :ended, [:site_id, "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :step_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
      description "The step of the workflow, by its id."
    end

    attribute :step_name, :string do
      public? true
      constraints max_length: 200
    end

    attribute :step, :map do
      allow_nil? false
      description "What the draft asks its model with: the step's type and settings."
    end

    attribute :mark, :string do
      allow_nil? false
      constraints max_length: 64

      description "What names the step as it was written then (`MishkaAutomation.Evals.Trial.mark/1`)."
    end

    attribute :number, :integer do
      allow_nil? false
      public? true
      description "The number the draft gets once it is published."
    end

    attribute :wanted, :integer do
      allow_nil? false
      public? true
      default 20
      constraints min: 1, max: 200
      description "For how many runs of the live version it runs."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :done, :stopped]
    end

    attribute :why, :string do
      public? true
      constraints max_length: 500
      description "Why it stopped by itself; nil when it is done or a person stopped it."
    end

    attribute :looked_at, :utc_datetime_usec, public?: true
    attribute :finished_at, :utc_datetime_usec, public?: true

    timestamps(public?: true)
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true

    belongs_to :version, MishkaAutomation.Version do
      allow_nil? false
      public? true
      description "The live version it stands beside."
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
    end

    has_many :answers, MishkaAutomation.PromptShadowAnswer do
      public? true
      destination_attribute :shadow_id
    end
  end

  aggregates do
    count :asked, :answers, public?: true

    count :compared, :answers do
      public? true
      filter expr(live != :unknown and draft != :unknown)
    end

    count :draft_passed, :answers do
      public? true
      filter expr(live != :unknown and draft == :pass)
    end

    count :live_passed, :answers do
      public? true
      filter expr(live == :pass and draft != :unknown)
    end

    count :worse, :answers do
      public? true
      filter expr(live == :pass and draft == :fail)
    end

    count :better, :answers do
      public? true
      filter expr(live == :fail and draft == :pass)
    end

    sum :cost, :answers, :cost, public?: true
  end

  identities do
    identity :one_running, [:workflow_id, :step_id],
      where: expr(state == :running),
      message: "It runs in shadow already."
  end
end
