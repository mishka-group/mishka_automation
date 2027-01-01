# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubMcpPerson do
  @moduledoc """
  One person on the list of an MCP a site made for "only the people I list"
  (`MishkaAutomation.HubMcp`, `access: :people`, #188 stage 3): only they, and a master, get a key
  or may approve an agent on it. One site each, a person once a list (`:unique_person`), and the
  row goes with either side (the table's `on_delete`).

  Being listed never gives more than the person holds: a listed person who is not staff stays
  under the site user rules (`MishkaAutomation.Hub.Auth.may_use?/2`). Taken off the list, their key
  on it stops on its next call, and with `revoke_keys` it is revoked; the hub reads this list once a request, for such an MCP only.

  A holder of the hub's manage area adds (`:add`) and removes the people of their site's MCPs; a
  master those of any site (`:master_add` with its `site_id`, the record's site as the tenant). Anyone with the hub area reads them. A
  person is of the MCP's own site, and the MCP is of the row's site
  (`MishkaAutomation.Resources.Validations.HubMcpPersonOnSite`).

  ## Live

  Every change is announced on `automation:hub_mcp_people:<site_id>:created` (`…:destroyed`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.HubMcpPersonAdmin]

  alias MishkaAutomation.Resources.Changes.HubPersonKeys
  alias MishkaAutomation.Resources.Validations.HubMcpPersonOnSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
  @area [
          "admin:dashboard:automation:hub",
          "admin:api:automation:hub",
          "admin:dashboard:automation:hub:keys",
          "admin:api:automation:hub:keys"
        ] ++ @manage

  postgres do
    table "mishka_automation_hub_mcp_people"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :mcp, on_delete: :delete
      reference :user, on_delete: :delete
      reference :added_by, on_delete: :nilify
    end

    custom_indexes do
      index [:mcp_id], all_tenants?: true
      index [:user_id], all_tenants?: true
      index [:added_by_id], where: "added_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :add do
      description "Puts a person of the site on an MCP's list."
      accept [:mcp_id, :user_id]
      validate {TenantContext, require_master: false}
      validate HubMcpPersonOnSite, before_action?: true
      change relate_actor(:added_by, allow_nil?: true)
    end

    create :master_add do
      description "Puts a person of the site `site_id` on one of its MCPs' lists: a master."
      accept [:site_id, :mcp_id, :user_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate HubMcpPersonOnSite, before_action?: true
      change relate_actor(:added_by, allow_nil?: true)
    end

    destroy :remove do
      description "Takes a person off an MCP's list: their key on it stops on its next call. With revoke_keys their live keys and sign-ins on it end for good."
      require_atomic? false

      argument :revoke_keys, :boolean,
        default: false,
        description: "Whether their live keys and agent sign-ins on this MCP are revoked too."

      validate {TenantContext, require_master: false}
      change HubPersonKeys
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @area}
    end

    policy action([:add, :master_add, :remove]) do
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action_type([:read, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:hub_mcp_people"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :mcp, MishkaAutomation.HubMcp do
      allow_nil? false
      public? true
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
      description "The person on the list."
    end

    belongs_to :added_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  identities do
    identity :unique_person, [:mcp_id, :user_id] do
      message "This person is already on this MCP's list."
    end
  end
end
