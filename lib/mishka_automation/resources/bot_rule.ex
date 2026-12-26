# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotRule do
  @moduledoc """
  A rule a person gave a bot to keep (#59, "A rule to keep"): one sentence or two that every later wake
  is told before the message it woke for (`MishkaAutomation.Bots.Rules`), so it holds after the talk it was said in.

  A rule said to a bot of a team holds for the whole team, now and for every bot that joins; one said to a bot
  on its own is that bot's. So a rule has a bot or a team, never both. There are at most 30 of each.

  It is written by whoever may change the bot, since it changes what the bot does as its job does. No message
  of a guest becomes one, and no tool of the hub is given to a bot that writes one.

  Each write is told on the site's bots topic (`MishkaAutomation.Topics.bots/1`) as `rule`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub, MishkaAutomation.Resources.Notifiers.AskBotEvals]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.BotRuleHolds
  alias MishkaAutomation.Resources.Validations.OnSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  @given [:bot_id, :team_id, :text]

  postgres do
    table "mishka_automation_bot_rules"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :bot, on_delete: :delete
      reference :team, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    check_constraints do
      check_constraint :bot_id, "one_keeper", check: "num_nonnulls(bot_id, team_id) = 1"
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:bot_id, :id], where: "bot_id IS NOT NULL", all_tenants?: true
      index [:team_id, :id], where: "team_id IS NOT NULL", all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end
  end

  guardedstruct do
    auto_wire true
    field :text, :string, derives: "sanitize(trim) validate(string, not_empty, max_len=600)"
  end

  actions do
    read :read do
      description "The rules the bots of the person's own site keep, each a bot's or a team's."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :read_any do
      description "Reads the rules of a bot of any site for its page, whichever site the reader stands on."
      multitenancy :bypass
    end

    read :master_get do
      description "Reads one rule of a bot of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :keep do
      description "Gives a bot or a team a rule to keep. One given to a bot of a team holds for the team."
      primary? true
      accept @given
      validate {TenantContext, require_master: false}
      change relate_actor(:by, allow_nil?: true)
      change BotRuleHolds
    end

    create :master_keep do
      description "Gives a bot or a team of the site a master names a rule to keep."
      accept [:site_id | @given]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:by, allow_nil?: true)
      change BotRuleHolds
    end

    destroy :take_away do
      description "Takes a rule away: the next wake is not told it."
      primary? true
      validate {TenantContext, require_master: false}
    end

    destroy :master_take_away do
      description "Takes a rule of a bot of any site away: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy action_type([:read, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [[nil, :site_id], "bots"], event: "rule"
    publish_all :destroy, [[nil, :site_id], "bots"], event: "rule"
  end

  validations do
    validate present([:bot_id, :team_id], exactly: 1), on: [:create]

    validate {OnSite,
              field: :bot_id,
              resource: MishkaAutomation.Bot,
              where: [archived_at: nil],
              message: gettext_noop("This bot is not here.")},
             on: [:create]

    validate {OnSite,
              field: :team_id,
              resource: MishkaAutomation.BotTeam,
              where: [archived_at: nil],
              message: gettext_noop("This team is not here.")},
             on: [:create]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :text, :string do
      allow_nil? false
      public? true
      constraints max_length: 600
      description "The rule, as the person said it."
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

    belongs_to :bot, MishkaAutomation.Bot do
      public? true
      read_action :read_any
      description "The bot that keeps it, when it is in no team."
    end

    belongs_to :team, MishkaAutomation.BotTeam do
      public? true
      read_action :read_any
      description "The team whose bots all keep it."
    end

    belongs_to :by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who gave it."
    end
  end

  calculations do
    calculate :by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :by_id} do
      public? true
      description "Who gave it, as the reader may read them."
    end
  end
end
