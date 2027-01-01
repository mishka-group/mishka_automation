# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotTeam do
  @moduledoc """
  A team of bots (#58): a few bots with one job, one mailbox, one budget and a lead, and a person who
  answers for it (`owner`).

  ## What it holds together

    * **Its bots.** A bot is in one team or on its own (`MishkaAutomation.Bot`'s `team_id`). One of them
      is the `lead`, who gets what is written to the team.
    * **Its level**, which no bot of it is above. It goes up with its lead and down at once, for all of
      them (`MishkaAutomation.Bots.Levels`).
    * **Its mailbox** is the items of its bots that came to them in the team
      (`MishkaAutomation.BotItem`'s `team_id`).
    * **Its budget** is a `MishkaAutomation.Budget` of the scope `:team`: every call of its bots counts
      against it, it warns at its line, and at its cap one card in Decisions asks for more.
    * **Its project** is where the spend of its bots counts too; without one, where a bot's own does.

  ## Held

  A team is held by a person, or by several (`MishkaAutomation.BotHold`), and by its budget once that is
  spent. A held team starts nothing, and what reaches it waits. It works again when every hold is
  lifted.

  ## Who may do what

  Reading takes the bots area, changing one its write area, on the person's own site; a master works on
  any site. The budget a new team starts with is set with it; from then on the budget's own rules say who
  may change it (`MishkaAutomation.Budget`).

  An archived team (AshArchival's soft destroy) never comes back: its bots work on their own again or are
  archived with it. The reads here answer archived teams too.

  ## Real time

  Each write is told on the site's bots topic (`MishkaAutomation.Topics.bots/1`) as `team`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.BotTeamAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Levels

  alias MishkaAutomation.Resources.Changes.{
    BotAsksUp,
    BotTeamEnds,
    BotTeamLowered,
    BotTeamMade,
    StillAsOpened
  }

  alias MishkaAutomation.Resources.Validations.{BotTeamLead, OnSite}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{SameSiteReference, TenantContext}

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  # The first members of a new team, by the keys of their templates.
  @members [max_length: 12, items: [max_length: 40]]
  @told [:name, :job, :project_id, :owner_id, :held_mail, :depth, :stuck, :quiet]
  @archived dgettext_noop("errors", "This team is archived.")

  postgres do
    table "mishka_automation_bot_teams"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :project, on_delete: :nilify
      reference :owner, on_delete: :nilify
      reference :lead, on_delete: :nilify
      reference :archived_by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:owner_id], where: "owner_id IS NOT NULL", all_tenants?: true
      index [:lead_id], where: "lead_id IS NOT NULL", all_tenants?: true
      index [:archived_by_id], where: "archived_by_id IS NOT NULL", all_tenants?: true
    end
  end

  archive do
    exclude_read_actions([:read, :read_any, :master_get, :list, :master_list])
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=40)"

    field :job, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=160)"
  end

  actions do
    read :read do
      description "The teams of bots of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :read_any do
      description "Reads a team of any site for the pages of its bots and its mailbox, whichever site the reader stands on."
      multitenancy :bypass
    end

    read :master_get do
      description "Reads one team of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :create do
      description "Makes a team with its lead and its budget, all of it or nothing. Without a lead it takes no work."
      primary? true
      accept [:level | @told]
      argument :lead_id, :uuid
      argument :lead_name, :string, constraints: [max_length: 40]
      argument :lead_model_id, :uuid
      argument :cap, :decimal, allow_nil?: false, default: 20, constraints: [min: 1, max: 500]
      argument :warn_at, :integer, allow_nil?: false, default: 80, constraints: [min: 1, max: 99]

      argument :at_limit, :atom,
        allow_nil?: false,
        default: :ask,
        constraints: [one_of: [:ask, :cheaper]]

      argument :from, :string, constraints: [max_length: 40]
      argument :members, {:array, :string}, default: [], constraints: @members

      validate {TenantContext, require_master: false}
      change BotTeamMade
    end

    create :master_create do
      description "Makes a team on the site a master picks."
      accept [:site_id, :level | @told]
      argument :lead_id, :uuid
      argument :lead_name, :string, constraints: [max_length: 40]
      argument :lead_model_id, :uuid
      argument :cap, :decimal, allow_nil?: false, default: 20, constraints: [min: 1, max: 500]
      argument :warn_at, :integer, allow_nil?: false, default: 80, constraints: [min: 1, max: 99]

      argument :at_limit, :atom,
        allow_nil?: false,
        default: :ask,
        constraints: [one_of: [:ask, :cheaper]]

      argument :from, :string, constraints: [max_length: 40]
      argument :members, {:array, :string}, default: [], constraints: @members

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change BotTeamMade
    end

    update :edit do
      description "Changes what a team is for, who answers for it, or which of its bots leads."
      primary? true
      require_atomic? false
      accept [:lead_id | @told]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:archived_at, nil), message: @archived
      change {StillAsOpened, fields: [:lead_id | @told]}
    end

    update :master_edit do
      description "Changes a team of any site: a master."
      require_atomic? false
      accept [:lead_id | @told]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:archived_at, nil), message: @archived
      change {StillAsOpened, fields: [:lead_id | @told]}
    end

    update :led do
      description "Automation's own: names the lead a new team was made with."
      require_atomic? false
      accept [:lead_id]
    end

    update :lower do
      description "Lowers the level of a team at once, and of every bot of it that works above that."
      require_atomic? false
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 3]
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      validate {TenantContext, require_master: false}
      validate attribute_equals(:archived_at, nil), message: @archived
      change BotTeamLowered
    end

    update :master_lower do
      description "Lowers the level of a team of any site at once: a master."
      require_atomic? false
      multitenancy :bypass
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 3]
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 200]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate attribute_equals(:archived_at, nil), message: @archived
      change BotTeamLowered
    end

    update :ask_up do
      description "Asks a person who may raise levels to raise a team one level, with the evidence of its lead: a card in Decisions."
      require_atomic? false
      argument :to_id, :uuid, allow_nil?: false
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 400]
      validate {TenantContext, require_master: false}
      change BotAsksUp
    end

    update :master_ask_up do
      description "Asks to raise a team of any site one level: a master."
      require_atomic? false
      multitenancy :bypass
      argument :to_id, :uuid, allow_nil?: false
      argument :why, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 400]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change BotAsksUp
    end

    update :leveled do
      description "Automation's own: the level its lead was raised to, or fell to."
      require_atomic? false
      accept [:level]
    end

    destroy :archive do
      description "Ends a team for good, with a reason: it takes no more work, and what waits in its mailbox is told, moved to another team or closed. Its bots go on alone, or end with it."
      require_atomic? false
      accept [:archive_note]
      require_attributes [:archive_note]
      argument :bots, :atom, default: :keep, constraints: [one_of: [:keep, :archive]]
      argument :mail, :atom, default: :tell, constraints: [one_of: [:tell, :move, :close]]
      argument :to_team_id, :uuid
      validate {TenantContext, require_master: false}
      validate data_one_of(:archived_at, [nil]), message: @archived
      change filter(expr(is_nil(archived_at)))
      change relate_actor(:archived_by, allow_nil?: true)
      change BotTeamEnds
    end

    destroy :master_archive do
      description "Ends a team of any site for good: a master."
      require_atomic? false
      accept [:archive_note]
      require_attributes [:archive_note]
      multitenancy :bypass
      argument :bots, :atom, default: :keep, constraints: [one_of: [:keep, :archive]]
      argument :mail, :atom, default: :tell, constraints: [one_of: [:tell, :move, :close]]
      argument :to_team_id, :uuid
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate data_one_of(:archived_at, [nil]), message: @archived
      change filter(expr(is_nil(archived_at)))
      change relate_actor(:archived_by, allow_nil?: true)
      change BotTeamEnds
    end
  end

  policies do
    policy action([:led, :leveled]) do
      forbid_if always()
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

    publish_all :create, [[nil, :site_id], "bots"], event: "team"
    publish_all :update, [[nil, :site_id], "bots"], event: "team"
    publish_all :destroy, [[nil, :site_id], "bots"], event: "team"
  end

  validations do
    validate {SameSiteReference,
              field: :owner_id,
              resource: User,
              label: dgettext_noop("errors", "person"),
              shared?: :master,
              read_action: :related},
             before_action?: true

    validate {OnSite,
              field: :project_id,
              resource: MishkaAutomation.Project,
              message: gettext_noop("Pick a project of this site.")}

    validate {BotTeamLead, []}, on: [:update]

    validate numericality(:level, less_than_or_equal_to: Levels.start()),
      on: [:create],
      message:
        dgettext_noop(
          "errors",
          "A higher level needs evidence and a person who may raise levels. Ask to go up on its page."
        )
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
      description "Shown on cards, in chats and in the activity log."
    end

    attribute :job, :string do
      allow_nil? false
      public? true
      constraints max_length: 160
      description "Its one job, in a sentence."
    end

    attribute :level, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 1, max: 4

      description "How much its bots may do alone; one of them can be lower, never higher."
    end

    attribute :depth, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 1, max: 3

      description "How deep a part may go from bot to bot (`MishkaAutomation.Bots.Handoffs`), never in a circle."
    end

    attribute :stuck, :atom do
      allow_nil? false
      public? true
      default :ask
      constraints one_of: [:ask, :lead]

      description "What becomes of an item that woke its bot three times with no answer: a person is asked, or its lead gets it."
    end

    attribute :quiet, :atom do
      allow_nil? false
      public? true
      default :none
      constraints one_of: [:none, :night, :weekend]

      description "When what nobody wrote waits: never, 22:00 to 07:00, or on Saturday and Sunday. A person still wakes it."
    end

    attribute :held_mail, :atom do
      allow_nil? false
      public? true
      default :keep
      constraints one_of: [:keep, :tell]

      description "What whoever writes to it while it is held hears: nothing, or that it takes longer."
    end

    attribute :archived_at, :utc_datetime_usec, public?: true
    attribute :archive_note, :string, public?: true, constraints: [max_length: 200]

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
      public? true
      read_action :read_any
      description "The project the spend of its bots counts in."
    end

    belongs_to :owner, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "The person who answers for it."
    end

    belongs_to :lead, MishkaAutomation.Bot do
      public? true
      read_action :read_any
      description "The bot that gets what is written to the team."
    end

    belongs_to :archived_by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end

    has_many :bots, MishkaAutomation.Bot do
      destination_attribute :team_id
      read_action :read_any
      public? true
    end

    has_many :items, MishkaAutomation.BotItem do
      destination_attribute :team_id
      public? true
      description "Its mailbox."
    end

    has_many :wakes, MishkaAutomation.Run do
      through [:bots, :workflow, :runs]
      description "The wakes of its bots, each a run."
    end

    has_many :asks, MishkaAutomation.Wait do
      through [:bots, :asks]
      description "What its bots asked a person, each a wait."
    end

    has_many :holds, MishkaAutomation.BotHold do
      destination_attribute :team_id
      read_action :read_any
      public? true
      filter expr(is_nil(lifted_at))
      description "The holds of people that are not lifted."
    end
  end

  calculations do
    calculate :held, :boolean, expr(exists(holds, true)) do
      public? true
      description "Whether a person holds it. Its budget holds it too, which `numbers` says."
    end

    calculate :started, :boolean, expr(exists(items, not is_nil(taken_at))) do
      public? true
      description "Whether one of its bots ever woke in it."
    end

    calculate :owner_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :owner_id} do
      public? true
      description "Who answers for it, as the reader may read them."
    end

    calculate :numbers, :map, MishkaAutomation.Resources.Calculations.BotTeamNumbers do
      description "Its mail, its wakes and its budget, as its page and its card say them."
    end

    calculate :tiles, {:array, :map}, MishkaAutomation.Resources.Calculations.BotTeamTiles do
      description "Its bots with what each does now, the lead first, as its card draws them."
    end
  end
end
