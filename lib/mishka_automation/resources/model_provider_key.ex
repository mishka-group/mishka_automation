# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ModelProviderKey do
  @moduledoc """
  One key of a model provider (`MishkaAutomation.ModelProvider`, ADR 0042): a key is a connection
  of the site (`MishkaAutomation.Connection`, of the kind `api_key` or `bearer`, #72), so it is
  sealed, ends, is paused and is reminded of as every connection is, and no provider row holds a
  secret. `use` says which calls take it: `everything`, `unattended` (runs that start by
  themselves), `attended` (runs a person started) or `spare` (only when the others are refused);
  `order` is the order they are tried. A connection is a provider's key once
  (`:one_link`); both sides are of the row's site (`MishkaAutomation.Resources.Validations.OnSite`),
  and the row goes with either side.

  Every AI step of the site pays with it, so the connection must be one everyone on the site may
  use (`who: :site`): one for a few projects or for one person is refused here, and at the call
  when its "Who may use it" changed since (`MishkaAutomation.Resources.Actions.Sign.for_model/3`).

  A person holding the Automation settings area adds (`:add`), changes (`:update`) and removes
  (`:remove`) the keys of their site's providers; a master those of any site (`:master_add` with
  its `site_id`, `:master_update`, `:master_remove`). A person who may build workflows reads them.
  `connection_name` is the connection's name, read with the row.

  Every write is announced on `automation:model_provider_key:[<site_id>:]created|updated|destroyed`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub, MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Validations.OnSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @writers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @writers
  @provider [
    field: :provider_id,
    resource: MishkaAutomation.ModelProvider,
    message: gettext_noop("Pick a provider of this site.")
  ]
  @connection [
    field: :connection_id,
    resource: MishkaAutomation.Connection,
    where: [kind: ["api_key", "bearer"]],
    message: gettext_noop("Pick a connection of this site that holds an API key or a token.")
  ]

  @for_the_site [
    field: :connection_id,
    resource: MishkaAutomation.Connection,
    where: [who: :site],
    message:
      gettext_noop(
        "This connection is not for the whole site, and every AI step of the site would use it. Set Who may use it to Everyone on the site in the connection's settings, or pick another one."
      )
  ]

  postgres do
    table "mishka_automation_model_provider_keys"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :provider, on_delete: :delete
      reference :connection, on_delete: :delete
    end

    custom_indexes do
      index [:provider_id], all_tenants?: true
      index [:connection_id], all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The keys of the site's model providers."
      primary? true
      pagination keyset?: true, required?: false
    end

    read :master_read do
      description "The keys of every site's model providers: a master on All sites."
      multitenancy :bypass
      prepare build(sort: [order: :asc, inserted_at: :asc])
      pagination keyset?: true, required?: false
      validate {TenantContext, require_master: true}
    end

    create :add do
      description "Makes a connection of the site a key of one of its model providers."
      primary? true
      accept [:provider_id, :connection_id, :use, :order]
      validate {TenantContext, require_master: false}
      validate {OnSite, @provider}
      validate {OnSite, @connection}
      validate {OnSite, @for_the_site}, only_when_valid?: true
    end

    create :master_add do
      description "Makes a connection of the site `site_id` a key of one of its model providers: a master."
      accept [:site_id, :provider_id, :connection_id, :use, :order]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate {OnSite, @provider}
      validate {OnSite, @connection}
      validate {OnSite, @for_the_site}, only_when_valid?: true
    end

    update :update do
      description "Changes which calls take a key of the site, and its order."
      primary? true
      accept [:use, :order]
      validate {TenantContext, require_master: false}
    end

    update :master_update do
      description "Changes which calls take a key of any site, and its order: a master."
      require_atomic? false
      accept [:use, :order]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end

    destroy :remove do
      description "Takes a key off a model provider of the site; the connection stays."
      primary? true
      validate {TenantContext, require_master: false}
    end

    destroy :master_remove do
      description "Takes a key off a model provider of any site: a master. The connection stays."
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

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AccessPermissions, permissions: @writers}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:model_provider_key"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :use, :atom do
      allow_nil? false
      public? true
      default :everything
      constraints one_of: [:everything, :unattended, :attended, :spare]

      description "Which calls take it: every call, runs that start by themselves, runs a person started, or only when the others are refused."
    end

    attribute :order, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0, max: 1000
      description "The order a provider's keys are tried in, lowest first."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
    end

    belongs_to :provider, MishkaAutomation.ModelProvider do
      allow_nil? false
      public? true
    end

    belongs_to :connection, MishkaAutomation.Connection do
      allow_nil? false
      public? true
      description "The connection that holds the key."
    end
  end

  aggregates do
    first :connection_name, :connection, :name do
      public? true
      multitenancy :bypass
      description "The name of the connection that holds the key."
    end
  end

  identities do
    identity :one_link, [:provider_id, :connection_id] do
      message "This connection is already a key of this provider."
    end
  end
end
