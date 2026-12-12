# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProjectMember do
  @moduledoc """
  One person's role in one `MishkaAutomation.Project`: `viewer` (sees its workflows, runs and
  their data), `runner` (also starts a run), `editor` (also edits drafts) or `publisher` (also
  publishes, pauses, archives and moves them, and manages the members). A person has one role in
  a project.

  `may_answer` says whether the project's decision cards reach the person through their role: a
  card that asks for a role (`role:<role>`) is the person's to answer only while it is on
  (`MishkaAutomation.Resources.Validations.MayAnswer`,
  `MishkaAutomation.Resources.Preparations.MayAnswer`, `MishkaAutomation.Decisions.People`). A
  card that names them (`user:<id>`), or a permission they hold, still reaches them. It is on for a
  project's first publisher and for a member given a role without saying.

  `raise_to` is how far a publisher may raise a workflow of the project ("May raise a workflow up
  to", `MishkaAutomation.Workflow.Trust.ceiling/2`): only the site's owner and the masters give or
  change it, and any other role clears it (`MishkaAutomation.Resources.Changes.RaiseCeiling`).

  Adding, changing and removing members is the project's publisher's, with the project area, and
  a master's (on All sites or in a site they picked, `MishkaAutomation.Resources.Checks.Master`)
  and a holder of all of Automation's on their site. A person never adds themselves; the first publisher is written by `MishkaAutomation.Project`'s
  create (`:first`, only through that relationship). The person must belong to the project's site.

  Every change is broadcast on `automation:project_member:<site_id>:changed`, and on
  `automation:project_member:changed` for a master on All sites, so the Projects table counts the
  project's people again (`realtime` `also`, `MishkaAutomation.Resources.Fragments.ProjectAdmin`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.ProjectMemberAdmin]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @areas ["admin:dashboard:automation:project", "admin:api:automation:project"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @areas
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_project_members"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :project, on_delete: :delete
      reference :user, on_delete: :delete
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:project_id], all_tenants?: true
      index [:user_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :read_any do
      description "Reads the members of any site's projects: the people of every site, for a master on All sites."
      multitenancy :bypass
    end

    create :first do
      description "The first publisher, written only by the project's own create."
      accept [:user_id, :role]
    end

    read :master_read do
      description "Reads the members of any site's projects, and what they load: a master on All sites."
      multitenancy :bypass_all
      validate {TenantContext, require_master: true}
    end

    read :master_get do
      description "Reads one member of any site by id: a master's role form."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :add do
      description "Gives a person of the site a role in one of its projects."
      primary? true
      accept [:project_id, :user_id, :role, :may_answer, :raise_to]
      validate {TenantContext, require_master: false}
      change MishkaAutomation.Resources.Changes.RaiseCeiling

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate {TenantIsolation,
                field: :user_id,
                resource: MishkaCmsCore.Accounts.User,
                message: dgettext_noop("errors", "Person not found or not of your site.")}

      validate &__MODULE__.not_oneself/2
    end

    create :master_add do
      description "Gives a person a role in a project of the site `site_id` (the project's): a master."
      accept [:site_id, :project_id, :user_id, :role, :may_answer, :raise_to]
      multitenancy :allow_global
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change MishkaAutomation.Resources.Changes.RaiseCeiling

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate {TenantIsolation,
                field: :user_id,
                resource: MishkaCmsCore.Accounts.User,
                message: dgettext_noop("errors", "Person not found or not of your site.")}

      validate &__MODULE__.not_oneself/2
    end

    update :change_role do
      description "Gives the member another role, and says whether the project's cards reach them and how far they may raise a level, on the person's own site."
      require_atomic? false
      accept [:role, :may_answer, :raise_to]
      validate {TenantContext, require_master: false}
      change MishkaAutomation.Resources.Changes.RaiseCeiling
    end

    update :master_change_role do
      description "Gives a member of any site another role: a master."
      require_atomic? false
      accept [:role, :may_answer, :raise_to]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change MishkaAutomation.Resources.Changes.RaiseCeiling
    end

    destroy :remove do
      description "Takes the person out of the project, on the person's own site."
      primary? true
      validate {TenantContext, require_master: false}
    end

    destroy :master_remove do
      description "Takes a person out of a project of any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end
  end

  policies do
    policy action(:first) do
      authorize_if accessing_from(MishkaAutomation.Project, :members)
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:add, :change_role, :remove, :master_add, :master_change_role, :master_remove]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action([:add, :change_role, :remove, :master_add, :master_change_role, :master_remove]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:project_member"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :update, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :role, :atom do
      allow_nil? false
      public? true
      default :viewer
      constraints one_of: [:viewer, :runner, :editor, :publisher]
    end

    attribute :may_answer, :boolean do
      allow_nil? false
      public? true
      default true
      description "Whether the project's decision cards that ask for a role reach the person."
    end

    attribute :raise_to, :integer do
      public? true
      constraints min: 2, max: 4

      description "The highest level a publisher may raise a workflow of the project to; nil: they cannot raise one."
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

    belongs_to :project, MishkaAutomation.Project, allow_nil?: false, public?: true

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
      read_action :related
      sortable? false
    end
  end

  calculations do
    calculate :user_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :user} do
      public? true
      description "The member's name as the reader may see it, a master's included."
    end
  end

  identities do
    identity :one_role_per_project, [:project_id, :user_id]
  end

  @doc false
  def not_oneself(changeset, %{actor: %{id: id}}) do
    changeset
    |> Ash.Changeset.get_attribute(:user_id)
    |> oneself(id)
  end

  def not_oneself(_changeset, _context), do: :ok

  defp oneself(id, id),
    do: {:error, field: :user_id, message: gettext("You cannot give yourself a role.")}

  defp oneself(_user_id, _actor_id), do: :ok
end
