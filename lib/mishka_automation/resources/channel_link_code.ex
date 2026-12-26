# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelLinkCode do
  @moduledoc """
  A code that links a person of the site to who they are in a chat (#48, #60), until `until`. One for a person
  (`user_id`) works once. One for whoever has it has no person and links nobody by itself: each of at most `uses`
  people who sign in on the site gets a code of their own with it (`:through`,
  `MishkaAutomation.Channels.People.claim/3`), which goes with it when it is ended (`:take_back`). The code is in the metadata `code` of the row `:make` answers, once;
  the row keeps its hash alone (`MishkaAutomation.Channels.People`).

  Whoever holds it acts in the chat as its person, so `:make` takes a person the actor may make one
  for (`MishkaAutomation.Resources.Changes.ChannelLinkCodeMake`). A code that was used or that ended
  is deleted by the nightly trim. Every write publishes `"code"` on `MishkaAutomation.Topics.bots/1`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.ChannelLinkCodeAdmin]

  alias MishkaAutomation.Resources.Calculations.PersonName
  alias MishkaAutomation.Resources.Changes.ChannelLinkCodeMake
  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:channels:write", "admin:api:automation:channels:write"]
  @engine [:engine_read, :use, :through, :took, :trimmed]

  postgres do
    table "mishka_automation_channel_link_codes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
      reference :user, on_delete: :delete
      reference :made_by, on_delete: :nilify
      reference :through, on_delete: :delete
    end

    custom_indexes do
      index [:account_id], all_tenants?: true
      index [:user_id], where: "user_id IS NOT NULL", all_tenants?: true
      index [:through_id], where: "through_id IS NOT NULL", all_tenants?: true
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true
      index [:until], all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The codes of the site that link a person to a chat, without the codes themselves."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "The codes of every site that link a person to a chat: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [inserted_at: :desc, id: :desc])
      pagination offset?: true, keyset?: true, countable: true, required?: false
      validate {TenantContext, require_master: true}
    end

    read :engine_read do
      description "The inbox's read: the code somebody sent."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :make do
      description "Makes a code that links one person of the site to who they are in a chat."
      accept [:account_id, :user_id]

      argument :minutes, :integer,
        default: 15,
        constraints: [min: 5, max: 1_440],
        description: "How long it works."

      argument :whom, :atom,
        default: :one,
        constraints: [one_of: [:one, :any]],
        description:
          "`:one` for the person of `user_id`; `:any` for whoever has it, who signs in on the site and gets a code of their own with it."

      argument :uses, :integer,
        default: 1,
        constraints: [min: 1, max: 100],
        description: "How many people a code for whoever has it serves."

      argument :email, :boolean,
        default: false,
        description:
          "Also sends a code for one person to the address of their account on the site."

      validate {TenantContext, require_master: false}
      change SiteFromTenant
      change relate_actor(:made_by)
      change ChannelLinkCodeMake
    end

    create :master_make do
      description "Makes a code for a person of the site a master names."
      accept [:account_id, :user_id, :site_id]

      argument :minutes, :integer,
        default: 15,
        constraints: [min: 5, max: 1_440],
        description: "How long it works."

      argument :whom, :atom,
        default: :one,
        constraints: [one_of: [:one, :any]],
        description:
          "`:one` for the person of `user_id`; `:any` for whoever has it, who signs in on the site and gets a code of their own with it."

      argument :uses, :integer,
        default: 1,
        constraints: [min: 1, max: 100],
        description: "How many people a code for whoever has it serves."

      argument :email, :boolean,
        default: false,
        description:
          "Also sends a code for one person to the address of their account on the site."

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:made_by)
      change ChannelLinkCodeMake
    end

    create :through do
      description "The page of the site: whoever is signed in gets a code of their own with one for whoever has it."
      accept [:account_id, :user_id, :through_id, :until]
      change SiteFromTenant
      change ChannelLinkCodeMake
    end

    update :took do
      description "One more person got a code of their own with this one, while it has a use left."
      accept []
      change filter(expr(used < uses))
      change atomic_update(:used, expr(used + 1))
    end

    update :use do
      description "The inbox: the code was sent, and does not work any more."
      accept []
      change filter(expr(is_nil(used_at)))
      change set_attribute(:used_at, &DateTime.utc_now/0)
    end

    destroy :take_back do
      description "The code does not work any more, and neither does one somebody got with it."
      require_atomic? false
      validate {TenantContext, require_master: false}
    end

    destroy :master_take_back do
      description "A code of any site does not work any more: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    destroy :trimmed do
      description "One code that was used or that ended, which the nightly trim deletes."
    end
  end

  policies do
    bypass [action(@engine), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@engine) do
      forbid_if always()
    end

    policy action_type([:read, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
      authorize_if {OwnRow, by: [:user_id]}
    end

    # Everybody may link themselves.
    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: @writers}
      authorize_if relating_to_actor(:user)
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"

    publish_all :create, [:site_id, "bots"], event: "code"
    publish_all :update, [:site_id, "bots"], event: "code"
    publish_all :destroy, [:site_id, "bots"], event: "code"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :code_hash, :string do
      allow_nil? false
      sensitive? true
      constraints max_length: 64
      description "The hash of the code: the code itself is kept nowhere."
    end

    attribute :until, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When it ends."
    end

    attribute :used_at, :utc_datetime_usec do
      public? true
      description "When it was sent, by its person or by anybody; nil while it works."
    end

    attribute :uses, :integer do
      allow_nil? false
      default 1
      public? true
      constraints min: 1, max: 100
      description "How many people it serves: one, unless it is for whoever has it."
    end

    attribute :used, :integer do
      allow_nil? false
      default 0
      public? true
      constraints min: 0
      description "How many people got a code of their own with it."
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

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Whom it links; nobody for a code for whoever has it."
    end

    belongs_to :through, MishkaAutomation.ChannelLinkCode do
      public? true
      description "The code for whoever has it that this person got theirs with."
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  calculations do
    calculate :account_name, :string, expr(account.name) do
      public? true
      description "What the chat calls the account it is for."
    end

    calculate :person_name, :string, {PersonName, by: :user_id} do
      public? true
      description "Whom it links, as the reader may read them."
    end

    calculate :maker_name, :string, {PersonName, by: :made_by_id} do
      public? true
      description "Who made it, as the reader may read them."
    end
  end

  identities do
    identity :one_code, [:code_hash]
  end
end
