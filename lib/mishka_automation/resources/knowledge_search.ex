# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeSearch do
  @moduledoc """
  One search (`MishkaAutomation.Knowledge.search/3`): when, who asked (`by`), through what
  (`caller`: `:page`, `:step`, `:hub`, `:lua`), how (`mode`, `arms`), how many hits, how many the
  plugins dropped, "Looked in", and the run and step that asked. The question is kept for
  `keep_question_days/0` days (30 unless the app env names another,
  `config :mishka_automation, MishkaAutomation.KnowledgeSearch, keep_question_days: 7`), then
  the `:forget` trigger clears it and keeps the numbers; the row itself is deleted after the site's
  "Keep the Knowledge search log for" (365 days unless set) by the nightly `:purge`
  (`MishkaAutomation.Resources.Actions.PurgeSearches`). The Knowledge page's numbers read these
  rows (#233), and its "Read by runs today" lists the searches of run steps
  (`MishkaAutomation.Resources.Fragments.KnowledgeSearchAdmin`); each search kept publishes
  `automation:knowledge_search:<site_id>:logged`.

  A person reads their own searches; a master and a holder of all of Automation read the site's.
  Written only by search.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeSearchAdmin]

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master, OwnRow}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @keep Application.compile_env(:mishka_automation, [__MODULE__, :keep_question_days], 30)
  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]

  @doc "How many days a search's question is kept."
  @spec keep_question_days() :: non_neg_integer()
  def keep_question_days, do: @keep

  postgres do
    table "mishka_automation_knowledge_searches"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
      reference :run, on_delete: :nilify
    end

    custom_indexes do
      index [:inserted_at]

      index [:inserted_at],
        where: "question IS NOT NULL",
        all_tenants?: true,
        name: "mishka_automation_knowledge_searches_kept_index"

      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :forget do
        action :forget
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(question) and inserted_at < ago(^@keep, :day))
        queue(:automation)
        worker_priority(5)
        scheduler_cron("41 3 * * *")
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.ForgetQuestion)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.ForgetQuestion)
      end
    end

    scheduled_actions do
      schedule :purge, "47 3 * * *" do
        action :purge
        queue(:automation)
        priority 5
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Knowledge.Workers.PurgeSearches)
      end
    end
  end

  actions do
    read :read do
      description "The searches of the person's own site they may read."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The searches of every site a master may read."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :list do
      description "The searches of the person's own site they may read, the last first, a page at a time."
      prepare build(sort: [inserted_at: :desc, id: :desc])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :engine_read do
      description "The trigger's read: every site's searches when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :log do
      description "Keeps one search: search's own."

      accept [
        :by_id,
        :caller,
        :mode,
        :question,
        :hits,
        :arms,
        :dropped,
        :looked_in,
        :run_id,
        :step_id,
        :ms
      ]

      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end

    update :forget do
      description "Clears a search's question once its days are over: the trigger's own."
      accept []
      change set_attribute(:question, nil)
    end

    action :purge, :integer do
      description "Deletes the site's searches older than its \"Keep the Knowledge search log for\", 1,000 at a time; answers how many went."
      transaction? false
      run MishkaAutomation.Resources.Actions.PurgeSearches
    end

    destroy :purged do
      description "One slice of searches the purge deletes."
    end
  end

  policies do
    bypass [
      action([:engine_read, :forget, :purge, :purged]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action([:engine_read, :log, :forget, :purge, :purged]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if {OwnRow, by: [:by_id]}
      authorize_if {KnowledgeReach, of: :search}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_search"

    publish :log, [[nil, :site_id], "logged"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :caller, :atom do
      allow_nil? false
      public? true
      default :page
      constraints one_of: [:page, :step, :hub, :lua]
    end

    attribute :mode, :atom do
      allow_nil? false
      public? true
      default :words
      constraints one_of: [:words, :hybrid]
    end

    attribute :question, :string, public?: true, constraints: [max_length: 1000]
    attribute :hits, :integer, allow_nil?: false, public?: true, default: 0
    attribute :arms, {:array, :string}, allow_nil?: false, public?: true, default: []
    attribute :dropped, :integer, allow_nil?: false, public?: true, default: 0
    attribute :looked_in, :map, allow_nil?: false, public?: true, default: %{}
    attribute :step_id, :string, public?: true, constraints: [max_length: 120]

    attribute :ms, :integer do
      public? true
      constraints min: 0
      description "How long it took, in milliseconds: Knowledge's \"usual time\"."
    end

    create_timestamp :inserted_at, public?: true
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
    end

    belongs_to :run, MishkaAutomation.Run, public?: true
  end
end
