# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelAccount do
  @moduledoc """
  One account of a site on a chat platform (#48, #61): the bot a person made there, connected in the
  steps the platform's guide says (`MishkaAutomation.Channels.Platform.Guide`). A site may have
  several on one platform, and one of them at a time is being connected.

  | `state` | What it means |
  |---|---|
  | `:connecting` | its steps are not done, `step` says how far; what arrives is kept and told to nobody |
  | `:connected` | it is heard and answered |
  | `:paused` | a person holds it: what arrives is kept, and told once it goes on |
  | `:failing` | the platform refuses its secret; `failure` says why |
  | `:disconnected` | its secrets are gone, and every request is refused |

  `token` is the last part of the address the platform calls (`MishkaAutomation.Channels.Accounts`).
  It finds the row and proves nothing. It stays when the account is connected again; the secrets the
  site makes do not.

  `sealed_secrets` holds every secret of the account, sealed together
  (`MishkaAutomation.Channels.Secrets`): never public, returned by no action, and gone at once when
  the account is disconnected. `settings` holds the rest of what was typed, and `hints` the ends of
  each value, which a page shows in its place.

  `found` keeps, by the number of its step, what the platform said when it was asked, a sentence
  each. A step back takes them away, so the platform is asked again.

  Each step is one action, which refuses what is not its turn
  (`MishkaAutomation.Resources.Changes.ChannelAccountStep`). A master's twin of each works on the site
  of the row, or the one it names. `:shaken`, `:heard_from` and `:engine_read` are the door's and its
  job's, and `:spoken_with` is the outbox's (`MishkaAutomation.Channels.Outbox`).

  Every write publishes `"account"` on `MishkaAutomation.Topics.bots/1`. The steps that may begin or end a kept
  connection publish it on `"automation:channel_accounts"` too (`MishkaAutomation.Channels.Sockets.Keeper`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.Resources.Changes.{ChannelAccountRule, ChannelAccountStep}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:channels:write", "admin:api:automation:channels:write"]
  @readers ["admin:dashboard:automation:channels", "admin:api:automation:channels"] ++ @writers
  @engine [:engine_read, :shaken, :heard_from, :spoken_with]

  postgres do
    table "mishka_automation_channel_accounts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    identity_wheres_to_sql one_connecting: "state = 'connecting'"

    references do
      reference :site, on_delete: :delete
      reference :connected_by, on_delete: :nilify
    end

    custom_indexes do
      index [:connected_by_id], where: "connected_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The accounts of the site on its chat platforms."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The accounts of every site on their chat platforms: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :asc, id: :asc])
      pagination offset?: true, keyset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The door's and the jobs' read: every site's accounts when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :connect do
      description "Begins to connect an account on a chat platform, or goes on with the one that was begun."
      accept [:platform]
      upsert? true
      upsert_identity :one_connecting
      upsert_fields [:updated_at]
      validate {TenantContext, require_master: false}
      change SiteFromTenant
      change {ChannelAccountStep, step: :connect}
    end

    create :master_connect do
      description "Begins to connect an account of the site a master names on a chat platform, or goes on with the one that was begun."
      accept [:platform, :site_id]
      upsert? true
      upsert_identity :one_connecting
      upsert_fields [:updated_at]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :connect}
    end

    update :check do
      description "Asks the platform who the typed secrets belong to, and seals them when it knows them."
      require_atomic? false
      accept []
      argument :values, :map, allow_nil?: false, sensitive?: true
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :check}
    end

    update :master_check do
      description "Asks the platform who the typed secrets of any site's account belong to, and seals them when it knows them: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :values, :map, allow_nil?: false, sensitive?: true
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :check}
    end

    update :set_up do
      description "Tells the platform where this site listens."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :set_up}
    end

    update :master_set_up do
      description "Tells the platform where the site of any account listens: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :set_up}
    end

    update :next do
      description "Goes to the next step of connecting; after the last one the account is connected."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :next}
    end

    update :master_next do
      description "Goes to the next step of connecting any site's account: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :next}
    end

    update :back do
      description "Goes one step of connecting back; what was found there is asked again."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :back}
    end

    update :master_back do
      description "Goes one step of connecting any site's account back: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :back}
    end

    update :listen do
      description "Chooses how much the account hears, one of its platform's ways."
      require_atomic? false
      accept []
      argument :way, :string, allow_nil?: false
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :listen}
    end

    update :master_listen do
      description "Chooses how much any site's account hears: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :way, :string, allow_nil?: false
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :listen}
    end

    update :rule do
      description "Changes what the people of the chat may do with the site, what goes out there by itself, and for how long its messages are kept."
      require_atomic? false
      accept []
      argument :ask, :string, constraints: [max_length: 20]
      argument :work, :string, constraints: [max_length: 20]
      argument :roles, {:array, :map}, constraints: [max_length: 50]
      argument :answer, :string, constraints: [max_length: 20]
      argument :reply, :string, constraints: [max_length: 20]
      argument :a_writer, :integer
      argument :a_room, :integer
      argument :a_run, :integer
      argument :letters, :integer
      argument :links, :string, constraints: [max_length: 20]
      argument :keep_days, :integer, constraints: [min: 1, max: 365]
      validate {TenantContext, require_master: false}
      change get_and_lock_for_update()
      change ChannelAccountRule
    end

    update :master_rule do
      description "Changes what the people of any site's chat may do with it, what goes out there by itself, and for how long its messages are kept: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :ask, :string, constraints: [max_length: 20]
      argument :work, :string, constraints: [max_length: 20]
      argument :roles, {:array, :map}, constraints: [max_length: 50]
      argument :answer, :string, constraints: [max_length: 20]
      argument :reply, :string, constraints: [max_length: 20]
      argument :a_writer, :integer
      argument :a_room, :integer
      argument :a_run, :integer
      argument :letters, :integer
      argument :links, :string, constraints: [max_length: 20]
      argument :keep_days, :integer, constraints: [min: 1, max: 365]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change get_and_lock_for_update()
      change ChannelAccountRule
    end

    update :start_over do
      description "Removes what was typed and begins the steps again. Connects an account that failed or was disconnected again too."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :start_over}
    end

    update :master_start_over do
      description "Begins the steps of any site's account again: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :start_over}
    end

    update :pause do
      description "Holds the account: what arrives is kept, and nothing is told or sent."
      require_atomic? false
      accept []
      argument :why, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :pause}
    end

    update :master_pause do
      description "Holds any site's account: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :why, :string, constraints: [max_length: 300]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :pause}
    end

    update :resume do
      description "Turns a held or failing account on again: what was kept is told and sent now."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :resume}
    end

    update :master_resume do
      description "Turns any site's held or failing account on again: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :resume}
    end

    update :disconnect do
      description "Ends the account: the platform is told, and its secrets are removed for good."
      require_atomic? false
      accept []
      argument :why, :string, allow_nil?: false, constraints: [max_length: 300]
      validate {TenantContext, require_master: false}
      change {ChannelAccountStep, step: :disconnect}
    end

    update :master_disconnect do
      description "Ends any site's account: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      argument :why, :string, allow_nil?: false, constraints: [max_length: 300]
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {ChannelAccountStep, step: :disconnect}
    end

    update :shaken do
      description "The door: the platform tested the address and was answered."
      accept []
      change set_attribute(:shaken_at, &DateTime.utc_now/0)
    end

    update :heard_from do
      description "The door's job: something arrived."
      accept []
      change set_attribute(:heard_at, &DateTime.utc_now/0)
    end

    update :spoken_with do
      description "The outbox: whether the platform still knows the account's secret."
      accept [:refusals, :state, :failure]
      change filter(expr(state == :connected))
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
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [:site_id, "bots"], event: "account"
    publish_all :update, [:site_id, "bots"], event: "account"

    # What a person changes may begin or end a kept connection (`MishkaAutomation.Channels.Sockets`).
    for step <- ~w(next listen start_over resume disconnect)a,
        name <- [step, :"master_#{step}"] do
      publish name, "channel_accounts", event: "account"
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :platform, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
      description "The key of its `MishkaAutomation.Channels.Platform`."
    end

    attribute :name, :string do
      public? true
      constraints max_length: 200
      description "What the platform calls it; nil until its secrets were checked."
    end

    attribute :external_id, :string do
      public? true
      constraints max_length: 200
      description "The platform's own id of it; nil until its secrets were checked."
    end

    attribute :token, :string do
      allow_nil? false
      sensitive? true
      constraints max_length: 80
      description "The last part of its address: it finds the row and proves nothing."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :connecting
      constraints one_of: [:connecting, :connected, :paused, :failing, :disconnected]
    end

    attribute :step, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0, max: 50
      description "The step of its platform's guide it is at while it is connecting, from 0."
    end

    attribute :way, :string do
      public? true
      constraints max_length: 40
      description "The way of its platform it listens in; nil: the first."
    end

    attribute :settings, :map do
      allow_nil? false
      public? true
      default %{}
      description "What was typed that is no secret."
    end

    attribute :hints, :map do
      allow_nil? false
      public? true
      default %{}
      description "The ends of each typed value, shown in its place."
    end

    attribute :found, :map do
      allow_nil? false
      public? true
      default %{}

      description "What the platform said at each step, a list of sentences by the number of the step."
    end

    attribute :sealed_secrets, :string do
      sensitive? true
      description "Every secret of it, sealed together; nil once it is disconnected."
    end

    attribute :keep_days, :integer do
      allow_nil? false
      public? true
      default 90
      constraints min: 1, max: 365
      description "For how many days what it heard is kept."
    end

    attribute :rules, :map do
      allow_nil? false
      public? true
      default %{}

      description "What the people of the chat may do with the site (`MishkaAutomation.Channels.Rules`)."
    end

    attribute :failure, :string, public?: true, constraints: [max_length: 500]

    attribute :refusals, :integer do
      allow_nil? false
      public? true
      default 0

      description "How often in a row the platform did not know its secret when something was sent."
    end

    attribute :shaken_at, :utc_datetime_usec do
      public? true
      description "When the platform last tested its address."
    end

    attribute :heard_at, :utc_datetime_usec do
      public? true
      description "When something last arrived from it."
    end

    attribute :connected_at, :utc_datetime_usec, public?: true
    attribute :paused_at, :utc_datetime_usec, public?: true

    attribute :ended_at, :utc_datetime_usec do
      public? true
      description "When it was disconnected; its rooms are kept for 30 days from then."
    end

    attribute :why, :string do
      public? true
      constraints max_length: 300
      description "Why it is paused or was disconnected, in the words of who did it."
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

    belongs_to :connected_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who did its last step."
    end

    has_many :events, MishkaAutomation.ChannelEvent do
      destination_attribute :account_id
      public? true
    end

    has_many :rooms, MishkaAutomation.ChannelRoom do
      destination_attribute :account_id
      public? true
    end

    has_many :identities, MishkaAutomation.ChannelIdentity do
      destination_attribute :account_id
      public? true
    end

    has_one :socket, MishkaAutomation.ChannelSocket do
      destination_attribute :account_id
      public? true
      description "How its kept connection stands, for one that has it."
    end

    has_many :deliveries, MishkaAutomation.ChannelDelivery do
      destination_attribute :account_id
      public? true
    end
  end

  calculations do
    calculate :connected_by_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :connected_by_id} do
      public? true
      description "Who connected it, as the reader may read them."
    end
  end

  aggregates do
    count :rooms_in, :rooms do
      filter expr(is_nil(out_at))
      description "How many rooms it is in."
    end

    count :groups_in, :rooms do
      filter expr(is_nil(out_at) and kind == :group)
      description "How many of them are groups."
    end

    count :channels_in, :rooms do
      filter expr(is_nil(out_at) and kind == :channel)
      description "How many of them are channels."
    end

    max :last_heard, :rooms, :seen_at do
      description "When somebody wrote there last."
    end

    list :team_names, :rooms, :team_name do
      uniq? true
      filter expr(is_nil(out_at) and not is_nil(team_id))
      description "The names of the teams that live in its rooms."
    end

    count :teams_here, :rooms do
      field :team_id
      uniq? true
      filter expr(is_nil(out_at))
      description "How many teams of bots live in its rooms."
    end

    count :linked, :identities do
      description "How many people linked their account of the site there."
    end

    count :heard_today, :events do
      filter expr(state != :refused and inserted_at >= start_of_day(now(), "Etc/UTC"))
      description "How much was heard today."
    end

    count :sent_today, :deliveries do
      filter expr(sent_at >= start_of_day(now(), "Etc/UTC"))
      description "How many messages arrived there today."
    end

    count :failed, :deliveries do
      filter expr(state == :failed)
      description "How many messages were not delivered."
    end

    count :uncertain, :deliveries do
      filter expr(state == :uncertain)
      description "How many messages may have arrived."
    end

    first :last_failure, :deliveries, :note do
      filter expr(state == :failed)
      sort inserted_at: :desc
      description "Why the newest message that was not delivered was not."
    end
  end

  identities do
    identity :one_connecting, [:platform] do
      where expr(state == :connecting)

      message "Another account of this platform is being connected. Finish it or start it over first."
    end

    identity :one_of_the_platform, [:platform, :external_id] do
      message "This account is on this site already. Open its platform's page and connect it again there."
    end

    identity :token, [:token], all_tenants?: true
  end
end
