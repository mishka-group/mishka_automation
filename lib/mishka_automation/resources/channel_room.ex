# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelRoom do
  @moduledoc """
  One place of a chat an account of the site is in (#48, #60): a private chat, a group or a channel.
  It appears by itself with the first thing heard there
  (`MishkaAutomation.Channels.Inbox`), under the name the platform gives it, and is never made by
  hand. `out_at` is when the account was taken out of it; being heard from again puts it back.

  A person sets two things (`:arrange`). `mentions_only?` drops at the door what is not meant for the
  account, so it is never kept; it matters only where the account hears every message. `paused_at` holds the room: what is meant for the account is kept, and what
  the site says waits, until the room goes on.

  Its table and its form are in `MishkaAutomation.Resources.Fragments.ChannelRoomAdmin`. The rooms of
  an account that was disconnected go 30 days later (`:trimmed`, the nightly trim).

  `:see`, `:left` and `:engine_read` are the inbox's own. Every write publishes `"room"` on
  `MishkaAutomation.Topics.bots/1`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.ChannelRoomAdmin]

  alias MishkaAutomation.Resources.Changes.ChannelRoomArrange
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:channels:write", "admin:api:automation:channels:write"]
  @readers ["admin:dashboard:automation:channels", "admin:api:automation:channels"] ++ @writers
  @engine [:engine_read, :see, :left, :trimmed]

  postgres do
    table "mishka_automation_channel_rooms"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
    end

    custom_indexes do
      index [:account_id, :seen_at], all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The rooms of the site's chat accounts."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The rooms of every site's chat accounts: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination offset?: true, keyset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The inbox's read: every site's rooms when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :see do
      description "The inbox: something was heard in this room, for the first time or again."
      accept [:account_id, :external_id, :name, :kind]
      upsert? true
      upsert_identity :one_of_the_account
      upsert_fields [:name, :kind, :seen_at, :out_at]
      change SiteFromTenant
      change set_attribute(:seen_at, &DateTime.utc_now/0)
      change set_attribute(:out_at, nil)
    end

    update :left do
      description "The inbox: the account was taken out of the room."
      accept []
      change set_attribute(:out_at, &DateTime.utc_now/0)
    end

    destroy :trimmed do
      description "One room of an account that was disconnected long ago, which the nightly trim deletes."
    end

    update :arrange do
      description "How the site is there: whether it hears only what is meant for it, and whether the room is held."
      require_atomic? false
      accept [:mentions_only?, :work, :cards?]
      argument :paused, :boolean
      validate {TenantContext, require_master: false}
      change ChannelRoomArrange
    end

    update :master_arrange do
      description "How any site is in one of its rooms: a master."
      require_atomic? false
      accept [:mentions_only?, :work, :cards?]
      multitenancy :bypass
      argument :paused, :boolean
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change ChannelRoomArrange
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

    policy action_type(:update) do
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

    publish_all :create, [:site_id, "bots"], event: "room"
    publish_all :update, [:site_id, "bots"], event: "room"
  end

  validations do
    validate one_of(:work, MishkaAutomation.Channels.Rules.people()), where: [present(:work)]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :external_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
      description "The platform's own id of it."
    end

    attribute :name, :string do
      public? true
      constraints max_length: 200
      description "What the platform calls it; a private chat has the name of its person."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :group
      constraints one_of: [:direct, :group, :channel]
    end

    attribute :seen_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When something was last heard in it."
    end

    attribute :out_at, :utc_datetime_usec do
      public? true
      description "When the account was taken out of it; nil while it is in it."
    end

    attribute :mentions_only?, :boolean do
      allow_nil? false
      public? true
      default false

      description "Whether only what is meant for the account is heard there, where it hears every message."
    end

    attribute :work, :string do
      public? true
      constraints max_length: 20

      description "Who may start a workflow from it, when that is stricter than its account's rule (`MishkaAutomation.Channels.Rules`)."
    end

    attribute :cards?, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether the decision cards of the site are shown there."
    end

    attribute :paused_at, :utc_datetime_usec do
      public? true
      description "When a person held it; nil while it goes on."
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

    belongs_to :account, MishkaAutomation.ChannelAccount, allow_nil?: false, public?: true

    has_many :deliveries, MishkaAutomation.ChannelDelivery do
      destination_attribute :room_id
      public? true
    end
  end

  calculations do
    calculate :account_name, :string, expr(account.name) do
      public? true
      description "What the chat calls the account that is in it."
    end
  end

  identities do
    identity :one_of_the_account, [:account_id, :external_id]
  end
end
