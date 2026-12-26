# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BotTalk do
  @moduledoc """
  A talk with a bot that a person took over (#59, #58): "Answer in its place" on the admin, or "Talk to a
  person" in a chat. While the row stands, the bot is silent in that talk: what arrives waits for a
  person.

  A talk is what one bot and one writer say to each other: `key` names it, as
  `MishkaAutomation.BotItem`'s `talk` does. `by` is the person who has it, nil while nobody took it yet.

  It ends when it is given back, or by itself at `until`, 24 hours after its last message (`:expire`). What
  still waits for a person in it then goes to the bot (`MishkaAutomation.Bots.Mail.back/1`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Changes.BotTalkBack
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]
  @hours 24

  @doc "How many hours after its last message a talk goes back to its bot by itself."
  @spec hours() :: pos_integer()
  def hours, do: @hours

  postgres do
    table "mishka_automation_bot_talks"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :bot, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id], all_tenants?: true
      index [:bot_id], all_tenants?: true
      index [:until], all_tenants?: true
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :expire do
        action :expire
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(until <= now())
        queue(:automation)
        scheduler_cron("* * * * *")
        max_attempts(3)
        worker_module_name(MishkaAutomation.Bots.Workers.ExpireTalk)
        scheduler_module_name(MishkaAutomation.Bots.Schedulers.ExpireTalk)
      end
    end
  end

  actions do
    read :read do
      description "The talks of the person's own site that a person took over."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_get do
      description "Reads one talk of any site by id: a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The `:expire` trigger's read: every site's talks when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :take do
      description "The engine: a talk is a person's from now on, or stays theirs."
      accept [:bot_id, :key, :by_id]
      upsert? true
      upsert_identity :one_talk
      upsert_fields [:by_id, :until]
      change SiteFromTenant
      change set_attribute(:until, &__MODULE__.ends_at/0)
    end

    update :heard do
      description "The engine: a message came in the talk, so its hours begin again."
      accept []
      change set_attribute(:until, &__MODULE__.ends_at/0)
    end

    destroy :give_back do
      description "Gives a talk back to its bot, which then answers what still waits in it."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      change BotTalkBack
    end

    destroy :master_give_back do
      description "Gives a talk of any site back to its bot: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change BotTalkBack
    end

    destroy :forget do
      description "The engine: its writer asked to be forgotten, so the talk is gone (`MishkaAutomation.Bots.Forget`)."
    end

    destroy :expire do
      description "The engine: a day passed with no message, so the talk is the bot's again."
      require_atomic? false
      change filter(expr(until <= now()))
      change BotTalkBack
    end
  end

  policies do
    bypass [action([:engine_read, :forget, :expire]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:engine_read, :take, :heard, :forget, :expire]) do
      forbid_if always()
    end

    policy action_type([:read, :destroy]) do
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

    publish_all :create, [[nil, :site_id], "bots"], event: "talk"
    publish_all :destroy, [[nil, :site_id], "bots"], event: "talk"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :key, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "Which talk of the bot, as its items name it."
    end

    attribute :until, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When the bot has it again by itself."
    end

    create_timestamp :inserted_at, public?: true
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

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "The person who has it; nil while nobody took it."
    end
  end

  calculations do
    calculate :by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :by_id} do
      public? true
      description "Who has it, as the reader may read them."
    end
  end

  identities do
    identity :one_talk, [:bot_id, :key]
  end

  @doc false
  @spec ends_at() :: DateTime.t()
  def ends_at, do: DateTime.add(DateTime.utc_now(), @hours, :hour)
end
