# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeSpace do
  @moduledoc """
  The vectors of one embedder's model on one site (`docs/knowledge.md`, "The words"): which
  embedder (`MishkaAutomation.Knowledge.Embedder`) and model, its settings (the slug of the site's model
  provider it calls, or a connection's name, never a secret), its size, how far it got, and what it cost.

  A site has at most one `:live` space, the one search's `meaning` arm reads, and while a model
  changes one more that is `:building` beside it. A site's first space goes live at once and
  fills as its pieces are embedded (search finds the rest by their words meanwhile); a space
  started while one is live builds beside it, and the embed job swaps it in, in one update, once
  every piece has its vector and no plugin on `"knowledge:space:before_swap"` holds it
  (`MishkaAutomation.Knowledge.Embedding`). The space it replaced is `:retired` and its vectors
  are deleted by its `:purge` job a little later, so a search that read the old space a moment
  before still finds its vectors. Turning embeddings off (`:turn_off`) retires the space, and
  search is words alone again.

  `pieces` is how many pieces the site has and `embedded` how many of them have a vector in the
  space, both counted again by each batch, an empty one too, so they follow pieces added,
  replaced and removed; `tokens` and `cost` grow with each batch (`:embed`, the AshOban trigger the embed job runs). `cursor` is the last piece a
  batch embedded, where the next one reads on from (`MishkaAutomation.Knowledge.Embedding`).
  `held` says why a whole space waits to go live; `failure` why its last batch failed.

  A person who keeps Automation's settings starts a space and turns it off on their own site
  (`:start`, `:turn_off`), a master on the site they name (`:master_start`, `:master_turn_off`);
  `MishkaAutomation.Knowledge.Embedding.estimate/3` says what a start costs before it is asked.
  Whoever reads Knowledge reads a site's spaces. Every change is broadcast on
  `automation:knowledge_space:<site_id>:changed`, and the node's cache of the live space
  (`MishkaAutomation.Knowledge.Spaces`) is told.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Changes.{KnowledgeSpacePurge, KnowledgeSpaceStart}
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share",
    "admin:dashboard:automation:settings",
    "admin:api:automation:settings"
  ]
  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @system [:engine_read, :embed, :embed_failed, :swap, :hold, :retire, :purge]

  postgres do
    table "mishka_automation_knowledge_spaces"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :started_by, on_delete: :nilify
    end

    custom_indexes do
      index [:state]
      index [:started_by_id], where: "started_by_id IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql one_building: "state = 'building'"
  end

  oban do
    triggers do
      trigger :embed do
        action :embed
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state in [:building, :live])
        queue(:knowledge_embed)
        scheduler_queue(:automation)
        worker_priority(3)
        scheduler_cron("17 * * * *")
        max_attempts(5)
        backoff(:exponential)
        timeout &MishkaAutomation.Knowledge.Embedding.job_timeout/1
        on_error :embed_failed

        # `MishkaAutomation.Knowledge.Embedding` logs it itself: once when it begins, once when it works.
        log_errors?(false)
        log_final_error?(false)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Embed)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Embed)
      end

      trigger :purge do
        action :purge
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :retired and is_nil(purged_at))
        queue(:knowledge_embed)
        scheduler_queue(:automation)
        worker_priority(8)
        scheduler_cron("37 * * * *")
        lock_for_update?(false)
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.PurgeSpace)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.PurgeSpace)
      end
    end
  end

  actions do
    read :read do
      description "The embedding spaces of the person's own site: which model, how far it got and what it cost."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :engine_read do
      description "The triggers' read: every site's spaces when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :start do
      description "Starts embedding the person's own site with an embedder's model: live at once when none is, else built beside the live one and swapped in when whole."
      accept [:embedder, :model, :settings]
      validate {TenantContext, require_master: false}
      change relate_actor(:started_by, allow_nil?: true)
      change KnowledgeSpaceStart
    end

    create :master_start do
      description "Starts embedding the site a master names with an embedder's model."
      accept [:embedder, :model, :settings, :site_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:started_by, allow_nil?: true)
      change KnowledgeSpaceStart
    end

    update :turn_off do
      description "Retires a space of the person's own site: one that is building stops, and when the live one goes search is by words alone."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate attribute_in(:state, [:building, :live])
      change {KnowledgeSpacePurge, retire: true}
    end

    update :master_turn_off do
      description "Retires a space of any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate attribute_in(:state, [:building, :live])
      change TenantFromSite
      change {KnowledgeSpacePurge, retire: true}
    end

    update :embed do
      description "Embeds one batch of the space's pieces that have no vector in it, and queues the next while some wait: the embed job's own."
      require_atomic? false
      accept []
      change MishkaAutomation.Knowledge.Embedding
    end

    update :embed_failed do
      description "Keeps why the space's last batch failed after its tries: the embed job's own."
      require_atomic? false
      accept []
      argument :error, :term
      change MishkaAutomation.Knowledge.Embedding.Failed
    end

    update :swap do
      description "Makes `live_id` the site's live space and retires the other one, in one update of both rows: the embed job's own."
      accept []
      argument :live_id, :uuid, allow_nil?: false

      change atomic_update(
               :state,
               expr(if id == ^arg(:live_id), do: :live, else: :retired)
             )

      change atomic_update(
               :live_at,
               expr(if id == ^arg(:live_id), do: now(), else: live_at)
             )

      change atomic_update(
               :retired_at,
               expr(if id == ^arg(:live_id), do: retired_at, else: now())
             )

      change atomic_update(:held, expr(nil))
    end

    update :hold do
      description "Keeps why a whole space waits to go live: a plugin's sentence, the embed job's own."
      accept [:held]
    end

    update :retire do
      description "Retires a space that a new start replaces: the start's own."
      accept []
      change set_attribute(:state, :retired)
      change set_attribute(:retired_at, &DateTime.utc_now/0)
    end

    update :purge do
      description "Deletes a retired space's vectors: its purge job's own."
      require_atomic? false
      accept []
      change KnowledgeSpacePurge
    end
  end

  policies do
    bypass [action(@system), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:start, :master_start, :turn_off, :master_turn_off]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type([:read, :update]) do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_space"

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

    attribute :embedder, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
      description "The embedder's key (`MishkaAutomation.Knowledge.Embedder`)."
    end

    attribute :model, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The model's id, as its embedder names it (`text-embedding-3-small`)."
    end

    attribute :settings, :map do
      allow_nil? false
      public? true
      default %{}

      description "The embedder's own settings: the slug of a model provider of the site (`provider`) or a connection's name, never a secret."
    end

    attribute :dimensions, :integer do
      public? true
      constraints min: 1, max: MishkaAutomation.KnowledgeVector.largest()

      description "The size of its vectors: the model's, or the first answer's when the model does not say."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :building
      constraints one_of: [:building, :live, :retired]
    end

    attribute :pieces, :integer, allow_nil?: false, public?: true, default: 0
    attribute :embedded, :integer, allow_nil?: false, public?: true, default: 0
    attribute :tokens, :integer, allow_nil?: false, public?: true, default: 0
    attribute :cost, :decimal, allow_nil?: false, public?: true, default: Decimal.new(0)

    attribute :cursor, :uuid do
      public? true
      description "The last piece a batch embedded; the next batch reads on from it."
    end

    attribute :held, :string do
      public? true
      constraints max_length: 500
      description "Why a whole space waits to go live: a plugin's sentence."
    end

    attribute :batch_held, :string do
      public? true
      constraints max_length: 500

      description "Why its next batch waits: a budget with no room, a provider's cap or a plugin's sentence."
    end

    attribute :failure, :string do
      public? true
      constraints max_length: 500
      description "Why its last batch failed, once its tries were over."
    end

    attribute :live_at, :utc_datetime_usec, public?: true
    attribute :retired_at, :utc_datetime_usec, public?: true
    attribute :purged_at, :utc_datetime_usec, public?: true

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

    belongs_to :started_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  calculations do
    calculate :indexed?,
              :boolean,
              expr(is_nil(dimensions) or dimensions in ^MishkaAutomation.KnowledgeVector.sizes()) do
      description "Whether its vectors are searched through an index; false for a size with none, which is searched exactly."
    end
  end

  identities do
    identity :one_building, [:state], where: expr(state == :building)
  end
end
