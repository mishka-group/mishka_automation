# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelIdentity do
  @moduledoc """
  A person of a chat who linked their account of the site (#48, #60): on this chat account
  `external_id` is `user_id`. Who has no such row is a guest
  (`MishkaAutomation.Channels.People`).

  It is written when somebody sends a code (`MishkaAutomation.ChannelLinkCode`), the only way in: a
  later code of another person takes its place. A person unlinks themselves (`:unlink`), and so does
  whoever may change the site's chats. It goes with the account and with the person.

  `direct_room` is where they write to the bot alone, once they did: their decision cards arrive there
  (`MishkaAutomation.Channels.Cards`).

  Every write but that one publishes `"identity"` on `MishkaAutomation.Topics.bots/1`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.ChannelIdentityAdmin]

  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.SiteFromTenant
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:channels:write", "admin:api:automation:channels:write"]
  @readers ["admin:dashboard:automation:channels", "admin:api:automation:channels"] ++ @writers
  @engine [:engine_read, :link, :writes_in, :trimmed]

  postgres do
    table "mishka_automation_channel_identities"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
      reference :user, on_delete: :delete
      reference :direct_room, on_delete: :nilify
    end

    custom_indexes do
      index [:account_id], all_tenants?: true
      index [:user_id], all_tenants?: true
      index [:direct_room_id], where: "direct_room_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The people of the site's chats who linked their account."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The people of every site's chats who linked their account: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination offset?: true, keyset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The inbox's read: who somebody in a chat is for the site."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :link do
      description "The inbox: this person of the chat sent a code, and is its person from now on."
      accept [:account_id, :external_id, :name, :user_id]
      upsert? true
      upsert_identity :one_of_the_account
      upsert_fields [:name, :user_id, :updated_at]
      change SiteFromTenant
    end

    update :writes_in do
      description "The inbox: they wrote to the bot alone in this room."
      accept [:direct_room_id]
    end

    destroy :unlink do
      description "The person is a guest there again."
      require_atomic? false
      validate {TenantContext, require_master: false}
    end

    destroy :master_unlink do
      description "A person of any site is a guest in its chat again: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    destroy :trimmed do
      description "One person of an account that was disconnected long ago, which the nightly trim deletes."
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
      authorize_if {OwnRow, by: [:user_id]}
    end

    policy action_type(:destroy) do
      authorize_if {AccessPermissions, permissions: @writers}
      authorize_if {OwnRow, by: [:user_id]}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [:site_id, "bots"], event: "identity"
    publish_all :destroy, [:site_id, "bots"], event: "identity"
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
      description "The platform's own id of the person."
    end

    attribute :name, :string do
      public? true
      constraints max_length: 200
      description "What the platform called them when they sent the code."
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

    belongs_to :direct_room, MishkaAutomation.ChannelRoom do
      public? true
      description "Where they write to the bot alone; nothing until they did."
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
    end
  end

  calculations do
    calculate :account_on?, :boolean, expr(account.state != :disconnected) do
      description "Whether the account of the site there is connected; nobody is heard once it was disconnected."
    end

    calculate :account_name, :string, expr(account.name) do
      public? true
      description "What the chat calls the account they are linked on."
    end

    calculate :person_name,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :user_id} do
      public? true
      description "Who they are on the site, as the reader may read them."
    end
  end

  identities do
    identity :one_of_the_account, [:account_id, :external_id]
  end
end
