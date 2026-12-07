# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ProjectMember do
  @moduledoc """
  One person's role in one `MishkaAutomation.Project`: `viewer` (sees its workflows, runs and
  their data), `runner` (also starts a run), `editor` (also edits drafts) or `publisher` (also
  publishes, pauses, archives and moves them, and manages the members). A person has one role in
  a project.

  Adding, changing and removing members is the project's publisher's, with the project area. A
  person never adds themselves; the first publisher is written by `MishkaAutomation.Project`'s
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

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantIsolation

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

    create :add do
      description "Gives a person of the site a role in the project."
      primary? true
      accept [:project_id, :user_id, :role]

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
      description "Gives the member another role."
      accept [:role]
    end

    destroy :remove do
      description "Takes the person out of the project."
      primary? true
    end
  end

  policies do
    policy action(:first) do
      authorize_if accessing_from(MishkaAutomation.Project, :members)
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action([:add, :change_role, :remove]) do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action([:add, :change_role, :remove]) do
      authorize_if actor_attribute_equals(:site_id, nil)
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
