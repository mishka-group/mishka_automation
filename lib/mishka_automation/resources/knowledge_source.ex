# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeSource do
  @moduledoc """
  A source that captures by itself (#238, `MishkaAutomation.Knowledge.Sources`): a site to crawl,
  a feed, a folder of the media library or a room of a chat (a capturing source with `entries/2`,
  `MishkaAutomation.Knowledge.Source.running/0`), the memory its notes go to, and its rules: at
  most `cap` notes a day, hold back what looks private (`hold_private`), on or off (`on`).

    * `kind` is the source's key (`crawl`, `feed`, `folder` or a plugin's); `address` is a crawl's
      or a feed's first page, `depth` how far a crawl follows links (`:page`, `:near`, `:site`),
      `other_sites` whether it may leave its site, `folder_id` a folder's media folder;
    * a chat room's (`MishkaAutomation.Knowledge.Source.ChatRoom`) is `room_id`, with `keeps`, what of it becomes a
      note, `whose`, from whom, and `told_at`, when the people of the room were told, since when anything is kept;
    * `every` is when it runs (`:hour`, `:night` at 03:00, `:week` on Mondays at 03:00) in the
      site's time zone (`MishkaAutomation.Triggers.Defaults`); `next_run_at` is when its job comes
      next, `last_run_at` and `last_run` what its last run found, kept, held to the next day and
      marked gone;
    * `by` is who added it: its runs and every capture of them act as that person, with their
      permissions then.

  `:add` (`:master_add` for a master on All sites) checks the source's own rules
  (`check_source/1`), that the memory is one the person may add notes to, that a folder is of
  the site, and that the memory does not follow the same address or folder already ("This memory
  already follows that address."; a removed source does not count, the identities `one_address`
  and `one_folder` keep it so in the database). The trigger `:run` (on `knowledge_capture`, its scheduler on `automation`) runs a
  source that is on when its time comes; `:run_now` brings that time to now. `:remove` takes it
  away and keeps its notes, `:bring_back` undoes that, and a source removed a day ago is deleted
  by the trigger `:purge`.

  A source that fills a personal memory is read by that memory's owner alone
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`): its address says what the person follows.

  Every write publishes `automation:knowledge_source:<site_id>:changed`, which the Knowledge page
  follows ("Sources that capture by themselves", `MishkaAutomation.Resources.Fragments.KnowledgeSourceAdmin`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeSourceAdmin]

  alias MishkaAutomation.Resources.Changes.{
    KnowledgeSourceAdd,
    KnowledgeSourceRunNow,
    StillAsOpened
  }

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory"
  ]
  @writers [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]
  @engine [:engine_read, :run, :ran, :fail, :purge]
  @settings [
    :kind,
    :address,
    :every,
    :depth,
    :other_sites,
    :folder_id,
    :room_id,
    :keeps,
    :whose,
    :memory_id,
    :cap,
    :hold_private
  ]
  @editable [:every, :depth, :other_sites, :keeps, :whose, :memory_id, :cap, :hold_private]

  postgres do
    table "mishka_automation_knowledge_sources"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :delete
      reference :memory, on_delete: :delete
      reference :folder, on_delete: :nilify
      reference :room, on_delete: :nilify
    end

    custom_indexes do
      index [:inserted_at]
      index [:memory_id], all_tenants?: true
      index [:folder_id], where: "folder_id IS NOT NULL", all_tenants?: true
      index [:room_id], where: "room_id IS NOT NULL", all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:next_run_at], where: "\"on\" AND archived_at IS NULL", all_tenants?: true
      index [:archived_at], where: "archived_at IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql one_address: "archived_at IS NULL AND address IS NOT NULL",
                           one_folder: "archived_at IS NULL AND folder_id IS NOT NULL",
                           one_room: "archived_at IS NULL AND room_id IS NOT NULL"
  end

  oban do
    triggers do
      trigger :run do
        action :run
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(on == true and is_nil(archived_at) and next_run_at <= now())
        queue(:knowledge_capture)
        scheduler_queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :fail

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Source)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Source)
      end

      trigger :purge do
        action :purge
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(archived_at) and archived_at < ago(1, :day))
        queue(:automation)
        scheduler_queue(:automation)
        scheduler_cron("17 * * * *")
        max_attempts(3)
        worker_module_name(MishkaAutomation.Knowledge.Workers.SourcePurge)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.SourcePurge)
      end
    end
  end

  actions do
    read :read do
      description "The sources of the person's own site, removed ones too."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :list do
      description "The sources of the person's own site that are not removed, the first added first: Sources that capture by themselves."
      filter expr(is_nil(archived_at))
      prepare build(sort: [inserted_at: :asc, id: :asc], load: [:memory_name])

      pagination offset?: true,
                 countable: true,
                 default_limit: 8,
                 max_page_size: 50,
                 required?: false
    end

    read :engine_read do
      description "The triggers' read: every site's sources when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :add do
      description "Adds a source that captures by itself on the person's own site, which runs as them: its rules are checked first."
      primary? true
      accept @settings
      validate {TenantContext, require_master: false}
      change SiteFromTenant
      change KnowledgeSourceAdd
    end

    create :master_add do
      description "Adds a source that captures by itself on the site a master names, which runs as them."
      accept [:site_id | @settings]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change KnowledgeSourceAdd
    end

    update :edit do
      description "Changes when a source runs, how far a crawl goes, its memory, its cap and whether it holds back what looks private."
      primary? true
      require_atomic? false
      accept @editable
      change KnowledgeSourceAdd
      change {StillAsOpened, fields: @editable}
    end

    update :turn do
      description "Turns a source on or off: off, it keeps nothing new; on again, it runs at its next time."
      require_atomic? false
      accept [:on]
      validate attribute_equals(:archived_at, nil)
    end

    update :run_now do
      description "Runs a source that is on now, instead of at its next time."
      require_atomic? false
      accept []
      change KnowledgeSourceRunNow
    end

    update :remove do
      description "Takes a source away: it stops capturing and the notes it made stay where they are. Undone by :bring_back for a day."
      require_atomic? false
      accept []
      change set_attribute(:archived_at, &DateTime.utc_now/0)
    end

    update :bring_back do
      description "Brings a removed source back, as it was."
      require_atomic? false
      accept []
      change set_attribute(:archived_at, nil)
    end

    update :run do
      description "Runs a source once as the person who added it: the trigger's own."
      require_atomic? false
      transaction? false
      accept []
      change MishkaAutomation.Resources.Changes.KnowledgeSourceRun
    end

    update :ran do
      description "Keeps what a run found and when the next one comes: its job's own."
      require_atomic? false
      accept [:state, :last_run, :last_run_at, :next_run_at, :name, :told_at]
    end

    update :fail do
      description "Ends a run whose job stopped with an error three times; the source runs again at its next time."
      require_atomic? false
      accept []
      change set_attribute(:state, :idle)
      change {MishkaAutomation.Resources.Changes.KnowledgeSourceRun, failed: true}
    end

    destroy :purge do
      description "Deletes a source removed a day ago, with what it remembers of its pages; its notes stay."
      require_atomic? false
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :update]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :update]) do
      authorize_if {KnowledgeReach, of: :source}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_source"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
    publish_all :destroy, [:site_id, "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :kind, :string do
      allow_nil? false
      public? true
      default "feed"
      constraints min_length: 1, max_length: 120

      description "The key of the source that captures by itself: `crawl`, `feed`, `folder` or a plugin's."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 200
      description "What the page calls it: the site and path of its address, or its folder."
    end

    attribute :address, :string do
      public? true
      constraints max_length: 2000
      description "A crawl's first page or a feed's address."
    end

    attribute :every, :atom do
      allow_nil? false
      public? true
      default :night
      constraints one_of: [:hour, :night, :week]
    end

    attribute :depth, :atom do
      allow_nil? false
      public? true
      default :near
      constraints one_of: [:page, :near, :site]

      description "How far a crawl follows links: this page, 2 links deep, or the whole site up to 500 pages."
    end

    attribute :other_sites, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether a crawl follows links to other sites (still each site's robots.txt)."
    end

    attribute :keeps, :atom do
      allow_nil? false
      public? true
      default :marked
      constraints one_of: [:marked, :links, :all]

      description "What of a chat room becomes a note: what people mark for the bot with \"keep\", the pages behind the links they post, or every message the bot hears there."
    end

    attribute :whose, :atom do
      allow_nil? false
      public? true
      default :linked
      constraints one_of: [:linked, :everybody]

      description "Whose messages of a chat room: of the people who linked their account of the site, or of everybody."
    end

    attribute :told_at, :utc_datetime_usec do
      public? true
      writable? true

      description "When the people of the chat room were told that it is kept; nothing written before is."
    end

    attribute :cap, :integer do
      allow_nil? false
      public? true
      default 40
      constraints min: 1, max: 500
      description "At most this many notes a day; the rest waits for the next day."
    end

    attribute :hold_private, :boolean, allow_nil?: false, public?: true, default: true
    attribute :on, :boolean, allow_nil?: false, public?: true, default: true

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :idle
      constraints one_of: [:idle, :running]
    end

    attribute :next_run_at, :utc_datetime_usec, public?: true
    attribute :last_run_at, :utc_datetime_usec, public?: true

    attribute :last_run, :map do
      public? true

      description "What the last run found: `found`, `kept`, `changed`, `unchanged`, `waiting`, `gone`, `failed`, `refused`, and `sentence` when it could not run, with `tries` while it tries again soon."
    end

    attribute :archived_at, :utc_datetime_usec, public?: true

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
      allow_nil? false
      public? true
    end

    belongs_to :memory, MishkaAutomation.KnowledgeMemory, allow_nil?: false, public?: true

    belongs_to :folder, MishkaCmsCore.Runtime.MediaCategory do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :room, MishkaAutomation.ChannelRoom do
      public? true
      description "The room of a chat whose messages it keeps."
    end

    has_many :entries, MishkaAutomation.KnowledgeSourceEntry do
      destination_attribute :source_id
      public? true
    end
  end

  calculations do
    calculate :memory_name, :string, expr(memory.name) do
      public? true
    end
  end

  identities do
    identity :one_address, [:memory_id, :kind, :address],
      where: expr(is_nil(archived_at) and not is_nil(address)),
      message: "This memory already follows that address."

    identity :one_folder, [:memory_id, :kind, :folder_id],
      where: expr(is_nil(archived_at) and not is_nil(folder_id)),
      message: "This memory already follows that folder."

    identity :one_room, [:memory_id, :kind, :room_id],
      where: expr(is_nil(archived_at) and not is_nil(room_id)),
      message: "This memory already follows that room."
  end
end
