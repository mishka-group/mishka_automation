# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelLinkCode do
  @moduledoc """
  A code that links a person of the site to who they are in a chat (#48, #60): for one person, for
  one use, and until `until`. The code is in the metadata `code` of the row `:make` answers, once;
  the row keeps its hash alone (`MishkaAutomation.Channels.People`).

  Whoever holds it acts in the chat as its person, so `:make` takes a person the actor may make one
  for (`MishkaAutomation.Resources.Changes.ChannelLinkCodeMake`). A code that was used or that ended
  is deleted by the nightly trim.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [MishkaAutomation.Resources.Fragments.ChannelLinkCodeAdmin]

  alias MishkaAutomation.Resources.Changes.ChannelLinkCodeMake
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.{SiteFromTenant, TenantFromSite}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:channels:write", "admin:api:automation:channels:write"]
  @engine [:engine_read, :use, :trimmed]

  postgres do
    table "mishka_automation_channel_link_codes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :account, on_delete: :delete
      reference :user, on_delete: :delete
      reference :made_by, on_delete: :nilify
    end

    custom_indexes do
      index [:account_id], all_tenants?: true
      index [:user_id], all_tenants?: true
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

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:made_by)
      change ChannelLinkCodeMake
    end

    update :use do
      description "The inbox: the code was sent, and does not work any more."
      accept []
      change filter(expr(is_nil(used_at)))
      change set_attribute(:used_at, &DateTime.utc_now/0)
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

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @writers}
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
      allow_nil? false
      public? true
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  identities do
    identity :one_code, [:code_hash]
  end
end
