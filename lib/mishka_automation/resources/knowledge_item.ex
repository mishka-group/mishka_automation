# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeItem do
  @moduledoc """
  One thing Knowledge indexes, whatever its source: a note (`source: "note"`, its note and the
  number of its current version) or a linked record (`source`: its linked source's key,
  `record_id`, one item per memory of that system, `MishkaAutomation.Knowledge.Source`), whose
  title, address and reach tags are the record's when it was last indexed. Its pieces
  (`MishkaAutomation.KnowledgePiece`) are what search finds; it keeps what they are cut from: the
  title, the address, the media type, a hash of the text last indexed (`content_hash`), the reach
  tags of a linked record (`reach`), a copy of the note's memory and scope, and the facts its
  enrichers found (`summary`, `language`, `tags`, `private`).

  ## Its life

    * `:stale`: waiting for its `:index` job (queue `knowledge_index`,
      `MishkaAutomation.Knowledge.Index`). Saving a note version marks it so and queues the job in
      the same transaction (`MishkaAutomation.Resources.Changes.KnowledgeNoteItem`); a write to a
      linked record does it after the write (`MishkaAutomation.Knowledge.Follow`, `:follow`); a
      trigger every five minutes picks up any whose job was lost.
    * `:fresh`: its pieces are those of its current text.
    * `:failed`: it could not be indexed, with the sentence why in `failure`: its text could not
      be read, a plugin could not check it, or it holds a private shape (a key, a phone number,
      an email address) and nobody said it may be found. Try again (`:try_again`, with
      `index_private` to let the private shapes be found) or Skip it the CMS's way
      (`MishkaCmsCore.Skip`): a skipped item keeps its row, leaves every count of open problems,
      and Bring back makes it a failure again.
    * `:skipped`: a person skipped it, or a plugin on `"knowledge:item:before_index"` did, with
      its reason in `skip_reason`.
    * `:gone`: its note is old, archived or waits for a person; its pieces were deleted in the
      same transaction, so it left search at once. A linked record is gone once its source's read
      no longer answers it (a draft again, deleted), found by its index job.
    * `:indexing`: kept for the sources that fetch before they cut (#238); a note's item goes
      from stale to fresh in one transaction, so it is never seen indexing.

  Only a fresh item has pieces. An item goes with its note (`on_delete: :delete`).

  ## Who reads and writes

  The site (tenant), then `MishkaAutomation.Resources.Checks.KnowledgeReach`: an item is read by
  whoever reads its memory and scope. Try again, Skip and Bring back need
  `admin:dashboard:automation:knowledge:memory` (who manages the memories and their system), and
  each has its `master_` twin. "Index it anyway" (`:index_anyway`), for an item held back because
  its text looks private, is theirs too, and the owner's of a personal note, which nobody else
  finds. The rest is the system's: written only inside a note's own action or the index job.

  Changes are broadcast on `automation:knowledge_item:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeItemAdmin]

  alias MishkaAutomation.Knowledge.NoteScope
  alias MishkaAutomation.Resources.Changes.KnowledgeRetry
  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext
  alias MishkaCmsCore.Skip.Changes.{BringBack, Skip}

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
  @managers [
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory"
  ]
  @copies [
    :memory_id,
    :note_id,
    :version_number,
    :title,
    :media_type,
    :scope,
    :project_id,
    :workflow_id,
    :run_id,
    :step_id,
    :owner_id,
    :summary,
    :tags,
    :language,
    :from_outside
  ]
  @engine [:engine_read, :track, :follow, :withdraw, :restamp, :index, :give_up, :sweep]
  @people [
    :try_again,
    :master_try_again,
    :skip,
    :master_skip,
    :bring_back,
    :master_bring_back
  ]
  @source "automation:knowledge_item"
  @worker MishkaAutomation.Knowledge.Workers.Index

  postgres do
    table "mishka_automation_knowledge_items"
    repo Application.compile_env!(:mishka_cms_core, :repo)
    identity_wheres_to_sql one_note: "note_id IS NOT NULL", one_record: "record_id IS NOT NULL"

    references do
      reference :site, on_delete: :delete
      reference :memory, on_delete: :delete
      reference :note, on_delete: :delete
      reference :project, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :nilify
      reference :owner, on_delete: :delete
    end

    custom_indexes do
      index [:memory_id, :state]
      index [:memory_id], all_tenants?: true
      index [:state], where: "state = 'stale'", all_tenants?: true
      index [:note_id], where: "note_id IS NOT NULL", all_tenants?: true
      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :index do
        action :index
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :stale)
        queue(:knowledge_index)
        scheduler_queue(:automation)
        worker_priority(2)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :give_up

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Index)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Index)
      end
    end

    scheduled_actions do
      schedule :sweep, "*/15 * * * *" do
        action :sweep
        queue(:automation)
        priority 3
        list_tenants(MishkaAutomation.Resources.Actions.KnowledgeSweep)
        worker_module_name(MishkaAutomation.Knowledge.Workers.Sweep)
      end
    end
  end

  actions do
    read :read do
      description "The items of the person's own site they may read: what Knowledge indexes, each with its state."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :every_site do
      description "The items of every site a master may read."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :list do
      description "The items of the person's own site, of one memory or one source (`\"note\"`, a linked source's key) when named, in the `states` named; a page at a time."
      argument :memory_id, :uuid
      argument :source, :string, constraints: [max_length: 200]

      argument :states, {:array, :atom},
        constraints: [items: [one_of: [:fresh, :stale, :indexing, :failed, :gone, :skipped]]]

      filter expr(is_nil(^arg(:memory_id)) or memory_id == ^arg(:memory_id))
      filter expr(is_nil(^arg(:states)) or state in ^arg(:states))
      filter expr(is_nil(^arg(:source)) or source == ^arg(:source))
      prepare build(sort: [updated_at: :desc, id: :desc])
      validate {TenantContext, require_master: false}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_list do
      description "The same over every site, a page at a time: a master on All sites."
      multitenancy :bypass_all
      argument :memory_id, :uuid
      argument :source, :string, constraints: [max_length: 200]

      argument :states, {:array, :atom},
        constraints: [items: [one_of: [:fresh, :stale, :indexing, :failed, :gone, :skipped]]]

      filter expr(is_nil(^arg(:memory_id)) or memory_id == ^arg(:memory_id))
      filter expr(is_nil(^arg(:states)) or state in ^arg(:states))
      filter expr(is_nil(^arg(:source)) or source == ^arg(:source))
      prepare build(sort: [updated_at: :desc, id: :desc])
      validate {TenantContext, require_master: true}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :engine_read do
      description "The trigger's read: every site's items when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :track do
      description "Makes or marks a note's item stale, inside the note's own action."
      accept @copies
      upsert? true
      upsert_identity :one_note

      upsert_fields @copies ++
                      [
                        :state,
                        :failure,
                        :stale_at,
                        :skipped_at,
                        :skipped_by_id,
                        :skip_reason,
                        :index_private,
                        :updated_at
                      ]

      argument :index_private, :boolean, default: false

      change set_attribute(:source, "note")
      change set_attribute(:state, :stale)
      change set_attribute(:failure, nil)
      change set_attribute(:skipped_at, nil)
      change set_attribute(:skipped_by_id, nil)
      change set_attribute(:skip_reason, nil)
      change set_attribute(:index_private, arg(:index_private))
      change set_attribute(:stale_at, &DateTime.utc_now/0)
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end

    create :follow do
      description "Makes or marks a linked record's item stale: its record was written, or the sweep found it new, changed or gone."
      accept [:memory_id, :source, :record_id]
      upsert? true
      upsert_identity :one_record

      upsert_fields [
        :state,
        :failure,
        :stale_at,
        :skipped_at,
        :skipped_by_id,
        :skip_reason,
        :updated_at
      ]

      change set_attribute(:state, :stale)
      change set_attribute(:failure, nil)
      change set_attribute(:skipped_at, nil)
      change set_attribute(:skipped_by_id, nil)
      change set_attribute(:skip_reason, nil)
      change set_attribute(:stale_at, &DateTime.utc_now/0)
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
    end

    action :sweep, :integer do
      description "Marks stale the items of the site's linked memories whose records are new, changed or gone, and queues them; answers how many."
      transaction? false
      run MishkaAutomation.Resources.Actions.KnowledgeSweep
    end

    update :restamp do
      description "Gives a fresh note's item the note's new memory, scope and ids, its state and pieces kept: a share request's answer, so search follows at once."
      accept [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]
    end

    update :again do
      description "Marks a fresh item stale: a piece of another item said the same as it and left, so it keeps its own now."
      accept []
      change set_attribute(:state, :stale)
      change set_attribute(:stale_at, &DateTime.utc_now/0)
    end

    update :withdraw do
      description "Takes an item out of search: its note is old, archived or waits for a person."
      accept []
      change set_attribute(:state, :gone)
      change set_attribute(:pieces_count, 0)
    end

    update :index do
      description "Parses, cuts and keeps an item's pieces: the trigger's own."
      require_atomic? false
      accept []
      change MishkaAutomation.Knowledge.Index
    end

    update :give_up do
      description "Marks an item failed once its index job ran out of tries: the trigger's own."
      require_atomic? false
      accept []
      change set_attribute(:state, :failed)
      change set_attribute(:failure, "Indexing stopped with an error three times.")
      change set_attribute(:failed_at, &DateTime.utc_now/0)
    end

    update :try_again do
      description "Indexes a failed item of the person's own site again; with `index_private` its private shapes may be found."
      require_atomic? false
      accept []
      argument :index_private, :boolean, default: false
      validate {TenantContext, require_master: false}
      change KnowledgeRetry
    end

    update :master_try_again do
      description "Indexes a failed item of any site again: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :index_private, :boolean, default: false
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change KnowledgeRetry
    end

    update :index_anyway do
      description "Lets an item of the person's own site be found though its text looks private: it was held back for that, and is indexed again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {KnowledgeRetry, private: true}
    end

    update :master_index_anyway do
      description "Lets an item of any site be found though its text looks private: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeRetry, private: true}
    end

    update :skip do
      description "Skips a failed item of the person's own site: it is never tried again and leaves every count of open problems."
      require_atomic? false
      accept []
      argument :reason, :string, constraints: [max_length: 200]
      validate {TenantContext, require_master: false}

      change {Skip, status: {:state, :skipped}, from: [:failed], source: @source, worker: @worker}
    end

    update :master_skip do
      description "Skips a failed item of any site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :reason, :string, constraints: [max_length: 200]
      validate {TenantContext, require_master: true}
      change TenantFromSite

      change {Skip, status: {:state, :skipped}, from: [:failed], source: @source, worker: @worker}
    end

    update :bring_back do
      description "Brings a skipped item of the person's own site back: a failure again, waiting for a person."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {BringBack, status: {:state, :failed}, source: @source, worker: @worker}
    end

    update :master_bring_back do
      description "Brings a skipped item of any site back: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {BringBack, status: {:state, :failed}, source: @source, worker: @worker}
    end
  end

  policies do
    bypass [
      action([:engine_read, :index, :give_up, :sweep]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action(@people) do
      authorize_if {AccessPermissions, permissions: @managers}
    end

    policy action([:index_anyway, :master_index_anyway]) do
      authorize_if {AccessPermissions, permissions: @managers}
      authorize_if expr(scope == :personal and owner_id == ^actor(:id))
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :update]) do
      authorize_if {KnowledgeReach, of: :item}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_item"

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

    attribute :source, :string do
      allow_nil? false
      public? true
      default "note"
      constraints max_length: 120
      description "Where it comes from: `note`, or a linked source's key (#239)."
    end

    attribute :record_id, :uuid do
      public? true
      description "The linked record it is of (#239); nil for a note."
    end

    attribute :version_number, :integer do
      public? true
      description "The number of the note's version its pieces are cut from."
    end

    attribute :title, :string do
      public? true
      constraints max_length: 300
    end

    attribute :address, :string do
      public? true
      constraints max_length: 2000
      description "Where a person opens it: a page's path or a link."
    end

    attribute :media_type, :string do
      allow_nil? false
      public? true
      default "text/markdown"
      constraints max_length: 120
      description "The media type its parser is picked by (`MishkaAutomation.Knowledge.Parser`)."
    end

    attribute :content_hash, :string do
      public? true
      constraints max_length: 64
      description "The SHA-256 of the text last indexed."
    end

    attribute :reach, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "A linked record's reach tags (`public`, `permission:<name>`, `user:<id>`); a note's reader is its own policy, so it has none."
    end

    attribute :scope, :atom do
      allow_nil? false
      public? true
      default :site
      constraints one_of: NoteScope.scopes()
    end

    attribute :step_id, :string do
      public? true
      constraints max_length: 120
    end

    attribute :summary, :string do
      public? true
      constraints max_length: 1000
    end

    attribute :language, :string do
      public? true
      constraints max_length: 16
    end

    attribute :from_outside, :boolean do
      allow_nil? false
      public? true
      default false
      description "Words of somebody outside the site are in it, as its note says."
    end

    attribute :tags, {:array, :string} do
      allow_nil? false
      public? true
      default []
    end

    attribute :private, {:array, :atom} do
      allow_nil? false
      public? true
      default []
      constraints items: [one_of: [:key, :email, :phone]]

      description "The private shapes its text holds (`MishkaAutomation.Knowledge.Enricher.PrivateShapes`)."
    end

    attribute :index_private, :boolean do
      allow_nil? false
      public? true
      default false
      description "A person said its private shapes may be found."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :stale
      constraints one_of: [:fresh, :stale, :indexing, :failed, :gone, :skipped]
    end

    attribute :failure, :string do
      public? true
      constraints max_length: 300
      description "Why it could not be indexed, in a sentence a person reads."
    end

    attribute :pieces_count, :integer do
      allow_nil? false
      public? true
      default 0
    end

    attribute :dated_on, :date do
      public? true

      description "The day its note's page or message bears, when it has one: a hit says how old its text is."
    end

    attribute :stale_at, :utc_datetime_usec, public?: true
    attribute :indexed_at, :utc_datetime_usec, public?: true
    attribute :failed_at, :utc_datetime_usec, public?: true
    attribute :skipped_at, :utc_datetime_usec, public?: true
    attribute :skipped_by_id, :uuid, public?: true
    attribute :skip_reason, :string, public?: true, constraints: [max_length: 200]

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

    belongs_to :memory, MishkaAutomation.KnowledgeMemory, allow_nil?: false, public?: true
    belongs_to :note, MishkaAutomation.KnowledgeNote, public?: true
    belongs_to :project, MishkaAutomation.Project, public?: true
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    has_many :pieces, MishkaAutomation.KnowledgePiece do
      destination_attribute :item_id
      sort place: :asc
      public? true
    end
  end

  identities do
    identity :one_note, [:note_id], where: expr(not is_nil(note_id))
    identity :one_record, [:memory_id, :record_id], where: expr(not is_nil(record_id))
  end
end
