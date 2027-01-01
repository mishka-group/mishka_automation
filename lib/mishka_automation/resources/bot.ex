# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bot do
  @moduledoc """
  A bot of a site (#38, #59): a name, one narrow job, a model, what it may use and its limits. It
  works for the person who answers for it (`owner`), on its own or in a team
  (`team`, `MishkaAutomation.BotTeam`), never at a higher level than that.

  ## Its account

  It acts under an account of its own (`account`, `MishkaAutomation.Bots.Account`), made with it, which
  nobody can sign in to. What it does stands under its name.

  ## States

  A bot is on unless it is paused (`paused_at`, by whom and why) or archived (`archived_at`). `state`
  says it in one word, with `awake` while it works on an item and `asleep` while it does not. A paused
  bot, and one whose team a person holds (`held`), starts nothing, and what waits for it stays in its mailbox. An archived one also loses what its
  account holds, and the hub's keys that act as it are revoked in the same transaction
  (`MishkaAutomation.Resources.Changes.BotEnds`).

  ## Its own schedule

  With a `schedule`, a cron line in the time zone of its site, it wakes by itself: at `next_wake_at` its job is put in
  its mailbox (`:on_schedule`, `MishkaAutomation.Resources.Changes.BotSchedule`).

  ## Who may do what

  Reading takes the bots area of Automation, changing one its write area
  (`admin:dashboard:automation:bots`, `:bots:write`), on the person's own site; a master works on any
  site. A person gives a bot only the tools they may use themselves
  (`MishkaAutomation.BotTool`, `MishkaAutomation.Bots.Tools.beyond/3`).

  ## Archived

  An archive is AshArchival's: `:archive` is a destroy that keeps the row and writes `archived_at`, and the
  reads here answer archived bots too, so a page lists them last and `:restore` finds them.

  ## Real time

  Each write is told on the site's bots topic (`MishkaAutomation.Topics.bots/1`) as `bot`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshOban, GuardedStruct.AshResource],
    notifiers: [
      Ash.Notifier.PubSub,
      MishkaAutomation.Resources.Notifiers.AskBotEvals,
      MishkaAutomation.Resources.Notifiers.CountBots
    ],
    fragments: [MishkaAutomation.Resources.Fragments.BotAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.FollowLevel

  alias MishkaAutomation.Resources.Changes.{
    BotAsksUp,
    BotBack,
    BotEnds,
    BotIs,
    BotJoins,
    BotMade,
    BotMoves,
    BotSchedule,
    StillAsOpened
  }

  alias MishkaAutomation.Resources.Notifiers.CountBots
  alias MishkaAutomation.Resources.Validations.{BotMemories, BotNotLead, OnSite}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{SameSiteReference, TenantContext}

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  # What a person edits. Who saves later writes over none of it unseen.
  @told [
    :name,
    :job,
    :words,
    :persona,
    :model_id,
    :fallback_id,
    :owner_id,
    :level,
    :at_once,
    :wakes_a_day,
    :run_minutes,
    :skills,
    :memories,
    :signals,
    :guest_a_day,
    :room_a_day,
    :schedule
  ]

  @tools [max_length: 40, items: [max_length: 200]]
  @archived dgettext_noop("errors", "This bot is archived. Restore it first.")

  @paused dgettext_noop("errors", "This bot is paused already.")
  @on dgettext_noop("errors", "This bot is on already.")

  postgres do
    table "mishka_automation_bots"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :restrict
      reference :owner, on_delete: :nilify
      reference :model, on_delete: :nilify
      reference :fallback, on_delete: :nilify
      reference :team, on_delete: :nilify
      reference :paused_by, on_delete: :nilify
      reference :archived_by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:account_id], unique: true, all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:model_id], where: "model_id IS NOT NULL", all_tenants?: true
      index [:fallback_id], where: "fallback_id IS NOT NULL", all_tenants?: true
      index [:team_id], where: "team_id IS NOT NULL", all_tenants?: true
      index [:paused_by_id], where: "paused_by_id IS NOT NULL", all_tenants?: true
      index [:archived_by_id], where: "archived_by_id IS NOT NULL", all_tenants?: true
      index [:next_wake_at], where: "next_wake_at IS NOT NULL", all_tenants?: true
    end
  end

  archive do
    exclude_read_actions([
      :read,
      :by_account,
      :read_any,
      :engine_read,
      :master_get,
      :list,
      :master_list
    ])
  end

  oban do
    triggers do
      trigger :on_schedule do
        action :on_schedule
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                not is_nil(schedule) and next_wake_at <= now() and is_nil(paused_at) and
                  is_nil(archived_at)
              )

        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Bots.Workers.OnSchedule)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.OnSchedule)
      end
    end

    scheduled_actions do
      schedule :count_bots, "@reboot" do
        action :count_bots
        queue(:automation)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Bots.Workers.CountBots)
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=40)"

    field :job, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=160)"

    field :words, :string, derives: "sanitize(trim) validate(optional=[string, max_len=4000])"

    field :persona, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"
  end

  actions do
    action :count_bots do
      description "Puts every site's number of bots beside the menu entry, once a node starts."

      run fn _input, _context ->
        CountBots.count_all()
        :ok
      end
    end

    read :read do
      description "The bots of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :by_account do
      description "Automation's own: bots of any site, by their accounts and for the numbers of People."
      multitenancy :bypass
    end

    read :read_any do
      description "Reads a bot of any site for the pages of its team and its mailbox, whichever site the reader stands on."
      multitenancy :bypass
    end

    read :engine_read do
      description "The jobs' read: every site's bots when no tenant is given (their schedulers), one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :master_get do
      description "Reads one bot of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :create do
      description "Makes a bot on the person's own site, with an account of its own. It is asleep until something reaches it."
      primary? true
      accept [:team_id | @told]
      argument :tools, {:array, :string}, default: [], constraints: @tools
      validate {TenantContext, require_master: false}
      validate BotMemories
      change BotMade
      change BotSchedule
    end

    create :master_create do
      description "Makes a bot on the site a master picks."
      accept [:site_id, :team_id | @told]
      argument :tools, {:array, :string}, default: [], constraints: @tools
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate BotMemories
      change BotMade
      change BotSchedule
    end

    update :edit do
      description "Changes who a bot is, what it may use or its limits. Its next wake uses the change."
      primary? true
      require_atomic? false
      accept @told
      validate {TenantContext, require_master: false}
      validate attribute_equals(:archived_at, nil), message: @archived
      validate BotMemories
      change {StillAsOpened, fields: @told}
      change BotIs
      change BotSchedule
    end

    update :master_edit do
      description "Changes a bot of any site: a master."
      require_atomic? false
      accept @told
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:archived_at, nil), message: @archived
      validate BotMemories
      change {StillAsOpened, fields: @told}
      change BotIs
      change BotSchedule
    end

    update :move do
      description "Moves a bot to another team, or out of its team without one. What waits for it goes along, and it works at the team's level at most."
      require_atomic? false
      accept [:team_id]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:archived_at, nil), message: @archived
      validate BotNotLead
      change BotJoins
    end

    update :master_move do
      description "Moves a bot of any site to another team of that site: a master."
      require_atomic? false
      accept [:team_id]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:archived_at, nil), message: @archived
      validate BotNotLead
      change BotJoins
    end

    update :on_schedule do
      description "The engine: a time of its schedule came, so its job is in its mailbox."
      require_atomic? false
      accept []
      change {BotSchedule, due: true}
    end

    update :pause do
      description "Stops a bot from waking. A run that is going finishes, and what waits stays in its mailbox."
      require_atomic? false
      accept [:pause_note]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:archived_at, nil), message: @archived
      validate attribute_equals(:paused_at, nil), message: @paused
      change set_attribute(:paused_at, &DateTime.utc_now/0)
      change relate_actor(:paused_by, allow_nil?: true)
      change {BotMoves, to: :pause}
    end

    update :master_pause do
      description "Stops a bot of any site from waking: a master."
      require_atomic? false
      accept [:pause_note]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:archived_at, nil), message: @archived
      validate attribute_equals(:paused_at, nil), message: @paused
      change set_attribute(:paused_at, &DateTime.utc_now/0)
      change relate_actor(:paused_by, allow_nil?: true)
      change {BotMoves, to: :pause}
    end

    update :resume do
      description "Lets a paused bot wake again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate present(:paused_at), message: @on
      change set_attribute(:paused_at, nil)
      change set_attribute(:paused_by_id, nil)
      change set_attribute(:pause_note, nil)
      change {BotMoves, to: :resume}
      change BotSchedule
    end

    update :master_resume do
      description "Lets a paused bot of any site wake again: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate present(:paused_at), message: @on
      change set_attribute(:paused_at, nil)
      change set_attribute(:paused_by_id, nil)
      change set_attribute(:pause_note, nil)
      change {BotMoves, to: :resume}
      change BotSchedule
    end

    destroy :archive do
      description "Ends a bot, with a reason: it never wakes, its account holds nothing and its agent keys are revoked. Its record and runs are kept."
      require_atomic? false
      accept [:archive_note]
      require_attributes [:archive_note]
      validate {TenantContext, require_master: false}
      validate data_one_of(:archived_at, [nil]), message: @archived
      validate BotNotLead
      change filter(expr(is_nil(archived_at)))
      change relate_actor(:archived_by, allow_nil?: true)
      change {BotMoves, to: :archive}
      change BotEnds
    end

    destroy :master_archive do
      description "Ends a bot of any site, with a reason: a master."
      require_atomic? false
      accept [:archive_note]
      require_attributes [:archive_note]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate data_one_of(:archived_at, [nil]), message: @archived
      validate BotNotLead
      change filter(expr(is_nil(archived_at)))
      change relate_actor(:archived_by, allow_nil?: true)
      change {BotMoves, to: :archive}
      change BotEnds
    end

    update :restore do
      description "Brings an archived bot back, asleep. Its agent keys stay revoked."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      validate present(:archived_at), message: @on
      change set_attribute(:archived_at, nil)
      change set_attribute(:archived_by_id, nil)
      change set_attribute(:archive_note, nil)
      change set_attribute(:paused_at, nil)
      change set_attribute(:paused_by_id, nil)
      change set_attribute(:pause_note, nil)
      change {BotMoves, to: :restore}
      change BotSchedule
      change BotBack
    end

    update :master_restore do
      description "Brings an archived bot of any site back, asleep: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate present(:archived_at), message: @on
      change set_attribute(:archived_at, nil)
      change set_attribute(:archived_by_id, nil)
      change set_attribute(:archive_note, nil)
      change set_attribute(:paused_at, nil)
      change set_attribute(:paused_by_id, nil)
      change set_attribute(:pause_note, nil)
      change {BotMoves, to: :restore}
      change BotSchedule
      change BotBack
    end

    update :ask_up do
      description "Asks a person who may raise levels to raise a bot one level, with the evidence of its wakes: a card in Decisions."
      require_atomic? false
      argument :to_id, :uuid, allow_nil?: false
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 400]
      validate {TenantContext, require_master: false}
      change BotAsksUp
    end

    update :master_ask_up do
      description "Asks to raise a bot of any site one level: a master."
      require_atomic? false
      multitenancy :bypass
      argument :to_id, :uuid, allow_nil?: false
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 400]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change BotAsksUp
    end

    update :leveled do
      description "Automation's own: the level the workflow it runs as was raised to, or fell to."
      require_atomic? false
      accept [:level]
    end

    update :timed do
      description "Automation's own: when its schedule wakes it next, after its site's time zone changed."
      require_atomic? false
      accept [:next_wake_at]
    end

    action :follow_level do
      description "The level of a workflow moved (`:level_changed`): the bot that runs as it works at that level, and the team it stands for follows."
      transaction? true
      argument :signal, MishkaAutomation.Engine.Signals.LevelChanged, allow_nil?: false
      run FollowLevel
    end
  end

  policies do
    bypass [action(:follow_level), signal_in(MishkaAutomation.Engine.Signals, :level_changed)] do
      authorize_if always()
    end

    bypass [action([:engine_read, :on_schedule]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:by_account, :leveled, :timed, :follow_level, :engine_read, :on_schedule]) do
      forbid_if always()
    end

    policy action(:count_bots) do
      authorize_if AshOban.Checks.AshObanInteraction
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [[nil, :site_id], "bots"], event: "bot"
    publish_all :update, [[nil, :site_id], "bots"], event: "bot"
    publish_all :destroy, [[nil, :site_id], "bots"], event: "bot"
  end

  validations do
    # Also what keeps the account of a bot on its site: the core asks every such link before it lets
    # an account move to another site or to none.
    validate {SameSiteReference,
              field: :account_id,
              resource: User,
              label: dgettext_noop("errors", "account"),
              read_action: :related},
             before_action?: true

    validate {SameSiteReference,
              field: :owner_id,
              resource: User,
              label: dgettext_noop("errors", "person"),
              shared?: :master,
              read_action: :related},
             before_action?: true

    validate {OnSite,
              field: :team_id,
              resource: MishkaAutomation.BotTeam,
              where: [archived_at: nil],
              message: gettext_noop("Pick a team of this site.")},
             where: [changing(:team_id)]

    validate {OnSite,
              field: :model_id,
              resource: MishkaAutomation.Model,
              message: gettext_noop("Pick a model of this site.")}

    validate {OnSite,
              field: :fallback_id,
              resource: MishkaAutomation.Model,
              message: gettext_noop("Pick a model of this site.")}

    validate compare(:fallback_id, is_not_equal: :model_id),
      where: [present([:fallback_id, :model_id])],
      message: gettext_noop("Pick another model than its own.")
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
      constraints max_length: 40
      description "Shown in chats, on cards and in the activity log."
    end

    attribute :job, :string do
      allow_nil? false
      public? true
      constraints max_length: 160
      description "Its one narrow job, in a sentence."
    end

    attribute :words, :string do
      public? true
      constraints max_length: 4000
      description "Its role in its own words: what it does, what it never does, who it asks."
    end

    attribute :persona, :string do
      public? true
      constraints max_length: 120
      description "A few words about its tone."
    end

    attribute :skills, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 10, items: [max_length: 120]
      description "The skills of the site it loads when the work calls for them, by their names."
    end

    attribute :memories, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      constraints max_length: 10

      description "The memories shared with the site its searches are kept to; none is every one of them."
    end

    attribute :signals, {:array, :string} do
      allow_nil? false
      public? true
      default []

      constraints max_length: 10,
                  items: [max_length: 120, match: ~r/^[a-z0-9_]+(\.[a-z0-9_]+)*$/]

      description "The named signals of the site that wake it, by their names (`MishkaAutomation.Bots.Signals`)."
    end

    attribute :level, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 1, max: 4

      description "How much it may do alone, as of a workflow; a new one starts at 2 at most, and more is asked for (`:ask_up`)."
    end

    attribute :at_once, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1, max: 10

      description "Runs at once, at most; a wake over it waits. A run that waits for a person does not count."
    end

    attribute :wakes_a_day, :integer do
      allow_nil? false
      public? true
      default 30
      constraints min: 1, max: 500
    end

    attribute :run_minutes, :integer do
      allow_nil? false
      public? true
      default 10
      constraints min: 1, max: 120
      description "A run ends after so many minutes."
    end

    attribute :guest_a_day, :integer do
      allow_nil? false
      public? true
      default 20
      constraints min: 1, max: 200

      description "Answers a day, at most, to one writer in a chat who has no account of the site."
    end

    attribute :room_a_day, :integer do
      allow_nil? false
      public? true
      default 200
      constraints min: 1, max: 2_000
      description "Answers a day, at most, in one room of a chat."
    end

    attribute :schedule, :string do
      public? true
      constraints max_length: 100

      description "When it wakes by itself, a cron line in the time zone of its site; nil when only something that reaches it does."
    end

    attribute :next_wake_at, :utc_datetime_usec do
      public? true
      description "When its schedule wakes it next."
    end

    attribute :paused_at, :utc_datetime_usec, public?: true
    attribute :pause_note, :string, public?: true, constraints: [max_length: 200]
    attribute :archived_at, :utc_datetime_usec, public?: true
    attribute :archive_note, :string, public?: true, constraints: [max_length: 200]

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    has_many :items, MishkaAutomation.BotItem do
      public? true
      description "Its mailbox."
    end

    has_one :workflow, MishkaAutomation.Workflow do
      public? true
      read_action :read_any
      description "What it runs as (`MishkaAutomation.Bots.Body`)."
    end

    has_many :wakes, MishkaAutomation.Run do
      through [:workflow, :runs]
      description "Its wakes, each a run."
    end

    has_many :asks, MishkaAutomation.Wait do
      through [:workflow, :runs, :waits]
      description "What the runs it woke for asked of people."
    end

    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :account, User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
      read_action :related
      sortable? false
      description "The account it acts under; nobody signs in to it."
    end

    belongs_to :owner, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "The person who answers for it."
    end

    has_many :tools, MishkaAutomation.BotTool do
      public? true
      read_action :read_any
      sort name: :asc
      description "What it may use, each with its policy."
    end

    belongs_to :team, MishkaAutomation.BotTeam do
      public? true
      read_action :read_any
      description "The team it is in; nil for a bot on its own."
    end

    belongs_to :model, MishkaAutomation.Model do
      public? true
      description "The model it thinks with; the one of the site's default job when empty."
    end

    belongs_to :fallback, MishkaAutomation.Model do
      public? true

      description "The model asked when its own one is down or refuses; without one the wake ends without an answer. The site's default job has its own."
    end

    belongs_to :paused_by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end

    belongs_to :archived_by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :level_changed, :follow_level
    end
  end

  calculations do
    calculate :state,
              :atom,
              expr(
                cond do
                  not is_nil(archived_at) -> :archived
                  not is_nil(paused_at) -> :paused
                  exists(team.holds, true) -> :held
                  exists(items, state == :taken) -> :awake
                  true -> :asleep
                end
              ) do
      public? true
      constraints one_of: [:awake, :asleep, :paused, :held, :archived]
    end

    calculate :owner_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :owner_id} do
      public? true
      description "Who answers for it, as the reader may read them."
    end

    calculate :numbers, :map, MishkaAutomation.Resources.Calculations.BotNumbers do
      public? true
      description "Its wakes and items of today, what it holds, and what it spent this month."
    end
  end
end
