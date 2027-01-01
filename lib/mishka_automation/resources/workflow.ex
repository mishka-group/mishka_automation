# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow do
  @moduledoc """
  A workflow of one site: its name, its state, its autonomy level, the draft the Builder edits
  and the version that runs.

  ## Draft and versions

  The draft is the Builder's `MishkaAutomation.Workflow.Draft` (groups, steps and pipes) as it last
  saved it, as data, which may still be incomplete; `:save_draft` keeps it and records what
  compiling and building it says (`MishkaAutomation.Workflow.Draft.definition/1`) in
  `draft_problems`, so the Builder shows the problems without blocking a save.

  `draft_revision` is the draft's stamp: `:save_draft` bumps it in the same `UPDATE` that keeps
  the draft. Handed the `stamp` its draft descends from, that `UPDATE` only matches a workflow
  still holding that stamp, so a save made from an older draft is refused
  (`Ash.Error.Changes.StaleRecord`) instead of writing over a newer one, with no read before the
  write to race. `:restore` and `:master_restore` bump it too, in their own `UPDATE`, since they
  put another version's steps in the draft, and so does `:update_settings` when it changes who answers
  the cards (`MishkaAutomation.Resources.Changes.PutSettings`). The other actions that write the draft leave it, because no older save
  can undo what they write: a publish puts back the draft it was built from; a level change
  (`:raise_level`, `:lower_level`, `:undo_raise`, the drop when a raise ends) writes only the
  draft's `limits.level`, which every save takes from the workflow's level; a rename or a new
  sentence (`:update_settings` too) writes only the draft's `meta`, which the builder's save takes
  from the workflow (`MishkaAutomationWeb.Builder.Document.save/2`). Moving the stamp for them
  would only refuse the next save of a builder that is open.
  `:publish` builds the draft and makes the next `MishkaAutomation.Version` from it, which then
  runs; a draft that does not build is refused with the same problems. `:restore` publishes an
  earlier version again as a new one, so the history only grows. `unpublished` says of a live
  workflow whether its draft has changes that are not published
  (`MishkaAutomation.Resources.Changes.PutUnpublished`).

  ## Who may do what

  The pages and the API open with the workflow area (`admin:dashboard:automation:workflow`). What
  a person may then do with one workflow is their role in its project
  (`MishkaAutomation.Resources.Checks.ProjectRole`): a viewer reads it, an editor makes one and
  saves its draft, a publisher publishes, restores, pauses, archives, moves, lowers and deletes
  it; moving needs the publisher role in both projects. A master and a
  person holding all of Automation hold every role.

  Every write a person makes has a site action and a master action, as Blog's
  `{:master_publish, :publish}`: the site's runs with the person's own site as the tenant
  (`MishkaCmsCore.Runtime.Resources.Validations.TenantContext`), the master's (`:master_<action>`)
  with no tenant on the record's site, or the site it names when it makes one.
  `MishkaAutomation.Scope` picks the one for the person.

  ## States

  `draft` (never published), `active`, `paused` (starts nothing; keeps why, who and when),
  `archived` (hidden from the list, and the only state a workflow can be deleted from). Which
  action moves it from which state to which is its `state_machine` (AshStateMachine), held in the
  move's own `UPDATE` too (`MishkaAutomation.Resources.Changes.StillThere`), so a move another
  person made since the workflow was read is not made twice; a refused move reads as a sentence
  through `MishkaAutomation.Workflow.States.message/1`.

  An archive is AshArchival's: `:archive` is a destroy that keeps the row and writes `archived_at`,
  with the state, the reason and who, and holds itself to a row that is not archived. A read holds
  no archived workflow unless the `archive` block names it; `:archived` and `:master_archived` hold
  nothing else (ADR 0058).

  The pages show one of the state words of #75 (`shown_state`): `draft` and `paused` as they are,
  and an active workflow by its newest run: `running` (queued or running, or waiting for its own
  time or its branches: a delay, the pause before a step's next try, a group), `waiting` (an open
  card: it waits for a person, `asks_now`), `failing` (it failed), else `healthy`. The Workflows
  list reads it with the newest run (`latest_run`), the last 20 (`recent_runs`), the share that finished well (`well_share`), how it starts (`trigger`,
  `trigger_kind`, `start_count`) and its steps (`step_count`), all in the page's own read: aggregates and
  calculations, and two relationship loads for the whole page.

  The list reads with `:lanes` (one site) or `:master_list` (every site, for a master on All
  sites), a page at a time. Both take `per_state`, which keeps
  the newest few of each shown state, the Board's columns
  (`MishkaAutomation.Resources.Preparations.FirstOfEachState`).

  ## Real time

  Every change is broadcast on the endpoint (`Ash.Notifier.PubSub`), so a page updates without a
  reload, in mishka_gervaz's realtime shape: `automation:workflow:created|updated|destroyed` for
  every site and `automation:workflow:<site_id>:created|updated|destroyed` for one, and
  `automation:workflow:<id>` for one workflow's page. An archive is `destroyed`, its row in the
  message with its `archived_at`.

  ## When it was last changed

  `updated_at` is when a person or an agent last changed it: "changed 3 hr. ago" in the list. What the
  engine writes on it by itself, such as a start that waits, runs skipped while a connection is refused or
  a level that drops, leaves the time as it is. A new update action belongs to one of the two, and
  `MishkaAutomation.WorkflowLanesTest` asks which.

  ## The menu count

  The number beside "Workflows" in the admin menu is the site's workflows that are not archived,
  counted after a workflow is made, archived, brought back or deleted
  (`MishkaAutomation.Resources.Notifiers.CountWorkflows`); when a node starts,
  `:count_workflows` (`@reboot`) counts every site's once.

  Another extension reacts to a workflow through mishka_installer: every action fires
  `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.event_name(MishkaAutomation.Workflow, action)`,
  such as the one after `:publish`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [
      GuardedStruct.AshResource,
      AshStateMachine,
      AshArchival.Resource,
      MishkaAutomation.Hub.AgentRules
    ],
    notifiers: [
      Ash.Notifier.PubSub,
      MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook,
      MishkaAutomation.Resources.Notifiers.CountWorkflows,
      MishkaAutomation.Resources.Notifiers.ListenedEvents,
      MishkaAutomation.Resources.Notifiers.MemoryNotices
    ],
    fragments: [
      MishkaAutomation.Resources.Fragments.WorkflowAdmin,
      MishkaAutomation.Resources.Fragments.SiteFilter,
      # Track G
      MishkaAutomation.Resources.Fragments.WorkflowStepTypes,
      # Track C
      MishkaAutomation.Resources.Fragments.WorkflowPage,
      MishkaAutomation.Resources.Fragments.WorkflowMemory,
      # Track E
      MishkaAutomation.Resources.Fragments.WorkflowTriggers,
      # Track F
      MishkaAutomation.Resources.Fragments.WorkflowTemplate,
      MishkaAutomation.Resources.Fragments.WorkflowAsk,
      MishkaAutomation.Resources.Fragments.WorkflowBot,
      MishkaAutomation.Resources.Fragments.WorkflowTrust,
      MishkaAutomation.Resources.Fragments.WorkflowSkips,
      MishkaAutomation.Resources.Fragments.WorkflowUnreadable,
      MishkaAutomation.Resources.Fragments.WorkflowStarts,
      MishkaAutomation.Resources.Fragments.WorkflowNeeds
    ]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.LevelChanged
  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  # What the engine writes on a workflow by itself: no change a person or an agent made.
  @engine_writes [
    :keep_unpublished,
    :set_candidate,
    :skip_runs,
    :stop_skipping,
    :start_waiting,
    :end_archived,
    :turning_away,
    :turned_away_over,
    :too_old_told,
    :wait_for,
    :needs_back,
    :cannot_read,
    :reads_again,
    :drop_level,
    :drop_for_checks,
    :drop_for_failures
  ]
  @archived dgettext_noop(
              "errors",
              "It is archived, so it can't be changed. Bring it back first."
            )
  @archived_already dgettext_noop(
                      "errors",
                      "It is archived already. Nothing was changed."
                    )

  postgres do
    table "mishka_automation_workflows"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :project, on_delete: :restrict
      reference :owner, on_delete: :nilify
      reference :created_by, on_delete: :nilify
      reference :paused_by, on_delete: :nilify
      reference :archived_by, on_delete: :nilify
      reference :live_version, on_delete: :nilify
      reference :candidate_version, on_delete: :nilify
      reference :skipping_connection, on_delete: :nilify
      reference :bot, on_delete: :delete
    end

    check_constraints do
      check_constraint :archived_at, "archived_at_with_its_state",
        check: "(state = 'archived') = (archived_at IS NOT NULL)",
        message: "must be set exactly while it is archived"
    end

    custom_indexes do
      index [:archived_by_id], where: "archived_by_id IS NOT NULL", all_tenants?: true
      index [:created_by_id], where: "created_by_id IS NOT NULL", all_tenants?: true
      index [:live_version_id], where: "live_version_id IS NOT NULL", all_tenants?: true

      index [:candidate_version_id],
        where: "candidate_version_id IS NOT NULL",
        all_tenants?: true

      index [:paused_by_id], where: "paused_by_id IS NOT NULL", all_tenants?: true

      index [:skipping_connection_id],
        where: "skipping_connection_id IS NOT NULL",
        all_tenants?: true

      index [:bot_id], unique: true, where: "bot_id IS NOT NULL", all_tenants?: true
      index [:site_id, :state]
      index [:project_id], all_tenants?: true
      index [:owner_id], all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    dynamic_field :draft,
      doc: "The Builder's draft as given, keys kept; `MishkaAutomation.Workflow.Draft` checks it."

    field :paused_reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"

    field :level_reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"

    field :archived_reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"
  end

  oban do
    scheduled_actions do
      schedule :count_workflows, "@reboot" do
        action :count_workflows
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.CountWorkflows)
      end

      schedule :mark_unpublished, "@reboot" do
        action :mark_unpublished
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.MarkUnpublished)
      end
    end
  end

  state_machine do
    state_attribute :state
    initial_states [:draft]
    default_initial_state :draft

    transitions do
      transition :publish, from: [:draft, :active, :paused], to: [:active, :paused]
      transition :master_publish, from: [:draft, :active, :paused], to: [:active, :paused]
      transition :go_live, from: [:draft, :active, :paused], to: [:active, :paused]
      transition :master_go_live, from: [:draft, :active, :paused], to: [:active, :paused]
      transition :restore, from: [:draft, :active, :paused], to: [:active, :paused]
      transition :master_restore, from: [:draft, :active, :paused], to: [:active, :paused]
      transition :pause, from: :active, to: :paused
      transition :master_pause, from: :active, to: :paused
      transition :resume, from: :paused, to: :active
      transition :master_resume, from: :paused, to: :active
      transition :unarchive, from: :archived, to: [:paused, :draft, :active]
      transition :master_unarchive, from: :archived, to: [:paused, :draft, :active]
    end
  end

  # An archive keeps the row; a delete is for good (`MayDelete`), and so is a template's try nobody kept.
  # A read not named here holds no archived workflow.
  archive do
    exclude_read_actions([:read, :read_any, :engine_read, :pick, :archived, :master_archived])

    exclude_destroy_actions([
      :destroy,
      :master_destroy,
      :sweep_template_try,
      :drop_template_try,
      :master_drop_template_try
    ])
  end

  # What an agent may do through the MCP hub (#193): a person publishes and raises a level.
  agent_rules do
    rule [:publish, :master_publish], :person,
      line: gettext_noop("Publish a version of a workflow")

    rule [:raise_level, :master_raise_level], :person,
      line: gettext_noop("Raise a level or a budget")
  end

  actions do
    read :read do
      description "Reads this site's workflows, a page at a time."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :list do
      description "Reads the workflows of the site's people, a page at a time: what an agent and a script list. An archived one, a try of a template, a bot's own and a trial's copy are no such workflow."
      pagination offset?: true, keyset?: true, countable: true, required?: false
      filter expr(listed)
    end

    action :count_workflows do
      description "Puts every site's number of workflows beside the menu entry, once a node starts (`MishkaAutomation.Resources.Notifiers.CountWorkflows.count_all/0`)."

      run fn _input, _context ->
        MishkaAutomation.Resources.Notifiers.CountWorkflows.count_all()
        :ok
      end
    end

    action :mark_unpublished do
      description "Says of the live workflows nothing was said of yet whether they have changes that are not published, once a node starts (`MishkaAutomation.Resources.Changes.PutUnpublished.fill/0`)."

      run fn _input, _context ->
        MishkaAutomation.Resources.Changes.PutUnpublished.fill()
        :ok
      end
    end

    update :keep_unpublished do
      description "Keeps whether its draft has changes that are not published, where nothing was said of it yet."
      accept [:unpublished]
      require_atomic? false
      # A save that said it meanwhile knows better.
      change filter(expr(is_nil(unpublished)))
    end

    read :lanes do
      description "Reads the workflows of one site, a page at a time: the Workflows list."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :per_state, :integer do
        description "Only the newest this many of each shown state, the Board's columns."
        constraints min: 1, max: 20
      end

      filter expr(listed)
      prepare MishkaAutomation.Resources.Preparations.FirstOfEachState
      prepare build(load: Lanes.site_loads())
    end

    read :master_list do
      description "Reads the workflows of every site at once: a master on All sites."
      multitenancy :bypass_all
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      argument :per_state, :integer do
        description "Only the newest this many of each shown state, the Board's columns."
        constraints min: 1, max: 20
      end

      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      filter expr(listed)
      prepare MishkaAutomation.Resources.Preparations.FirstOfEachState
      prepare build(load: Lanes.loads())
    end

    read :archived do
      description "Reads the archived workflows of one site, a page at a time: the Workflows list's Archived."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      filter expr(listed and not is_nil(archived_at))
      prepare build(load: Lanes.site_loads())
    end

    read :master_archived do
      description "Reads the archived workflows of every site at once: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      filter expr(listed and not is_nil(archived_at))
      prepare build(load: Lanes.loads())
    end

    read :read_any do
      description "Reads a workflow of any site, for the core's site check (TenantIsolation)."
      multitenancy :bypass
    end

    read :pick do
      description "Reads workflows a page at a time for a search combobox (`MishkaAutomationWeb.Pickers.workflows/2` scopes it)."
      multitenancy :bypass
      pagination offset?: true, required?: false
    end

    create :create do
      description "Starts a workflow as a draft on the person's own site: a name, and a draft from a template or an import."
      primary? true
      accept [:name, :project_id, :tell_owner]
      allow_nil_input [:project_id]
      allow_post_action_authorization? true

      argument :draft, :map do
        description "A definition to start from, as data; a manual trigger and no steps when empty."
      end

      argument :start_with, :string do
        description "How the form asked to start: `empty`; `describe`, with the sentence in `wish`; or `template`, which the form hands to the Templates page and never creates here."
        constraints match: ~r/^(empty|template|describe)$/
      end

      argument :wish, :string do
        description "What it should do, in a person's own words, for the assistant to draft (`describe`)."
        constraints max_length: 1_000
      end

      argument :template, :string do
        description "The template picked in the form; it only opens the Templates page."
      end

      argument :description, :string, constraints: [max_length: 200]
      argument :level, :integer, constraints: [min: 1, max: 2]

      argument :trigger_type, :string do
        description "How a workflow started empty starts; with it the answers below build the trigger."
        constraints match: ~r/^(manual|schedule|webhook|event|chat|signal)$/
      end

      argument :how_often, :string, constraints: [match: ~r/^(15m|hour|day|week|cron)$/]
      argument :weekday, :string, constraints: [match: ~r/^[0-6]$/]
      argument :at, :string, constraints: [match: ~r/^([01]\d|2[0-3]):[0-5]\d$/]
      argument :timezone, :string, constraints: [max_length: 64]
      argument :cron, :string, constraints: [max_length: 120]
      argument :event, :string, constraints: [max_length: 120]
      argument :verify, :string, constraints: [match: ~r/^(hmac_sha256|none)$/]
      argument :channel, :string, constraints: [max_length: 120]
      argument :signal, :string, constraints: [max_length: 120]

      argument :owner_id, :uuid do
        description "Who owns it; the person who makes it when none is given."
      end

      argument :answered_by, {:array, :uuid} do
        description "Who answers the cards of its steps that name nobody themselves."
        constraints max_length: 20
      end

      argument :card_wait, :string, constraints: [match: ~r/^(1h|4h|24h|3d)$/]
      argument :card_then, :string, constraints: [match: ~r/^(stop|next|owner)$/]

      argument :sandbox_first, :boolean do
        description "Its first draft asks for a try in the sandbox before it is published (\"Try it in the sandbox first\"); off, the to-do and the Audit leave the try out."
        default true
      end

      argument :new_project, :string do
        description "A project to make for it, by name, when none is picked: its maker is the project's first publisher."
        constraints max_length: 60
      end

      validate {TenantContext, require_master: false}
      change Changes.NewProject

      validate argument_does_not_equal(:start_with, "template"),
        message:
          dgettext_noop(
            "errors",
            "Pick a template in the list: its window on the Templates page makes the workflow."
          )

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate {MishkaAutomation.Resources.Validations.SitePeople,
                field: :answered_by, answer: true}

      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.StartDraft
      change Changes.KeepWish
      validate MishkaAutomation.Resources.Validations.MemoryOn
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
      change Changes.PutOwner

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: [by_id: actor(:id)]
    end

    create :master_create do
      description "Starts a workflow as a draft on the site a master picks in the form."
      accept [:name, :project_id, :site_id, :tell_owner]
      allow_nil_input [:project_id]
      allow_post_action_authorization? true

      argument :draft, :map do
        description "A definition to start from, as data; a manual trigger and no steps when empty."
      end

      argument :start_with, :string do
        description "How the form asked to start: `empty`; `describe`, with the sentence in `wish`; or `template`, which the form hands to the Templates page and never creates here."
        constraints match: ~r/^(empty|template|describe)$/
      end

      argument :wish, :string do
        description "What it should do, in a person's own words, for the assistant to draft (`describe`)."
        constraints max_length: 1_000
      end

      argument :template, :string do
        description "The template picked in the form; it only opens the Templates page."
      end

      argument :description, :string, constraints: [max_length: 200]
      argument :level, :integer, constraints: [min: 1, max: 2]

      argument :trigger_type, :string do
        description "How a workflow started empty starts; with it the answers below build the trigger."
        constraints match: ~r/^(manual|schedule|webhook|event|chat|signal)$/
      end

      argument :how_often, :string, constraints: [match: ~r/^(15m|hour|day|week|cron)$/]
      argument :weekday, :string, constraints: [match: ~r/^[0-6]$/]
      argument :at, :string, constraints: [match: ~r/^([01]\d|2[0-3]):[0-5]\d$/]
      argument :timezone, :string, constraints: [max_length: 64]
      argument :cron, :string, constraints: [max_length: 120]
      argument :event, :string, constraints: [max_length: 120]
      argument :verify, :string, constraints: [match: ~r/^(hmac_sha256|none)$/]
      argument :channel, :string, constraints: [max_length: 120]
      argument :signal, :string, constraints: [max_length: 120]

      argument :owner_id, :uuid do
        description "Who owns it; the person who makes it when none is given."
      end

      argument :answered_by, {:array, :uuid} do
        description "Who answers the cards of its steps that name nobody themselves."
        constraints max_length: 20
      end

      argument :card_wait, :string, constraints: [match: ~r/^(1h|4h|24h|3d)$/]
      argument :card_then, :string, constraints: [match: ~r/^(stop|next|owner)$/]

      argument :sandbox_first, :boolean do
        description "Its first draft asks for a try in the sandbox before it is published (\"Try it in the sandbox first\"); off, the to-do and the Audit leave the try out."
        default true
      end

      argument :new_project, :string do
        description "A project to make for it, by name, when none is picked: its maker is the project's first publisher."
        constraints max_length: 60
      end

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.NewProject

      validate argument_does_not_equal(:start_with, "template"),
        message:
          dgettext_noop(
            "errors",
            "Pick a template in the list: its window on the Templates page makes the workflow."
          )

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate {MishkaAutomation.Resources.Validations.SitePeople,
                field: :answered_by, answer: true}

      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.StartDraft
      change Changes.KeepWish
      validate MishkaAutomation.Resources.Validations.MemoryOn
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
      change Changes.PutOwner

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: [by_id: actor(:id)]
    end

    update :save_draft do
      description "Keeps the Builder's draft and what is still wrong with it."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :draft, :map, allow_nil?: false
      validate attribute_does_not_equal(:state, :archived), message: @archived
      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.SaveDraft

      argument :stamp, :integer do
        description "The `draft_revision` the saved draft descends from: when given, a workflow holding another one refuses the save."
      end

      argument :memory_mark, :integer do
        description "The mark of the memory limits the saving session read (`MishkaAutomation.Resources.Changes.SaveDraft.memory_mark/1`): it tells an untouched copy, which keeps the workflow's, from a person's change (#163)."
      end

      argument :run_limit_mark, :integer do
        description "The mark of the run limit the saving session read (`MishkaAutomation.Resources.Changes.SaveDraft.run_limit_mark/1`): a draft that still holds it leaves the workflow's, which its Settings tab may have changed since."
      end

      change filter(expr(draft_revision == ^arg(:stamp))), where: present(:stamp)
      change atomic_update(:draft_revision, expr(draft_revision + 1))
    end

    update :master_save_draft do
      description "Keeps the Builder's draft and what is still wrong with it, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :draft, :map, allow_nil?: false
      validate attribute_does_not_equal(:state, :archived), message: @archived
      validate MishkaAutomation.Resources.Validations.ScriptWriter
      validate MishkaAutomation.Resources.Validations.MachinePicker
      change Changes.SaveDraft

      argument :stamp, :integer do
        description "The `draft_revision` the saved draft descends from: when given, a workflow holding another one refuses the save."
      end

      argument :memory_mark, :integer do
        description "The mark of the memory limits the saving session read (`MishkaAutomation.Resources.Changes.SaveDraft.memory_mark/1`): it tells an untouched copy, which keeps the workflow's, from a person's change (#163)."
      end

      argument :run_limit_mark, :integer do
        description "The mark of the run limit the saving session read (`MishkaAutomation.Resources.Changes.SaveDraft.run_limit_mark/1`): a draft that still holds it leaves the workflow's, which its Settings tab may have changed since."
      end

      change filter(expr(draft_revision == ^arg(:stamp))), where: present(:stamp)
      change atomic_update(:draft_revision, expr(draft_revision + 1))
    end

    update :publish do
      description "Builds the draft and makes it the next version, which then runs."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :note, :string, constraints: [max_length: 500]
      argument :unchecked, :boolean, default: false
      argument :anyway, :string, constraints: [max_length: 500]
      argument :tell, :boolean, default: false
      change {Changes.Publish, source: :draft}
      change Changes.CallersGoOn
    end

    update :master_publish do
      description "Builds the draft and makes it the next version, which then runs, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :note, :string, constraints: [max_length: 500]
      argument :unchecked, :boolean, default: false
      argument :anyway, :string, constraints: [max_length: 500]
      argument :tell, :boolean, default: false
      change {Changes.Publish, source: :draft}
      change Changes.CallersGoOn
    end

    update :set_candidate do
      description "The version that takes a share of the runs, or none: a share's own (`MishkaAutomation.VersionShare`)."
      require_atomic? false
      accept [:candidate_version_id, :candidate_share]
    end

    update :restore do
      description "Publishes an earlier version again, as a new version, and makes it the draft."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :version_id, :uuid, allow_nil?: false
      argument :note, :string, constraints: [max_length: 500]
      change {Changes.Publish, source: :version}
      change Changes.CallersGoOn
      change atomic_update(:draft_revision, expr(draft_revision + 1))
    end

    update :master_restore do
      description "Publishes an earlier version again, as a new version, and makes it the draft, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :version_id, :uuid, allow_nil?: false
      argument :note, :string, constraints: [max_length: 500]
      change {Changes.Publish, source: :version}
      change Changes.CallersGoOn
      change atomic_update(:draft_revision, expr(draft_revision + 1))
    end

    update :pause do
      description "Stops it from starting runs, and keeps why and who."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :reason, :string, constraints: [max_length: 500]
      change transition_state(:paused)
      change set_attribute(:paused_reason, arg(:reason))
      change set_attribute(:paused_at, &DateTime.utc_now/0)
      change relate_actor(:paused_by, allow_nil?: true)

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:state)]
    end

    update :master_pause do
      description "Stops it from starting runs, and keeps why and who, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :reason, :string, constraints: [max_length: 500]
      change transition_state(:paused)
      change set_attribute(:paused_reason, arg(:reason))
      change set_attribute(:paused_at, &DateTime.utc_now/0)
      change relate_actor(:paused_by, allow_nil?: true)

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:state)]
    end

    update :resume do
      description "Lets a paused workflow start runs again."
      require_atomic? false
      validate {TenantContext, require_master: false}
      change transition_state(:active)
      change set_attribute(:paused_reason, nil)
      change set_attribute(:paused_by_id, nil)
      change Changes.MayAnswer
      change Changes.LetWaitingBegin
      change Changes.CallersGoOn
    end

    update :master_resume do
      description "Lets a paused workflow start runs again, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change transition_state(:active)
      change set_attribute(:paused_reason, nil)
      change set_attribute(:paused_by_id, nil)
      change Changes.MayAnswer
      change Changes.LetWaitingBegin
      change Changes.CallersGoOn
    end

    destroy :archive do
      description "Hides it from the list; its runs that have not ended are stopped a minute later. Keeps why, when and who."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_does_not_equal(:state, :archived), message: @archived_already
      argument :reason, :string, constraints: [max_length: 500]
      change filter(expr(is_nil(archived_at)))
      change set_attribute(:state, :archived)
      change set_attribute(:archived_reason, arg(:reason))
      change GuardedStruct.AshResource.Change
      change atomic_update(:archived_from, expr(state))
      change relate_actor(:archived_by, allow_nil?: true)
      change {Changes.EndArchived, do: :queue}

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:state)]
    end

    destroy :master_archive do
      description "Hides it from the list; its runs that have not ended are stopped a minute later. Keeps why, when and who, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate attribute_does_not_equal(:state, :archived), message: @archived_already
      change TenantFromSite
      argument :reason, :string, constraints: [max_length: 500]
      change filter(expr(is_nil(archived_at)))
      change set_attribute(:state, :archived)
      change set_attribute(:archived_reason, arg(:reason))
      change GuardedStruct.AshResource.Change
      change atomic_update(:archived_from, expr(state))
      change relate_actor(:archived_by, allow_nil?: true)
      change {Changes.EndArchived, do: :queue}

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:state)]
    end

    update :move do
      description "Moves it to another project of the site; publisher in both."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :project_id, :uuid, allow_nil?: false
      validate attribute_does_not_equal(:state, :archived), message: @archived
      change set_attribute(:project_id, arg(:project_id))

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.PublisherOfTarget
    end

    update :master_move do
      description "Moves it to another project of the site; publisher in both, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :project_id, :uuid, allow_nil?: false
      validate attribute_does_not_equal(:state, :archived), message: @archived
      change set_attribute(:project_id, arg(:project_id))

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.PublisherOfTarget
    end

    update :lower_level do
      description "Lowers its autonomy level at once, never raising it, and keeps why."
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate attribute_does_not_equal(:state, :archived), message: @archived
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 4]
      argument :reason, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 500]
      change Changes.LowerLevel

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:dropped, [:reason]),
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    update :master_lower_level do
      description "Lowers its autonomy level, never raising it, and keeps why, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate attribute_does_not_equal(:state, :archived), message: @archived
      change TenantFromSite
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 4]
      argument :reason, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 500]
      change Changes.LowerLevel

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:dropped, [:reason]),
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    update :unarchive do
      description "Brings it back, paused when it has a version and as a draft when not."
      require_atomic? false
      validate {TenantContext, require_master: false}
      change Changes.Unarchive
    end

    update :master_unarchive do
      description "Brings it back, paused when it has a version and as a draft when not, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change Changes.Unarchive
    end

    update :hand_over do
      description "Gives it to another owner when its owner leaves Automation: only `MishkaAutomation.Removal` calls it."
      require_atomic? false
      accept [:owner_id]
    end

    destroy :destroy do
      description "Deletes it, its versions and its runs: at once when it never ran, else once it has been archived for its site's wait (90 days unless the site sets it)."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate MishkaAutomation.Resources.Validations.MayDelete
      change Changes.DropRuns
      change Changes.DropTalk
      change Changes.CloseToAgents
    end

    destroy :master_destroy do
      description "Deletes it, its versions and its runs, on any site: a master, at once when it never ran or is archived."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {MishkaAutomation.Resources.Validations.MayDelete, master: true}
      change Changes.DropRuns
      change Changes.DropTalk
      change Changes.CloseToAgents
    end
  end

  policies do
    bypass [
      action([
        :engine_read,
        :drop_level,
        :sweep_template_try,
        :count_workflows,
        :mark_unpublished,
        :keep_unpublished,
        :start_waiting,
        :end_archived
      ]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    bypass [
      action(:drop_after_checks),
      signal_in(MishkaAutomation.Engine.Signals, :check_held)
    ] do
      authorize_if always()
    end

    bypass [
      action(:drop_after_failures),
      signal_in(MishkaAutomation.Engine.Signals, :run_ended)
    ] do
      authorize_if always()
    end

    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action([
             :hand_over,
             :count_workflows,
             :mark_unpublished,
             :keep_unpublished,
             :skip_runs,
             :stop_skipping,
             :start_waiting,
             :end_archived,
             :turning_away,
             :turned_away_over,
             :too_old_told,
             :wait_for,
             :needs_back,
             :cannot_read,
             :reads_again,
             :set_candidate
           ]) do
      forbid_if always()
    end

    # A master reaches every site's rows; a site user only its own site's.
    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer}
    end

    policy action([:create, :master_create, :save_draft, :master_save_draft]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor}
    end

    policy action([
             :publish,
             :master_publish,
             :restore,
             :master_restore,
             :pause,
             :master_pause,
             :resume,
             :master_resume,
             :archive,
             :master_archive,
             :unarchive,
             :master_unarchive,
             :destroy,
             :master_destroy,
             :move,
             :master_move,
             :lower_level,
             :master_lower_level
           ]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:workflow"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
    publish_all :update, [:id]
    publish_all :destroy, [:id]
  end

  changes do
    change Changes.StillThere, on: [:update]
    change Changes.PutUnpublished, on: [:update]

    change atomic_update(:updated_at, expr(updated_at)),
      on: [:update],
      where: action_is(@engine_writes)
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
      constraints max_length: 120
    end

    attribute :level, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1, max: 4
      description "The autonomy level of the draft, 1 (asks before every step) to 4 (runs alone)."
    end

    attribute :draft, :map do
      allow_nil? false
      public? true
      default %{}
    end

    attribute :draft_problems, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What `Draft.definition/1` says about the draft: `message`, and `group`, `step` or `pipe`."
    end

    attribute :draft_revision, :integer do
      allow_nil? false
      public? true
      default 0

      description "The draft stamp: how many times `:save_draft` kept the draft. Nothing else moves it."
    end

    attribute :unpublished, :boolean do
      public? true

      description "Whether its draft differs from its live version, as `MishkaAutomation.Builder.Publishing.changed?/1` says; nothing is said of one that is not live."
    end

    attribute :candidate_share, :integer do
      public? true

      description "On how many of a hundred new runs the candidate version answers; nil without one."
    end

    attribute :level_reason, :string, public?: true

    attribute :paused_reason, :string, public?: true

    attribute :paused_at, :utc_datetime_usec do
      public? true
      description "When it was last paused; kept after it is turned on again."
    end

    attribute :archived_reason, :string, public?: true
    attribute :archived_at, :utc_datetime_usec, public?: true

    attribute :archived_from, :atom do
      constraints one_of: [:draft, :active, :paused]
      description "The state it had when it was archived: what the Undo of that puts back."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :project, MishkaAutomation.Project do
      allow_nil? false
      public? true
      read_action :read_any
      description "Who may see, run and change it comes from the roles in this project."
    end

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Hears about failures; the person who made it until another is chosen."
    end

    belongs_to :live_version, MishkaAutomation.Version do
      public? true
      read_action :read_any
      description "The version that runs; none until the first publish."
    end

    belongs_to :candidate_version, MishkaAutomation.Version do
      public? true
      read_action :read_any

      description "The version that takes a share of the runs beside the live one (`MishkaAutomation.VersionShare`); none otherwise."
    end

    has_many :runs, MishkaAutomation.Run do
      public? true
      read_action :read_any
    end

    has_many :live_runs, MishkaAutomation.Run do
      public? true
      read_action :read_any
      filter expr(not sandbox)

      description "Its runs outside the sandbox: the only ones its state, its shares and today's count read, as a try says nothing about how the live workflow does."
    end

    has_one :latest_run, MishkaAutomation.Run do
      public? true
      read_action :read_any
      from_many? true
      filter expr(not sandbox or parent(state) == :draft)
      sort inserted_at: :desc

      description "Its newest run outside the sandbox, the one the Workflows list draws; a draft's newest try, as a draft runs nowhere else."
    end

    has_many :open_runs, MishkaAutomation.Run do
      public? true
      read_action :read_any
      filter expr(not sandbox and state in [:held, :queued, :running, :waiting])
      sort inserted_at: :desc
      limit 5

      description "Its newest 5 runs outside the sandbox that have not ended, newest first: the runs One workflow's lane may show."
    end

    has_one :asking_card, MishkaAutomation.Wait do
      public? true
      no_attributes? true
      from_many? true

      filter expr(
               run.workflow_id == parent(id) and not run.sandbox and kind == :decision and
                 state == :open
             )

      sort inserted_at: :asc

      description "The open card of its runs outside the sandbox that waits longest, however many newer runs there are."
    end

    has_many :recent_runs, MishkaAutomation.Run do
      public? true
      read_action :read_any
      filter expr(not sandbox)
      sort inserted_at: :desc
      limit 20
      description "Its last 20 runs outside the sandbox, newest first."
    end

    has_many :versions, MishkaAutomation.Version do
      public? true
      sort number: :desc
    end

    has_many :eval_suites, MishkaAutomation.EvalSuite do
      public? true
      description "The eval suite of its AI steps, once it has one."
    end

    belongs_to :created_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end

    belongs_to :paused_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end

    belongs_to :archived_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end

  calculations do
    calculate :runs_today, :integer, {MishkaAutomation.Resources.Calculations.Today, of: :runs} do
      public? true
      description "Its runs outside the sandbox today, on its site's clock."
    end

    calculate :shown_state,
              :atom,
              expr(
                cond do
                  state == :draft -> :draft
                  state == :paused -> :paused
                  state == :archived -> :archived
                  latest_run_state == :failed -> :failing
                  starts_refused -> :failing
                  asks_now -> :waiting
                  latest_run_state in [:held, :queued, :running, :waiting] -> :running
                  true -> :healthy
                end
              ) do
      public? true
      constraints one_of: [:healthy, :running, :waiting, :failing, :paused, :draft, :archived]

      description "The state the pages show (#75): its own state; for one that runs, its newest run's outside the sandbox, except that a card any of those runs waits on shows it waiting, and one that skips its runs while a connection is refused (ADR 0020) is failing. Once a start waits for that connection instead (ADR 0065) it waits: a start that waits is no failure."
    end

    calculate :urgency,
              :integer,
              expr(
                cond do
                  shown_state == :failing -> 0
                  shown_state == :waiting -> 1
                  shown_state == :running -> 2
                  true -> 3
                end
              ) do
      public? true

      description "What needs a person first, on the Overview, in the Control room and as the Workflows list's \"Needs you first\": failing, waiting for a person, running, then the rest."
    end

    calculate :trigger,
              :map,
              expr(
                if is_nil(live_version_id) do
                  fragment("(? -> 'triggers' -> 0)", draft)
                else
                  fragment("(? -> 'triggers' -> 0)", live_version.definition)
                end
              ) do
      public? true

      description "How it starts: the live version's main trigger (the first of `triggers`), or the draft's before the first publish."
    end

    calculate :trigger_kind,
              :string,
              expr(
                if is_nil(live_version_id) do
                  fragment("(? -> 'triggers' -> 0 ->> 'type')", draft)
                else
                  fragment("(? -> 'triggers' -> 0 ->> 'type')", live_version.definition)
                end
              ) do
      public? true
    end

    calculate :start_count,
              :integer,
              expr(
                if is_nil(live_version_id) do
                  fragment(
                    "jsonb_array_length(CASE WHEN jsonb_typeof(? -> 'triggers') = 'array' THEN ? -> 'triggers' ELSE '[]'::jsonb END)",
                    draft,
                    draft
                  )
                else
                  fragment(
                    "jsonb_array_length(COALESCE(? -> 'triggers', '[]'::jsonb))",
                    live_version.definition
                  )
                end
              ) do
      public? true

      description "How many starts it has: the live version's triggers, or the draft's before the first publish."
    end

    calculate :step_count,
              :integer,
              expr(
                if is_nil(live_version_id) do
                  fragment(
                    "jsonb_array_length(CASE WHEN jsonb_typeof(? -> 'steps') = 'array' THEN ? -> 'steps' ELSE '[]'::jsonb END)",
                    draft,
                    draft
                  )
                else
                  live_version.step_count
                end
              ) do
      public? true
    end

    calculate :well_share,
              :float,
              expr(
                if finished_run_count == 0 do
                  nil
                else
                  type(well_run_count, :float) / finished_run_count
                end
              ) do
      public? true

      description "The share of its finished runs outside the sandbox that finished well, with no warning; `nil` before the first."
    end
  end

  aggregates do
    count :version_count, :versions, public?: true

    max :last_number, :versions, :number do
      public? true
      multitenancy :bypass
      authorize? false
      description "The number of its newest version, live or not; nil before the first."
    end

    first :actor_role, [:project, :members], :role do
      public? true
      filter expr(user_id == ^actor(:id))
      multitenancy :bypass
      authorize? false
      description "The role the reader holds in its project, `nil` for none."
    end

    first :latest_run_state, :live_runs, :state do
      public? true
      sort inserted_at: :desc
      multitenancy :bypass
      authorize? false
    end

    exists :asks_now, [:live_runs, :waits] do
      public? true
      filter expr(kind == :decision and state == :open)
      multitenancy :bypass
      authorize? false

      description "Whether a run of it outside the sandbox waits for a person: an open decision card, not a timer or its branches."
    end

    count :run_count, :runs do
      public? true
      multitenancy :bypass
      authorize? false
    end

    count :live_run_count, :live_runs do
      public? true
      multitenancy :bypass
      authorize? false
      description "How many runs it had outside the sandbox."
    end

    count :open_run_count, :live_runs do
      public? true
      filter expr(state in [:held, :queued, :running, :waiting])
      multitenancy :bypass
      authorize? false

      description "How many of its runs outside the sandbox have not ended: held, queued, running or waiting."
    end

    count :finished_run_count, :live_runs do
      public? true
      filter expr(state in [:succeeded, :failed])
      multitenancy :bypass
      authorize? false
    end

    count :well_run_count, :live_runs do
      public? true
      filter expr(state == :succeeded and not warned)
      multitenancy :bypass
      authorize? false
    end
  end
end
