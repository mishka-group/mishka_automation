# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.KnowledgeNote do
  @moduledoc """
  One note of a `MishkaAutomation.KnowledgeMemory`: what it is (`kind`), who it is for inside the
  memory (`scope`, `MishkaAutomation.Knowledge.NoteScope`), where it came from (`source`), and its
  text, kept as `MishkaAutomation.KnowledgeNoteVersion`s: an add writes the first, an edit the
  next, in the same transaction (`MishkaAutomation.Resources.Changes.KnowledgeNoteSave`).

  ## Its life

  `state` is a state machine (`AshStateMachine`):

    * `:fresh`: found by search;
    * `:needs_approval`: kept but waiting for a person, with the sentence why in `held_reason`
      (`MishkaAutomation.Knowledge.BeforeSave`), and always with an open share request
      (`MishkaAutomation.Resources.Changes.KnowledgeNoteHeld`); `:approve` makes it fresh, and so
      does the owner of a personal one with `:keep_mine`, "Only me";
    * `:old`: its end date passed (`ends_at`, the `:mark_old` trigger); an edit makes it fresh;
    * `:archived`: deleted softly (`AshArchival`, `:archive`): every read but the engine's leaves
      it out, and the `:purge` trigger deletes it with its versions 90 days later.

  ## Who reads and writes

  The site (tenant), then `MishkaAutomation.Resources.Checks.KnowledgeReach`: the memory's
  readers and the note's scope. Adding, editing and archiving need
  `admin:dashboard:automation:knowledge:write` and a place in the memory's writers (its project
  roles, for a project's memory); approving a held note needs `…:knowledge:share`. Every write a
  person makes has its `master_` twin (`MishkaAutomation.Scope`); `site_id` is never input to a
  site action.

  ## Search

  A fresh note has one `MishkaAutomation.KnowledgeItem`, cut into pieces by its `:index` job: each
  write marks it stale and queues the job, and a note that turns old, archived or held deletes
  its pieces in the same transaction (`MishkaAutomation.Resources.Changes.KnowledgeNoteItem`).

  Changes are broadcast on `automation:knowledge_note:<site_id>:changed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshStateMachine, AshOban, GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.KnowledgeNoteAdmin]

  alias MishkaAutomation.Knowledge.NoteScope

  alias MishkaAutomation.Resources.Changes.{
    KnowledgeNoteCapture,
    KnowledgeNoteHeld,
    KnowledgeNoteInput,
    KnowledgeNoteItem,
    KnowledgeNoteLife,
    KnowledgeNoteSave
  }

  alias MishkaAutomation.Resources.Checks.{KnowledgeReach, Master}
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
  @writers [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]
  @sharers [
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]

  @fields [
    :memory_id,
    :title,
    :kind,
    :scope,
    :project_id,
    :workflow_id,
    :run_id,
    :step_id,
    :source,
    :summary,
    :tags,
    :language,
    :ends_at,
    :replaces_id
  ]
  @editable [:title, :source, :summary, :tags, :language, :ends_at]
  @engine [:engine_read, :mark_old, :purge, :reach, :learn, :propose_lessons]
  @place [:memory_id, :scope, :project_id, :workflow_id, :run_id, :step_id, :owner_id]
  @life [
    :make_old,
    :master_make_old,
    :make_fresh,
    :master_make_fresh,
    :move,
    :master_move,
    :place,
    :master_place,
    :keep_mine,
    :master_keep_mine,
    :bring_back,
    :master_bring_back
  ]

  postgres do
    table "mishka_automation_knowledge_notes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :memory, on_delete: :delete
      reference :project, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :run, on_delete: :nilify
      reference :owner, on_delete: :delete
      reference :added_by, on_delete: :nilify
      reference :replaces, on_delete: :nilify
      reference :added_in_run, on_delete: :nilify
      reference :from_card, on_delete: :nilify
      reference :about_workflow, on_delete: :nilify
    end

    custom_indexes do
      index [:memory_id, :updated_at]
      index [:memory_id], all_tenants?: true
      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:ends_at], where: "ends_at IS NOT NULL AND state = 'fresh'", all_tenants?: true
      index [:archived_at], where: "archived_at IS NOT NULL", all_tenants?: true
      index [:added_by_id], where: "added_by_id IS NOT NULL", all_tenants?: true
      index [:replaces_id], where: "replaces_id IS NOT NULL", all_tenants?: true
      index [:added_in_run_id], where: "added_in_run_id IS NOT NULL", all_tenants?: true
      index [:about_workflow_id], where: "about_workflow_id IS NOT NULL", all_tenants?: true

      index [:project_id, :about_repository],
        name: "mishka_automation_knowledge_notes_repository_index",
        where: "scope = 'repository'"
    end
  end

  archive do
    exclude_read_actions([:engine_read, :with_archived, :master_with_archived, :of_version])
    exclude_destroy_actions([:purge])
  end

  state_machine do
    state_attribute :state
    initial_states [:fresh, :needs_approval]
    default_initial_state :fresh
    extra_states [:archived]

    transitions do
      transition :edit, from: [:fresh, :old, :needs_approval], to: [:fresh, :needs_approval]

      transition :master_edit,
        from: [:fresh, :old, :needs_approval],
        to: [:fresh, :needs_approval]

      transition :approve, from: :needs_approval, to: :fresh
      transition :master_approve, from: :needs_approval, to: :fresh
      transition :keep_mine, from: [:needs_approval, :fresh], to: :fresh
      transition :master_keep_mine, from: [:needs_approval, :fresh], to: :fresh
      transition :place, from: [:needs_approval, :fresh, :old], to: :fresh
      transition :master_place, from: [:needs_approval, :fresh, :old], to: :fresh
      transition :mark_old, from: :fresh, to: :old
      transition :make_old, from: [:fresh, :needs_approval], to: :old
      transition :master_make_old, from: [:fresh, :needs_approval], to: :old
      transition :make_fresh, from: :old, to: [:fresh, :needs_approval]
      transition :reach, from: [:fresh, :old, :needs_approval], to: [:fresh, :needs_approval]
      transition :master_make_fresh, from: :old, to: [:fresh, :needs_approval]
    end
  end

  oban do
    triggers do
      trigger :mark_old do
        action :mark_old
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :fresh and is_nil(archived_at) and not is_nil(ends_at) and
                  ends_at <= now()
              )

        queue(:automation)
        worker_priority(3)
        scheduler_cron("17 * * * *")
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.MarkOld)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.MarkOld)
      end

      trigger :purge do
        action :purge
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(archived_at) and archived_at < ago(90, :day))
        queue(:automation)
        worker_priority(5)
        scheduler_cron("23 3 * * *")
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Knowledge.Workers.Purge)
        scheduler_module_name(MishkaAutomation.Knowledge.Schedulers.Purge)
      end
    end

    scheduled_actions do
      schedule :propose_lessons, "7 * * * *" do
        action :propose_lessons
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Knowledge.Workers.ProposeLessons)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :title, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, not_empty, max_len=200])"

    field :source, :string, derives: "sanitize(trim) validate(optional=[string, max_len=300])"
    field :summary, :string, derives: "sanitize(trim) validate(optional=[string, max_len=1000])"

    field :language, :string,
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=16])"
  end

  actions do
    defaults [:read]

    read :master_read do
      description "The notes of every site a master may read: never another person's own."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :list do
      description "The notes of the person's own site they may read, the last changed first, a page at a time; of one memory when it is named."
      argument :memory_id, :uuid
      filter expr(is_nil(^arg(:memory_id)) or memory_id == ^arg(:memory_id))
      prepare build(sort: [updated_at: :desc, id: :desc])
      validate {TenantContext, require_master: false}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :engine_read do
      description "The triggers' read: every site's notes, archived ones too, when no tenant is given (their schedulers), one site's when it is (their workers)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :add do
      description "Keeps a note in a memory of the person's own site, with its first version; a personal note with no memory goes to their notebook."
      primary? true
      accept @fields
      allow_nil_input [:memory_id]
      allow_post_action_authorization? true
      argument :text, :string, constraints: [max_length: 200_000]
      argument :link, :string, constraints: [max_length: 2000]
      argument :again, :boolean, default: false
      argument :media_id, :uuid
      argument :hold, :string, constraints: [max_length: 300]
      argument :what_changed, :string, constraints: [max_length: 300]
      argument :tag_line, :string, constraints: [max_length: 300]
      argument :old_after, :string, constraints: [max_length: 10]
      argument :reach, :string, constraints: [match: ~r/^(project|workflow)$/]
      validate {TenantContext, require_master: false}
      validate {TenantIsolation, field: :project_id, resource: MishkaAutomation.Project}
      change KnowledgeNoteInput
      change KnowledgeNoteSave
      change KnowledgeNoteCapture
      change KnowledgeNoteItem
    end

    create :master_add do
      description "Keeps a note in a memory of the site a master names, with its first version."
      accept [:site_id | @fields]
      allow_nil_input [:memory_id]
      allow_post_action_authorization? true
      argument :text, :string, constraints: [max_length: 200_000]
      argument :link, :string, constraints: [max_length: 2000]
      argument :again, :boolean, default: false
      argument :media_id, :uuid
      argument :hold, :string, constraints: [max_length: 300]
      argument :what_changed, :string, constraints: [max_length: 300]
      argument :tag_line, :string, constraints: [max_length: 300]
      argument :old_after, :string, constraints: [max_length: 10]
      argument :reach, :string, constraints: [match: ~r/^(project|workflow)$/]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {TenantIsolation, field: :project_id, resource: MishkaAutomation.Project}
      change KnowledgeNoteInput
      change KnowledgeNoteSave
      change KnowledgeNoteCapture
      change KnowledgeNoteItem
    end

    create :learn do
      description "Keeps what reviewers said as a lesson of its workflow that waits for a person, and asks to share it with the project: a decision card's answer's own, the night's proposal or what came of a repair (`MishkaAutomation.Knowledge.Lesson`). It asks for the place `asks`."

      accept [
        :memory_id,
        :workflow_id,
        :title,
        :source,
        :added_in_run_id,
        :from_card_id,
        :from_card_ids,
        :about_workflow_id,
        :about_step_id,
        :about_ask_id,
        :about_repository,
        :writer_model,
        :replaces_id
      ]

      argument :text, :string, allow_nil?: false, constraints: [max_length: 200_000]

      argument :asks, :atom,
        default: :project,
        constraints: [one_of: [:step, :repository, :project]]

      change set_attribute(:kind, :lesson)
      change set_attribute(:scope, :workflow)
      # Work no workflow started is its project's.
      change set_attribute(:scope, :project), where: absent(:workflow_id)
      change {KnowledgeNoteSave, lesson: true}
      change KnowledgeNoteItem
    end

    update :edit do
      description "Keeps a new version of a note of the person's own site; the older ones stay readable, each one old. With no text it keeps the current text; with `opened_version` it refuses when the note moved on since then."
      primary? true
      require_atomic? false
      accept @editable
      argument :text, :string, constraints: [max_length: 200_000]
      argument :what_changed, :string, constraints: [max_length: 300]
      argument :opened_version, :integer, constraints: [min: 0]
      validate {TenantContext, require_master: false}
      change KnowledgeNoteSave
      change KnowledgeNoteItem
    end

    update :master_edit do
      description "Keeps a new version of a note of any site: a master. With no text it keeps the current text; with `opened_version` it refuses when the note moved on since then."
      require_atomic? false
      multitenancy :bypass
      accept @editable
      argument :text, :string, constraints: [max_length: 200_000]
      argument :what_changed, :string, constraints: [max_length: 300]
      argument :opened_version, :integer, constraints: [min: 0]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change KnowledgeNoteSave
      change KnowledgeNoteItem
    end

    update :approve do
      description "Lets a note that waits for a person be found, on the person's own site."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change transition_state(:fresh)
      change set_attribute(:held_reason, nil)
      change KnowledgeNoteItem
    end

    update :master_approve do
      description "Lets a note of any site that waits for a person be found: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change transition_state(:fresh)
      change set_attribute(:held_reason, nil)
      change KnowledgeNoteItem
    end

    update :mark_old do
      description "Marks a note old once its end date passed: the trigger's own."
      require_atomic? false
      accept []
      change transition_state(:old)
      change KnowledgeNoteItem
    end

    destroy :archive do
      description "Archives a note of the person's own site: it leaves every list and search at once, and is deleted with its versions after 90 days. `why` goes into its history."
      primary? true
      require_atomic? false
      argument :why, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: false}
      change filter(expr(is_nil(archived_at)))
      change set_attribute(:state, :archived)
      change {KnowledgeNoteLife, step: :archived}
      change KnowledgeNoteItem
    end

    destroy :master_archive do
      description "Archives a note of any site: a master."
      require_atomic? false
      multitenancy :bypass
      argument :why, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change filter(expr(is_nil(archived_at)))
      change set_attribute(:state, :archived)
      change {KnowledgeNoteLife, step: :archived}
      change KnowledgeNoteItem
    end

    read :with_archived do
      description "One note of the person's own site, an archived one too: the Note page, so an archived note shows Bring it back."
      get_by [:id]
    end

    read :of_version do
      description "The notes of the person's own site, archived ones too: the read a version reaches its note through, so an archived note's versions stay readable by its readers."
    end

    update :make_old do
      description "Marks a note of the person's own site old: search stops returning it, and a past run still shows what it read. `why` is kept."
      require_atomic? false
      accept []
      argument :why, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: false}
      change {KnowledgeNoteLife, step: :old}
      change KnowledgeNoteItem
    end

    update :master_make_old do
      description "Marks a note of any site old: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :why, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeNoteLife, step: :old}
      change KnowledgeNoteItem
    end

    update :make_fresh do
      description "Makes an old note of the person's own site fresh again: search returns it."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {KnowledgeNoteLife, step: :fresh}
      change KnowledgeNoteItem
    end

    update :master_make_fresh do
      description "Makes an old note of any site fresh again: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeNoteLife, step: :fresh}
      change KnowledgeNoteItem
    end

    update :move do
      description "Moves a note of the person's own site to another memory they may add to, never a wider one (`MishkaAutomation.Knowledge.NoteMove`); `why` is required and kept."
      require_atomic? false
      accept []
      argument :memory_id, :uuid, allow_nil?: false
      argument :why, :string, allow_nil?: false, constraints: [max_length: 300]
      validate {TenantContext, require_master: false}
      change {KnowledgeNoteLife, step: :moved}
      change KnowledgeNoteItem
    end

    update :master_move do
      description "Moves a note of any site to another memory of its site: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :memory_id, :uuid, allow_nil?: false
      argument :why, :string, allow_nil?: false, constraints: [max_length: 300]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeNoteLife, step: :moved}
      change KnowledgeNoteItem
    end

    update :place do
      description "Places a note its capture kept in the person's notebook in a project's memory they may add to, as the project's or one workflow's (`MishkaAutomation.Knowledge.NoteMove.placed/2`): Capture's \"Where does it belong?\"."
      require_atomic? false
      accept []
      argument :memory_id, :uuid, allow_nil?: false
      argument :workflow_id, :uuid
      validate {TenantContext, require_master: false}
      change {KnowledgeNoteLife, step: :placed}
      change KnowledgeNoteItem
    end

    update :master_place do
      description "Places a captured note of any site in a project's memory of its site: a master, for their own capture."
      require_atomic? false
      multitenancy :bypass
      accept []
      argument :memory_id, :uuid, allow_nil?: false
      argument :workflow_id, :uuid
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeNoteLife, step: :placed}
      change KnowledgeNoteItem
    end

    update :keep_mine do
      description "Lets a personal note of the person's own site that waits be found by its owner alone, by its owner's own choice: Capture's and the note page's \"Only me\"."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {KnowledgeNoteLife, step: :mine}
      change KnowledgeNoteItem
    end

    update :master_keep_mine do
      description "Lets a personal note of any site that waits be found by its owner alone: a master, for their own note."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {KnowledgeNoteLife, step: :mine}
      change KnowledgeNoteItem
    end

    update :bring_back do
      description "Brings an archived note of the person's own site back, in the state it had."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate attribute_equals(:state, :archived)
      change filter(expr(state == :archived))
      change {KnowledgeNoteLife, step: :back}
      change KnowledgeNoteItem
    end

    update :master_bring_back do
      description "Brings an archived note of any site back: a master."
      require_atomic? false
      multitenancy :bypass
      accept []
      validate {TenantContext, require_master: true}
      validate attribute_equals(:state, :archived)
      change TenantFromSite
      change filter(expr(state == :archived))
      change {KnowledgeNoteLife, step: :back}
      change KnowledgeNoteItem
    end

    update :reach do
      description "Puts a note at the place a share request's answer picked, or back where it was (`MishkaAutomation.Knowledge.Share`): its memory, scope and ids, fresh or held, with its pieces in the same transaction. A share request's own."
      require_atomic? false
      accept @place
      argument :state, :atom, allow_nil?: false, constraints: [one_of: [:fresh, :needs_approval]]
      change transition_state(arg(:state))
      change MishkaAutomation.Resources.Changes.KnowledgeNoteReach
    end

    action :propose_lessons do
      description "Proposes the lessons of each site whose night it is, from what people said was wrong (`MishkaAutomation.Learning.Proposals`), and has each tried on its workflow's examples (`MishkaAutomation.Learning.Trial`): its schedule's own."

      run fn _input, _context ->
        now = DateTime.utc_now()
        :ok = MishkaAutomation.Learning.Proposals.nights(now)
        MishkaAutomation.Learning.Trial.due(now)
      end
    end

    destroy :purge do
      description "Deletes an archived note with its versions, 90 days after it was archived: the trigger's own."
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

    policy action([:add, :master_add, :edit, :master_edit, :archive, :master_archive | @life]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action([:approve, :master_approve]) do
      authorize_if {AccessPermissions, permissions: @sharers}
    end

    policy always() do
      authorize_if Master
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if {KnowledgeReach, of: :note}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {KnowledgeReach, of: :note, write: true}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:knowledge_note"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  changes do
    change MishkaAutomation.Resources.Changes.StillThere, on: [:update]
    change KnowledgeNoteHeld, on: [:create, :update]
    change MishkaAutomation.Resources.Changes.LessonActive, on: [:update]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :article
      constraints one_of: [:article, :chat, :file, :lesson, :web_page]
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :fresh
      constraints one_of: [:fresh, :old, :needs_approval, :archived]
    end

    attribute :scope, :atom do
      allow_nil? false
      public? true
      default :site
      constraints one_of: NoteScope.scopes()
      description "Who it is for inside its memory (`MishkaAutomation.Knowledge.NoteScope`)."
    end

    attribute :step_id, :string do
      public? true
      constraints max_length: 120
      description "The step of the run a note of `:step` is for."
    end

    attribute :source, :string do
      public? true
      constraints max_length: 300
      description "Where it came from, in a line: a link, a file's name, a chat."
    end

    attribute :from_outside, :boolean do
      allow_nil? false
      public? true
      writable? false
      default false

      description "Words of somebody outside the site are in it: it was read from the web, or kept by a run that had read such words."
    end

    attribute :summary, :string do
      public? true
      constraints max_length: 1000
    end

    attribute :tags, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 30, items: [max_length: 60]
    end

    attribute :language, :string do
      public? true
      constraints max_length: 16
    end

    attribute :ends_at, :utc_datetime_usec do
      public? true
      description "When it goes old by itself."
    end

    attribute :added_through, :atom do
      allow_nil? false
      public? true
      default :person
      constraints one_of: [:person, :agent, :workflow]

      description "A person kept it, an agent over the MCP hub as its person, or a workflow's run (`added_in_run`)."
    end

    attribute :added_by_agent, :string do
      public? false
      constraints max_length: 300

      description "The agent that kept it over the MCP hub and the key or sign-in it came with, by their names then. Its own person reads it on a note of theirs."
    end

    attribute :held_reason, :string do
      public? true
      constraints max_length: 300
      description "Why it waits for a person."
    end

    attribute :old_reason, :string do
      public? true
      constraints max_length: 300
      description "Why a person marked it old."
    end

    attribute :old_at, :utc_datetime_usec do
      public? true
      description "When a person marked it old."
    end

    attribute :history, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What people did to it besides editing, oldest first: `what` (old, fresh, archived, back, mine, moved, placed), `why`, `by_id`, `at`, and for a move `from` (the memory it left) and `to` (the one it went to)."
    end

    attribute :about_step_id, :string do
      public? true
      constraints max_length: 120
      description "For a lesson, the step of `about_workflow` whose answer was judged."
    end

    attribute :about_ask_id, :string do
      public? true
      constraints max_length: 120
      description "For a lesson, the step whose card a person answered."
    end

    attribute :about_repository, :string do
      public? true
      constraints max_length: 500

      description "For a lesson that came from work on a repository, that repository with its code host, such as `github.com/owner/name` (`repository_key` of `MishkaAutomation.CodingTask`)."
    end

    attribute :writer_model, :string do
      public? true
      constraints max_length: 200

      description "For a lesson the lesson writer wrote, the model it was (`MishkaAutomation.Learning.Writer`); none for a person's own words."
    end

    attribute :from_card_ids, {:array, :uuid} do
      allow_nil? false
      public? false
      default []
      constraints max_length: 500
      description "The decision cards whose answers a night's proposal was made of."
    end

    attribute :active_since, :utc_datetime_usec do
      public? true

      description "For a lesson, since when runs read it: a person approved it or brought it back."
    end

    attribute :version_number, :integer do
      allow_nil? false
      public? true
      default 0
      description "The number of its current version."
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

    belongs_to :memory, MishkaAutomation.KnowledgeMemory, allow_nil?: false, public?: true
    belongs_to :project, MishkaAutomation.Project, public?: true
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "The person a personal note is for."
    end

    belongs_to :added_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :replaces, __MODULE__, public?: true

    belongs_to :added_in_run, MishkaAutomation.Run do
      public? true

      description "The run whose step kept it, for a note a workflow kept; the run whose draft was judged, for a lesson."
    end

    belongs_to :from_card, MishkaAutomation.Wait do
      attribute_public? false
      description "The decision card whose answer a lesson was kept from."
    end

    belongs_to :about_workflow, MishkaAutomation.Workflow do
      public? true

      description "For a lesson, the workflow whose answer was judged, wherever the lesson reaches."
    end

    has_many :share_requests, MishkaAutomation.KnowledgeShareRequest,
      destination_attribute: :note_id,
      public?: true

    has_many :versions, MishkaAutomation.KnowledgeNoteVersion,
      destination_attribute: :note_id,
      sort: [number: :desc],
      public?: true

    has_many :reads, MishkaAutomation.KnowledgeRead,
      destination_attribute: :note_id,
      public?: true

    has_many :lesson_evidence, MishkaAutomation.LessonEvidence do
      destination_attribute :note_id
      sort inserted_at: :desc
      public? true
      description "For a lesson, what it rests on."
    end

    has_one :current_version, MishkaAutomation.KnowledgeNoteVersion do
      destination_attribute :note_id
      sort number: :desc
      public? true
    end
  end

  calculations do
    calculate :added_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :added_by} do
      public? true
      description "The name of the person who kept it, as the reader may see it."
    end

    calculate :said, :string, MishkaAutomation.Resources.Calculations.KnowledgeNoteSaid do
      public? true

      description "Whether search finds it, in words, as `knowledge.save`'s answer says it: a note that waits for a person is not found until somebody shares it."
    end

    calculate :finds,
              {:array, :integer},
              MishkaAutomation.Resources.Calculations.KnowledgeNoteFinds do
      public? true
      description "How often search found it on each of the last 14 days, today last."
    end
  end

  aggregates do
    first :memory_name, :memory, :name do
      public? true
      multitenancy :bypass
      description "The name of the memory it is kept in, as `knowledge.save`'s answer names it."
    end

    first :open_share_id, :share_requests, :id do
      public? true
      multitenancy :bypass
      authorize? false
      filter expr(state == :open and (owner_asked == true or note.scope != :personal))

      description "Its open share request: the pill reads \"Asks to be shared\" while one waits, whoever looks. A note that is one person's own has one once they asked by their own hand."
    end

    count :runs_read, :reads do
      public? true
      multitenancy :bypass
      field :run_id
      uniq? true
      filter expr(outcome == :read)
      description "The runs that read it."
    end

    count :runs_read_month, :reads do
      public? true
      multitenancy :bypass
      field :run_id
      uniq? true
      filter expr(outcome == :read and inserted_at >= ago(30, :day))
      description "The runs that read it in the last 30 days."
    end
  end

  identities do
    identity :one_of_card, [:from_card_id], all_tenants?: true
  end
end
