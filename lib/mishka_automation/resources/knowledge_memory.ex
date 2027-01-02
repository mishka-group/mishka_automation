# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeMemory do
  @moduledoc """
  A shelf of notes with its own readers and writers (`docs/knowledge.md`, "The words"): shared
  with the site, of one project, or one person's.

  Three are made for a site, each once (`origin`):

    * **Site memory** (`:site`, shared): when Automation is set up on the site
      (`MishkaAutomation.Provision`), `:provision`;
    * **a project's memory** (`:project`): in the project's own transaction, on the
      `:project_made` signal (`MishkaAutomation.Knowledge.Signals`), `:for_project`;
    * **a person's notebook** (`:person`, personal): the first time they keep a note of their
      own, `:notebook` (`MishkaAutomation.Knowledge.notebook/2`).

  An admin with `admin:dashboard:automation:knowledge:memory` makes more (`origin: :made`):
  shared with the site, of one project, or their own (`:personal`, its owner the admin who made
  it), each with a name the site has not used yet in any case
  (`MishkaAutomation.Resources.Validations.KnowledgeMemoryName`); they change any of them, and
  only a made one can be deleted. `notes_count` counts its notes that are not archived, as the
  reader may read them; `pages_count` counts the records a memory of a linked system searches. Who reads one is
  `MishkaAutomation.Resources.Checks.KnowledgeReach`; who adds notes to it is its kind and, for a
  project's, `writer_roles`. A note from an agent or a workflow waits for a person while
  `bot_notes_wait` is on.

  "Clean what is here" (`:clean`) runs the cleaners over the captured notes the memory keeps already, in the background
  (`:tidy`, `MishkaAutomation.Knowledge.Tidy`), and `:undo_clean` undoes it. Both run on the memory's own site, a master's too.

  Every other write a person makes has its `master_` twin (`MishkaAutomation.Scope`, ADR 0027); the
  site is never input to a site action. Changes are broadcast on
  `automation:knowledge_memory:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub, MishkaAutomation.Resources.Notifiers.ListenedEvents],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeMemoryAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Signals
  alias MishkaAutomation.Resources.Changes.{CloseShares, KnowledgeMemoryTidy}
  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, ProjectRole}
  alias MishkaAutomation.Resources.Validations.{KnowledgeMemoryName, KnowledgeMemorySystem}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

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

  @engine [:tidying, :tidy, :tidy_failed]
  @settings [:name, :system, :holds, :writer_roles, :bot_notes_wait, :keep_days, :embedder]

  postgres do
    table "mishka_automation_knowledge_memories"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :project, on_delete: :delete
      reference :owner, on_delete: :delete
    end

    custom_indexes do
      # (site_id, kind): every search reads the memories of its site it may read (#245); with a
      # notebook a person, a site of many people has thousands, and this keeps it off the table
      index [:kind]
      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:tidy], where: "tidy IS NOT NULL", all_tenants?: true
    end

    identity_wheres_to_sql one_site_memory: "origin = 'site'",
                           one_project_memory: "origin = 'project'",
                           one_notebook: "origin = 'person'"
  end

  oban do
    triggers do
      trigger :tidy do
        action :tidy
        read_action :tidying
        use_tenant_from_record?(true)
        where expr(not is_nil(tidy))
        queue(:knowledge_capture)
        scheduler_queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        on_error :tidy_failed

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Tidy)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Tidy)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, not_empty, max_len=80])"

    field :holds, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"

    field :keep_days, :integer, derives: "validate(optional=[integer, min_len=1, max_len=36500])"

    field :embedder, :string,
      derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=120])"
  end

  actions do
    read :read do
      description "The memories of the person's own site they may read: the site's, their projects' and their own notebook."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :every_site do
      description "The memories of every site a master may read: never another person's own."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :linked do
      description "The memories of a linked system, of one site or of every site when no tenant is given: what the taps and the sweep follow (the system's own)."
      multitenancy :allow_global
      filter expr(system != "built_in")
    end

    update :swept do
      description "Keeps when the sweep last read a linked memory's changed records, and all of them: the sweep's own, so nobody is told."
      accept [:swept_at, :full_swept_at]
      change atomic_update(:updated_at, expr(updated_at))
    end

    create :create do
      description "Makes a memory of the person's own site: shared with the site, of one project, or their own."
      primary? true
      accept [:kind, :project_id | @settings]
      validate {TenantContext, require_master: false}
      validate present(:project_id), where: [attribute_equals(:kind, :project)]
      validate absent(:project_id), where: [attribute_in(:kind, [:shared, :personal])]
      validate present(:name)
      validate {TenantIsolation, field: :project_id, resource: MishkaAutomation.Project}
      validate KnowledgeMemoryName
      validate KnowledgeMemorySystem
      change set_attribute(:origin, :made)
      change relate_actor(:owner), where: [attribute_equals(:kind, :personal)]
    end

    create :master_create do
      description "Makes a memory on the site a master names: shared with the site, of one project, or the master's own."
      accept [:kind, :project_id, :site_id | @settings]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      validate present(:project_id), where: [attribute_equals(:kind, :project)]
      validate absent(:project_id), where: [attribute_in(:kind, [:shared, :personal])]
      validate present(:name)
      change set_attribute(:origin, :made)
      change relate_actor(:owner), where: [attribute_equals(:kind, :personal)]
      change TenantFromSite
      validate {TenantIsolation, field: :project_id, resource: MishkaAutomation.Project}
      validate KnowledgeMemoryName
      validate KnowledgeMemorySystem
    end

    create :provision do
      description "Makes the site's Site memory once, when Automation is set up there; a second call keeps the first."
      upsert? true
      upsert_identity :one_site_memory
      upsert_fields []

      change set_attribute(:kind, :shared)
      change set_attribute(:origin, :site)

      change set_attribute(:name, &__MODULE__.site_memory_name/0)
    end

    create :for_project do
      description "Makes a project's memory, in the project's own transaction (the :project_made signal); a second call keeps the first."
      accept [:project_id, :name]
      upsert? true
      upsert_identity :one_project_memory
      upsert_fields []
      change set_attribute(:kind, :project)
      change set_attribute(:origin, :project)
      change set_attribute(:writer_roles, [:editor, :publisher])
    end

    create :notebook do
      description "Makes a person's notebook on their own site the first time they keep a note of their own; a second call answers the same one."
      upsert? true
      upsert_identity :one_notebook
      upsert_fields []
      change set_attribute(:kind, :personal)
      change set_attribute(:origin, :person)
      change relate_actor(:owner)

      change set_attribute(:name, &__MODULE__.notebook_name/0)
    end

    update :update do
      description "Changes a memory's name, what belongs in it, who adds to it and how long it keeps, on the person's own site."
      primary? true
      require_atomic? false
      accept @settings
      validate {TenantContext, require_master: false}
      validate KnowledgeMemoryName
      validate KnowledgeMemorySystem
    end

    update :master_update do
      description "Changes a memory of any site: a master."
      require_atomic? false
      accept @settings
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate KnowledgeMemoryName
      validate KnowledgeMemorySystem
    end

    read :tidying do
      description "The trigger's read: the memories of every site that are to be cleaned, one site's when a tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    update :clean do
      description "Cleans the captured notes this memory of the built-in system keeps already, in the background: each that changes gets a new version."
      require_atomic? false
      accept []
      validate attribute_equals(:system, "built_in")
      validate absent(:tidy), message: "is being cleaned already"
      change {KnowledgeMemoryTidy, step: :ask, tidy: :clean}
    end

    update :undo_clean do
      description "Undoes the memory's last cleaning, in the background: each note nobody changed since gets the version before it back."
      require_atomic? false
      accept []
      validate present(:tidied)
      validate absent(:tidy), message: "is being cleaned already"
      change {KnowledgeMemoryTidy, step: :ask, tidy: :undo}
    end

    update :tidy do
      description "Cleans the memory or undoes that, as whoever asked for it: the trigger's own."
      require_atomic? false
      transaction? false
      accept []
      change {KnowledgeMemoryTidy, step: :run}
    end

    update :tidy_failed do
      description "Ends a cleaning whose job stopped with an error three times; what it cleaned stays and can be undone."
      require_atomic? false
      accept []
      change {KnowledgeMemoryTidy, step: :failed}
    end

    destroy :destroy do
      description "Deletes a memory an admin made, with its notes, on the person's own site."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_equals(:origin, :made)
      change {CloseShares, of: :memory}
    end

    destroy :master_destroy do
      description "Deletes a memory an admin made on any site, with its notes: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate attribute_equals(:origin, :made)
      change {CloseShares, of: :memory}
      change TenantFromSite
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [action(:for_project), signal_in(Signals, :project_made)] do
      authorize_if always()
    end

    policy action([:for_project, :linked, :provision, :swept | @engine]) do
      forbid_if always()
    end

    policy action(:notebook) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([
             :create,
             :master_create,
             :update,
             :master_update,
             :clean,
             :undo_clean,
             :destroy,
             :master_destroy
           ]) do
      authorize_if {AccessPermissions, permissions: @managers}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if {KnowledgeReach, of: :memory}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_memory"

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

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:shared, :project, :personal]
      description "Shared with the site, of one project, or one person's."
    end

    attribute :origin, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:site, :project, :person, :made]
      description "Why it exists: the site's, a project's or a person's own, or made by an admin."
    end

    attribute :system, :string do
      allow_nil? false
      public? true
      default "built_in"
      constraints max_length: 120
      description "The memory system that keeps its pieces (`\"automation:memory\"`)."
    end

    attribute :holds, :string do
      public? true
      constraints max_length: 300
      description "What belongs in it, in a sentence a person or an agent reads before saving."
    end

    attribute :writer_roles, {:array, :atom} do
      allow_nil? false
      public? true
      default []
      constraints items: [one_of: ProjectRole.roles()]
      description "The project roles that add notes to a project's memory."
    end

    attribute :bot_notes_wait, :boolean do
      allow_nil? false
      public? true
      default true
      description "Whether a note from an agent or a workflow waits for a person."
    end

    attribute :keep_days, :integer do
      public? true
      constraints min: 1, max: 36_500
      description "How long its notes are kept; none is for good."
    end

    attribute :embedder, :string do
      public? true
      constraints max_length: 120
      description "The embedder its pieces use; none is the site's."
    end

    attribute :tidy, :atom do
      constraints one_of: [:clean, :undo]

      description "What its background job is to do or is doing: clean the notes it keeps (`MishkaAutomation.Knowledge.Tidy`), or undo that. None while it has nothing to do."
    end

    attribute :tidied, :map do
      description "The last cleaning: its `id`, who asked for it (`by_id`), when it ended (`at`), how many notes it `changed`, how many it might not change (`refused`), how many were `undone`, or the `sentence` that says why it ended early."
    end

    attribute :swept_at, :utc_datetime_usec do
      description "For a memory of a linked system, when the sweep last began to read the records that changed: where the next one starts (`MishkaAutomation.Knowledge.Follow`)."
    end

    attribute :full_swept_at, :utc_datetime_usec do
      description "For a memory of a linked system, when the sweep last began to read all its records, to find the ones gone."
    end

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

    belongs_to :project, MishkaAutomation.Project, public?: true

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    has_many :notes, MishkaAutomation.KnowledgeNote,
      destination_attribute: :memory_id,
      public?: true

    has_many :items, MishkaAutomation.KnowledgeItem,
      destination_attribute: :memory_id,
      public?: true
  end

  signals_in do
    from Signals do
      on :project_made, :for_project
    end
  end

  calculations do
    calculate :shelf,
              :integer,
              expr(
                cond do
                  origin == :site -> 0
                  origin == :project -> 1
                  kind != :personal -> 2
                  true -> 3
                end
              ) do
      public? true

      description "Where its card sits on Knowledge: the Site memory, the projects', the made ones, a person's own."
    end

    calculate :owner_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :owner} do
      public? true
      description "The name of the person whose own memory it is, as the reader may see it."
    end
  end

  aggregates do
    count :notes_count, :notes do
      public? true
      multitenancy :bypass
      filter expr(is_nil(archived_at))
      description "Its notes that are not archived, as the reader may read them."
    end

    count :pages_count, :items do
      public? true
      multitenancy :bypass
      filter expr(not is_nil(record_id) and state != :gone)

      description "For a memory of a linked system, the records it searches where they are: its items that are not gone."
    end
  end

  identities do
    identity :one_site_memory, [:origin], where: expr(origin == :site)
    identity :one_project_memory, [:project_id], where: expr(origin == :project)
    identity :one_notebook, [:owner_id], where: expr(origin == :person)
  end

  @doc """
  The name a site's Site memory gets, in the site's words when it is made: read at run time, as a
  host's Gettext backend compiles after Automation.
  """
  @spec site_memory_name() :: String.t()
  def site_memory_name, do: MishkaCmsCore.Localized.plain("default", gettext_noop("Site memory"))

  @doc "The name a person's notebook gets when it is made, read at run time like `site_memory_name/0`."
  @spec notebook_name() :: String.t()
  def notebook_name, do: MishkaCmsCore.Localized.plain("default", gettext_noop("My notebook"))
end
