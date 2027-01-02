# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeCapture do
  @moduledoc """
  One capture (#237, `MishkaAutomation.Knowledge.Capture`): what a person, a bot or a step handed
  a capturing source, the five steps as far as they got (`steps`, each `key`, `state`, what it
  `said` and its `values`), the note it kept (`note_id`) and where the note belongs (`place`).

  `state` is `:running` while its job works, `:asking` once the note is kept and waits to be
  placed, `:saved` once it is placed, `:cancelled` when the person cancelled it there (its note
  archived), `:failed` with `failure` when a step could not be done.
  `input` (the link, the pasted text, the file's id, where a message was said) is kept only
  until the capture ends, then cleared.

  A person reads only their own captures, on their own site (a master on the site they picked).
  `:start` (`:master_start` for a master on All sites) checks the source and the input and
  refuses a second capture while one of the person's runs ("It is being captured. One moment.");
  its job, the `:run` trigger, works as the person (`MishkaAutomation.Engine.Actor`). The steps
  are written by the job and the placing by `MishkaAutomation.Knowledge.Capture.place/4` alone.
  Every write publishes `automation:knowledge_capture:<site_id>:changed`, which the Knowledge
  page follows; "Captured today" is the `:today` read
  (`MishkaAutomation.Resources.Fragments.KnowledgeCaptureAdmin`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeCaptureAdmin]

  alias MishkaAutomation.Resources.Changes.KnowledgeCaptureStart
  alias MishkaAutomation.Resources.Checks.{Master, OwnRow}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]
  @engine [:engine_read, :run, :advance, :placed, :cancel, :fail, :from_source]
  @started [:source, :title, :hold_private, :asked_place, :memory_id, :workflow_id]

  postgres do
    table "mishka_automation_knowledge_captures"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :delete
      reference :note, on_delete: :nilify
      reference :memory, on_delete: :nilify
      reference :workflow, on_delete: :nilify
      reference :knowledge_source, on_delete: :nilify
    end

    custom_indexes do
      index [:inserted_at]
      index [:by_id, :inserted_at], all_tenants?: true
      index [:note_id], where: "note_id IS NOT NULL", all_tenants?: true
      index [:memory_id], where: "memory_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:state], where: "state = 'running'", all_tenants?: true

      index [:knowledge_source_id, :inserted_at],
        where: "knowledge_source_id IS NOT NULL",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :run do
        action :run
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :running)
        queue(:knowledge_index)
        scheduler_queue(:automation)
        worker_priority(1)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :fail
        actor_persister(MishkaAutomation.Engine.Actor)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Capture)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Capture)
      end
    end
  end

  actions do
    read :read do
      description "The person's own captures on their own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :today do
      description "The person's own captures of today, on the site's clock, the last first, a page at a time: Captured today. A source's captures are its own (`MishkaAutomation.KnowledgeSource`)."
      filter expr(is_nil(knowledge_source_id))
      prepare MishkaAutomation.Resources.Preparations.OfToday
      prepare build(sort: [inserted_at: :desc, id: :desc], load: [:progress])

      pagination offset?: true,
                 countable: true,
                 default_limit: 4,
                 max_page_size: 40,
                 required?: false
    end

    read :every_site do
      description "A master's own captures on every site."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_today do
      description "A master's own captures of today on every site, today on the clock of the page, the last first, a page at a time."
      multitenancy :bypass_all
      filter expr(is_nil(knowledge_source_id))
      validate {TenantContext, require_master: true}
      prepare MishkaAutomation.Resources.Preparations.OfToday
      prepare build(sort: [inserted_at: :desc, id: :desc], load: [:progress])

      pagination offset?: true,
                 countable: true,
                 default_limit: 4,
                 max_page_size: 40,
                 required?: false
    end

    read :engine_read do
      description "The trigger's read: every site's captures when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :start do
      description "Starts a capture of the person on their own site and queues its job: the source and the input are checked first."
      accept @started
      argument :input, :map, allow_nil?: false
      validate {TenantContext, require_master: false}
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
      change KnowledgeCaptureStart
    end

    create :master_start do
      description "Starts a capture of a master on the site they name and queues its job."
      accept [:site_id | @started]
      argument :input, :map, allow_nil?: false
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change KnowledgeCaptureStart
    end

    create :from_source do
      description "Starts a capture of one thing a source that captures by itself found, as the person who added the source, and queues its job: `MishkaAutomation.Knowledge.Sources`' own."
      accept [:knowledge_source_id | @started]
      argument :input, :map, allow_nil?: false
      change MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
      change {KnowledgeCaptureStart, one_at_a_time: false}
    end

    update :run do
      description "Runs a capture's five steps as its person: the trigger's own."
      require_atomic? false
      transaction? false
      accept []
      change MishkaAutomation.Resources.Changes.KnowledgeCaptureRun
    end

    update :advance do
      description "Writes how far a capture got: its job's own, one write a step."
      require_atomic? false
      accept [:steps, :title, :kind, :state, :note_id, :failure, :input]
    end

    update :placed do
      description "Keeps where a capture's note belongs and ends it, only while it still asks: `MishkaAutomation.Knowledge.Capture.place/4`'s own."
      require_atomic? false
      accept [:place, :steps, :memory_id, :workflow_id, :note_id]
      change filter(expr(state == :asking))
      change set_attribute(:state, :saved)
      change set_attribute(:input, nil)
    end

    update :cancel do
      description "Ends a capture that asks where it belongs with nothing kept, only while it still asks: `MishkaAutomation.Knowledge.Capture.cancel/2`'s own."
      require_atomic? false
      accept []
      change filter(expr(state == :asking))
      change set_attribute(:state, :cancelled)
      change set_attribute(:input, nil)
    end

    update :fail do
      description "Ends a capture whose job stopped with an error three times."
      require_atomic? false
      accept []
      change set_attribute(:state, :failed)
      change set_attribute(:input, nil)
      change set_attribute(:failure, "Capturing stopped with an error three times.")
    end

    destroy :dismiss do
      description "Takes a capture that failed or was cancelled off the person's own list: Captured today's Remove. A note it kept stays."
      require_atomic? false
      validate attribute_in(:state, [:failed, :cancelled])
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action([:start, :master_start]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :destroy]) do
      authorize_if {OwnRow, by: [:by_id]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_capture"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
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
      constraints min_length: 1, max_length: 120

      description "The capturing source's key: `text`, `link`, `file`, `chat_message` or a plugin's."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :article
      constraints one_of: [:article, :chat, :file, :web_page]
    end

    attribute :title, :string, public?: true, constraints: [max_length: 200]

    attribute :input, :map do
      public? false
      sensitive? true
      description "What the source reads, kept only until the capture ends."
    end

    attribute :hold_private, :boolean, allow_nil?: false, public?: true, default: true

    attribute :asked_place, :atom do
      public? true
      constraints one_of: [:workflow, :project, :personal, :site]
      description "Where the caller said the note belongs, so the capture does not ask."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :asking, :saved, :cancelled, :failed]
    end

    attribute :steps, {:array, :map}, allow_nil?: false, public?: true, default: []

    attribute :place, :atom do
      public? true
      constraints one_of: [:workflow, :project, :personal, :site]
    end

    attribute :failure, :string, public?: true, constraints: [max_length: 500]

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

    belongs_to :note, MishkaAutomation.KnowledgeNote, public?: true

    belongs_to :memory, MishkaAutomation.KnowledgeMemory,
      public?: true,
      description: "The project memory the capture offers first, or the one its note went to."

    belongs_to :workflow, MishkaAutomation.Workflow, public?: true

    belongs_to :knowledge_source, MishkaAutomation.KnowledgeSource,
      public?: true,
      description:
        "The source that captures by itself this capture came from; nil for a person's own."
  end

  calculations do
    calculate :progress, :map, MishkaAutomation.Resources.Calculations.KnowledgeCaptureProgress do
      public? true

      description "How far its note is indexed and embedded: `MishkaAutomation.Knowledge.Capture.progress/1`."
    end
  end
end
