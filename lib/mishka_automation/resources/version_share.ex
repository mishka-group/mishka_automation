# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.VersionShare do
  @moduledoc """
  A version of a workflow that takes a share of its runs beside the live one (#342,
  `MishkaAutomation.Learning.Share`): which version, on how many of a hundred runs, beside which live
  version, and how it ended.

    * `:start` makes the draft a version that is not live (`MishkaAutomation.Version`, `candidate`) and lets it
      take `share` of the runs that start from then on. One at a time for a workflow. Whoever may publish the
      workflow starts it, and says yes to its steps that cannot be taken back (`acts`) and to a step that never ran
      in shadow (`unshadowed`).
    * `:take_back` ends it, with a reason; the runs that are going end on their version. The engine takes one
      back by itself (`:look` each minute).
    * `:pass_over` says that the draft goes on without a share of the runs, because they would take too long.

  Nothing goes live here: a publish does that, and ends it (`:ended`). Who may read the workflow reads it.
  Changes are told on `automation:version_share:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.Resources.Changes.{PassOver, StartShare}
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @people [
    :start,
    :master_start,
    :pass_over,
    :master_pass_over,
    :take_back,
    :master_take_back
  ]

  postgres do
    table "mishka_automation_version_shares"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :version, on_delete: :delete
      reference :beside, on_delete: :delete
      reference :by, on_delete: :nilify
      reference :ended_by, on_delete: :nilify
    end

    identity_wheres_to_sql one_running: "state = 'running'"

    custom_indexes do
      index [:workflow_id, :inserted_at], all_tenants?: true
      index [:version_id], where: "version_id IS NOT NULL", all_tenants?: true
      index [:beside_id], all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:ended_by_id], where: "ended_by_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :look do
        action :look
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :running)
        queue(:automation)
        scheduler_queue(:automation)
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

        worker_module_name(MishkaAutomation.Learning.Workers.Share)
        scheduler_module_name(MishkaAutomation.Learning.Schedulers.Share)
      end
    end
  end

  actions do
    read :read do
      description "The versions that took a share of a workflow's runs: the share, how it ended, why and by whom. Filter by `workflow_id`."
      primary? true
      pagination offset?: true, keyset?: true, default_limit: 25, required?: false
    end

    read :engine_read do
      description "The shares of every site, for the engine's looks."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :start do
      description "Lets the workflow's draft take `share` (5, 10, 25 or 50) of a hundred new runs, as a version that is not live, for whoever may publish it. `acts: true` says yes to its steps that cannot be taken back, `unshadowed: true` to a changed step that did not run in shadow."
      accept [:workflow_id, :share]
      argument :acts, :boolean, default: false
      argument :unshadowed, :boolean, default: false
      validate {TenantContext, require_master: false}
      change StartShare
      change relate_actor(:by)
    end

    create :master_start do
      description "Lets a workflow's draft take a share of the new runs on the site `site_id`: a master."
      accept [:workflow_id, :share, :site_id]
      argument :acts, :boolean, default: false
      argument :unshadowed, :boolean, default: false
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change StartShare
      change relate_actor(:by)
    end

    create :pass_over do
      description "Says that the workflow's draft goes on without a share of the runs, because so few would take too long."
      accept [:workflow_id]
      validate {TenantContext, require_master: false}
      change PassOver
      change relate_actor(:by)
    end

    create :master_pass_over do
      description "Says that a draft goes on without a share of the runs, on the site `site_id`: a master."
      accept [:workflow_id, :site_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change PassOver
      change relate_actor(:by)
    end

    update :take_back do
      description "Puts every new run on the live version again, with why; the runs that are going end on their version."
      require_atomic? false
      accept [:why]
      validate present(:why)
      validate {TenantContext, require_master: false}
      change filter(expr(state == :running))
      change set_attribute(:state, :taken_back)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change relate_actor(:ended_by)
      change after_action(&Share.cleared/3)
    end

    update :master_take_back do
      description "Puts every new run on the live version again, on any site: a master."
      require_atomic? false
      accept [:why]
      multitenancy :bypass
      validate present(:why)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change filter(expr(state == :running))
      change set_attribute(:state, :taken_back)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change relate_actor(:ended_by, allow_nil?: true)
      change after_action(&Share.cleared/3)
    end

    update :look do
      description "Reads what the runs of both versions came to and takes this one back when it does harm: the engine's own."
      require_atomic? false
      accept []

      change after_transaction(fn _changeset, result, _context ->
               with {:ok, share} <- result, do: Share.look(share)
               result
             end)
    end

    update :moved do
      description "Tells the pages that show it that its runs came to something new since the look before: the engine's own."
      accept []
      argument :at, :utc_datetime_usec, allow_nil?: false
      change filter(expr(state == :running))
      change set_attribute(:updated_at, arg(:at))
    end

    update :taken_back do
      description "The engine takes it back by itself, with why."
      require_atomic? false
      accept [:why]
      change filter(expr(state == :running))
      change set_attribute(:state, :taken_back)
      change set_attribute(:by_itself, true)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change after_action(&Share.cleared/3)
    end

    update :ended do
      description "A publish ended it: its version went live, or another one did."
      accept [:state, :why]
      change filter(expr(state == :running))
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    policy action([:engine_read, :look, :moved, :taken_back, :ended]) do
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
      authorize_if {ProjectRole, role: :publisher, through: [:workflow]}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:version_share"

    publish_all :create, [:site_id, "changed"]
    publish :take_back, [:site_id, "changed"]
    publish :master_take_back, [:site_id, "changed"]
    publish :moved, [:site_id, "changed"]
    publish :taken_back, [:site_id, "changed"]
    publish :ended, [:site_id, "changed"]
  end

  validations do
    validate attribute_in(:share, [5, 10, 25, 50]),
      message: "Pick 5, 10, 25 or 50 of a hundred runs."
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :share, :integer do
      allow_nil? false
      public? true
      default 5
      description "On how many of a hundred runs."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :taken_back, :live, :over, :passed_over]

      description "`live`: its version was published. `over`: another one was. `passed_over`: a person went on without it."
    end

    attribute :why, :string do
      public? true
      constraints max_length: 500
    end

    attribute :by_itself, :boolean do
      allow_nil? false
      public? true
      default false
      description "The engine took it back, not a person."
    end

    attribute :acts, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "The steps that cannot be taken back, by name, a person said yes to."
    end

    attribute :mark, :string do
      constraints max_length: 64

      description "Names the draft that was passed over (`MishkaAutomation.Learning.Share.mark/1`)."
    end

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
      public? true
      description "The version that takes the share; none for one that was passed over."
    end

    belongs_to :beside, MishkaAutomation.Version do
      allow_nil? false
      public? true
      description "The live version it stands beside."
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
    end

    belongs_to :ended_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
    end
  end

  identities do
    identity :one_running, [:workflow_id],
      where: expr(state == :running),
      message: "A version of this workflow takes a share of its runs already."
  end
end
