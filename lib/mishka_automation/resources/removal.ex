# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Removal do
  @moduledoc """
  One person taken out of a site's Automation ("Remove from Automation" on one person's page,
  #62), and given their roles back.

  `:remove` takes every role the person holds in the site's projects
  (`MishkaAutomation.ProjectMember`) away in one action, keeps them (`roles`) with why (`reason`)
  and who did it (`by`), and hands each workflow the person owns to the first publisher of its
  project, or to the remover when the project has none (`handed`), all in one transaction
  (`MishkaAutomation.Resources.Changes.RemoveRoles`). Their account of the CMS is not touched: a
  permission of the CMS they hold stays. The owner of the site (a holder of all of Automation)
  cannot be removed, nor can a person remove themselves.

  `:give_back` gives the kept roles back, and the workflows that were handed over, and closes the
  removal (`given_back_at`, `MishkaAutomation.Resources.Changes.GiveRolesBack`); Undo on the
  removal's toast runs it too. A person has at most one open removal: while it is open they are
  "removed" on People, and no new role is given to them until their roles are given back.

  Taking a person out and giving them back is the project area's, and only a master (on All sites
  or in a site they picked, `MishkaAutomation.Resources.Checks.Master`, who needs no area) or a
  holder of all of Automation does it, since it reaches every project of the site. Each change is broadcast
  on `automation:removal:<site_id>:changed` (and `automation:removal:changed` for a master on All
  sites).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.{GiveRolesBack, RemoveRoles}
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @areas ["admin:dashboard:automation:project", "admin:api:automation:project"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @areas
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_removals"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:user_id], all_tenants?: true
      index [:site_id, :user_id]
    end
  end

  actions do
    read :read do
      description "Reads this site's removals: each person taken out of its Automation, the roles kept for them and why."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :master_read do
      description "Reads the removals of every site: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :remove do
      description "Takes every role of a person of the site away, keeps them and hands what they own to each project's publisher."
      accept [:user_id, :reason]
      validate {TenantContext, require_master: false}

      validate {TenantIsolation,
                field: :user_id,
                resource: MishkaCmsCore.Accounts.User,
                message: dgettext_noop("errors", "Person not found or not of your site.")}

      change relate_actor(:by, allow_nil?: true)
      change RemoveRoles
    end

    create :master_remove do
      description "Takes every role of a person of the site `site_id` away, keeps them and hands what they own over: a master."
      accept [:site_id, :user_id, :reason]
      multitenancy :allow_global
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate {TenantIsolation,
                field: :user_id,
                resource: MishkaCmsCore.Accounts.User,
                message: dgettext_noop("errors", "Person not found or not of your site.")}

      change relate_actor(:by, allow_nil?: true)
      change RemoveRoles
    end

    update :give_back do
      description "Gives the person their roles back, and what was handed over."
      require_atomic? false
      validate {TenantContext, require_master: false}
      change GiveRolesBack
    end

    update :master_give_back do
      description "Gives the person their roles back, and what was handed over, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change GiveRolesBack
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:read, :update]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action([:remove, :master_remove, :give_back, :master_give_back]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action([:remove, :master_remove, :give_back, :master_give_back]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:removal"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :reason, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 300
      description "Why the person was taken out, as the remover wrote it."
    end

    attribute :roles, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description ~s(The roles taken away, each `%{"project_id", "role", "may_answer"}`, given back by `:give_back`.)
    end

    attribute :handed, {:array, :uuid} do
      allow_nil? false
      public? true
      default []
      description "The workflows the person owned that were handed to each project's publisher."
    end

    attribute :given_back_at, :utc_datetime_usec do
      public? true
      description "When the roles were given back; nil while the person is removed."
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

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
      read_action :related
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
    end
  end

  @doc "The words when a person may not be taken out: the owner of the site, or oneself."
  @spec owner_text() :: String.t()
  def owner_text, do: gettext("The owner of the site cannot be removed.")
end
