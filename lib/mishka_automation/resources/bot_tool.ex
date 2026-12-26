# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotTool do
  @moduledoc """
  A tool of a bot with its policy for this bot (#59, "Tools it may call"): it runs alone, a person
  is asked first, or it is never used. The strictest answer wins (`MishkaAutomation.Bots.Tools`).

  A tool is given with why, by a person who may use it themselves, and starts with "Asks first". Each
  write is carried in the same transaction to the bot's account and to the workflow it runs as
  (`MishkaAutomation.Resources.Changes.BotToolCarried`), so its next wake uses it. A bot has no way to
  write one: no tool of the hub that changes Automation is given to a bot.

  Each write is told on the site's bots topic (`MishkaAutomation.Topics.bots/1`) as `tool`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaAutomation.Resources.Notifiers.AskBotEvals],
    fragments: [MishkaAutomation.Resources.Fragments.BotToolAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.BotToolCarried
  alias MishkaAutomation.Resources.Validations.{BotToolFits, OnSite}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers
  @given [:bot_id, :name, :policy, :why]

  postgres do
    table "mishka_automation_bot_tools"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :bot, on_delete: :delete
      reference :given_by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:bot_id, :name], all_tenants?: true
      index [:given_by_id], where: "given_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The tools of the bots of the person's own site, each with its policy."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :read_any do
      description "Reads the tools of a bot of any site for its page, whichever site the reader stands on."
      multitenancy :bypass
    end

    read :master_get do
      description "Reads one tool of a bot of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :give do
      description "Gives a bot a tool, with why. It asks first unless another policy is named."
      primary? true
      accept @given
      validate {TenantContext, require_master: false}
      validate BotToolFits
      change relate_actor(:given_by, allow_nil?: true)
      change BotToolCarried
    end

    create :master_give do
      description "Gives a bot of the site a master names a tool, with why."
      accept [:site_id | @given]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate BotToolFits
      change relate_actor(:given_by, allow_nil?: true)
      change BotToolCarried
    end

    create :made_with do
      description "Automation's own: a tool a bot is made with (`MishkaAutomation.Resources.Changes.BotMade`)."
      accept [:bot_id, :name, :policy, :given_by_id]
    end

    update :allow do
      description "Changes what a bot may do with a tool: alone, after a person said yes, or never."
      primary? true
      require_atomic? false
      accept [:policy]
      validate {TenantContext, require_master: false}
      validate BotToolFits
      change BotToolCarried
    end

    update :master_allow do
      description "Changes what a bot of any site may do with a tool: a master."
      require_atomic? false
      accept [:policy]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate BotToolFits
      change BotToolCarried
    end

    destroy :take do
      description "Takes a tool away from a bot: its next wake is not offered it."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      change BotToolCarried
    end

    destroy :master_take do
      description "Takes a tool away from a bot of any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change BotToolCarried
    end
  end

  policies do
    policy action(:made_with) do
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

    publish_all :create, [[nil, :site_id], "bots"], event: "tool"
    publish_all :update, [[nil, :site_id], "bots"], event: "tool"
    publish_all :destroy, [[nil, :site_id], "bots"], event: "tool"
  end

  validations do
    validate {OnSite,
              field: :bot_id,
              resource: MishkaAutomation.Bot,
              where: [archived_at: nil],
              message: gettext_noop("This bot is not here.")},
             on: [:create]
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
      constraints max_length: 200
      description "The tool, by the name the MCP hub knows."
    end

    attribute :policy, :atom do
      allow_nil? false
      public? true
      default :ask
      constraints one_of: [:alone, :ask, :never]
      description "What the bot may do with it: alone, after a person said yes, or never."
    end

    attribute :why, :string do
      public? true
      constraints max_length: 120
      description "Why the bot needs it, for the others."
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
      allow_nil? false
      public? true
      read_action :read_any
    end

    belongs_to :given_by, User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who gave it."
    end
  end

  calculations do
    calculate :given_by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :given_by_id} do
      public? true
      description "Who gave it, as the reader may read them."
    end

    calculate :calls_today, :integer, MishkaAutomation.Resources.Calculations.BotToolCalls do
      public? true
      description "How often the bot called it today, a day of its site's time zone."
    end
  end

  identities do
    identity :once, [:bot_id, :name], message: "has this tool already"
  end
end
