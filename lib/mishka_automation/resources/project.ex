# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Project do
  @moduledoc """
  A named space of one site that its workflows belong to. Access is set here, not on each
  workflow: a member (`MishkaAutomation.ProjectMember`) holds one role in it, and every resource
  of a project asks `MishkaAutomation.Resources.Checks.ProjectRole`.

  The person who makes a project is its first publisher, written in the same transaction through
  the `:members` relationship. Managing projects needs the project area
  (`admin:dashboard:automation:project`); changing one also needs to be its publisher. A project
  with workflows cannot be deleted: move them first. Nor can one with a coding task at work or
  waiting for a person: a person ends it first
  (`MishkaAutomation.Resources.Validations.NoTaskAtWork`). What goes with a deleted one is counted and
  said before (`MishkaAutomation.Project.Losses`). A site has one project of a name, letters big or
  small alike (`MishkaAutomation.Resources.Validations.ProjectName`).

  A site has no project until Automation is first used there: its first workflow makes one, the
  one it names or `default_name/0` (`MishkaAutomation.Resources.Changes.NewProject`), with that
  workflow's maker as its first publisher.

  Every change is broadcast on `automation:project:<site_id>:changed`, and on
  `automation:project:changed` for a master on All sites; the Projects table follows both
  (`realtime`, `MishkaAutomation.Resources.Fragments.ProjectAdmin`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [
      MishkaAutomation.Resources.Fragments.ProjectAdmin,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ]

  alias MishkaAutomation.Resources.Changes.{CloseShares, DropBudgets, StillAsOpened}
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaAutomation.Resources.Validations.{NoTaskAtWork, NoWorkflows, ProjectName}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @areas ["admin:dashboard:automation:project", "admin:api:automation:project"]
  @readers ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"] ++ @areas
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_projects"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=60)"

    field :description, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=200])"
  end

  actions do
    defaults [:read]

    read :read_any do
      description "Reads a project of any site, for the core's site check (TenantIsolation)."
      multitenancy :bypass
    end

    read :pick do
      description "Reads projects a page at a time for a search combobox (`MishkaAutomationWeb.Pickers.projects/2` scopes it to one site)."
      multitenancy :bypass
      pagination offset?: true, required?: false
    end

    read :master_get do
      description "Reads one project of any site by id: a master's Rename and People."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :create do
      description "Makes a project on the person's own site; they are its first publisher."
      primary? true
      accept [:name, :description]
      validate {TenantContext, require_master: false}
      validate ProjectName, before_action?: true
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
      change MishkaAutomation.Resources.Changes.FirstPublisher

      emit MishkaAutomation.Knowledge.Signals, :project_made,
        fields: [project_id: :id, name: :name]
    end

    create :master_create do
      description "Makes a project on the site a master picks in the form; the master is its first publisher."
      accept [:name, :description, :site_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ProjectName, before_action?: true
      change {MishkaSlug.Change, from: :name, into: :slug, unique_suffix: true}
      change MishkaAutomation.Resources.Changes.FirstPublisher

      emit MishkaAutomation.Knowledge.Signals, :project_made,
        fields: [project_id: :id, name: :name]
    end

    update :update do
      description "Changes its name or description, on the person's own site."
      primary? true
      require_atomic? false
      accept [:name, :description]
      validate {TenantContext, require_master: false}
      validate ProjectName, before_action?: true
      change {StillAsOpened, fields: [:name, :description]}
    end

    update :master_update do
      description "Changes a project's name or description on any site: a master."
      require_atomic? false
      accept [:name, :description]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate ProjectName, before_action?: true
      change {StillAsOpened, fields: [:name, :description]}
    end

    destroy :destroy do
      description "Deletes a project of the person's own site that has no workflows and no coding task at work; its other tasks, notes, saved templates and budget go with it."
      primary? true
      require_atomic? false
      validate {TenantContext, require_master: false}
      validate NoWorkflows
      validate NoTaskAtWork
      change {CloseShares, of: :project}
      change DropBudgets
    end

    destroy :master_destroy do
      description "Deletes a project of any site that has no workflows and no coding task at work; its other tasks, notes, saved templates and budget go with it: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      validate NoWorkflows
      validate NoTaskAtWork
      change {CloseShares, of: :project}
      change DropBudgets
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if expr(exists(members, user_id == ^actor(:id)))
    end

    policy action_type([:update, :destroy]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if expr(exists(members, user_id == ^actor(:id) and role == :publisher))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:project"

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

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 60
    end

    attribute :slug, :string do
      allow_nil? false
      public? true
      constraints max_length: 80
    end

    attribute :description, :string, public?: true, constraints: [max_length: 200]

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    has_many :members, MishkaAutomation.ProjectMember, public?: true
    has_many :workflows, MishkaAutomation.Workflow, public?: true

    # What goes with it when it is deleted (`MishkaAutomation.Project.Losses`).
    has_many :coding_tasks, MishkaAutomation.CodingTask
    has_many :saved_templates, MishkaAutomation.SavedTemplate

    has_many :budgets, MishkaAutomation.Budget do
      destination_attribute :scope_id
      filter expr(scope == :project)
    end

    has_many :memories, MishkaAutomation.KnowledgeMemory

    has_many :log_lines, MishkaAutomation.RunEvent do
      destination_attribute :about_project_id
    end

    has_many :notes, MishkaAutomation.KnowledgeNote do
      no_attributes? true
      read_action :engine_read
      filter expr(project_id == parent(id) or memory.project_id == parent(id))
    end

    has_many :sources, MishkaAutomation.KnowledgeSource do
      no_attributes? true
      filter expr(memory.project_id == parent(id))
    end

    has_many :share_requests, MishkaAutomation.KnowledgeShareRequest do
      no_attributes? true

      filter expr(
               to_memory.project_id == parent(id) or note.project_id == parent(id) or
                 note.memory.project_id == parent(id)
             )
    end
  end

  aggregates do
    count :workflow_count, :workflows do
      public? true
      multitenancy :bypass
      authorize? false

      description "All its workflows, archived ones too: a project that holds any cannot be deleted."
    end

    count :member_count, :members do
      public? true
      multitenancy :bypass
      authorize? false

      description "The people with a role in it."
    end

    count :active_workflow_count, :workflows do
      public? true
      filter expr(state != :archived)
      multitenancy :bypass

      description "Its workflows that are not archived, as the Workflows page's Project filter counts them."
    end

    count :open_workflow_count, :workflows do
      public? true
      filter expr(state != :archived)
      multitenancy :bypass
      authorize? false

      description "Its workflows that are not archived, unchecked: the Control room's map, whose reader sees every workflow of a project they may read, and the Projects page, beside `workflow_count`, whose reader may see none of them."
    end

    count :urgent_workflow_count, :workflows do
      public? true
      filter expr(state != :archived and shown_state in [:failing, :waiting])
      multitenancy :bypass
      authorize? false

      description "Its workflows that fail or wait for a person: the Control room's map draws the projects with the most first."
    end

    count :coding_task_count, :coding_tasks, authorize?: false
    count :saved_template_count, :saved_templates, authorize?: false
    count :log_line_count, :log_lines, authorize?: false
    count :budget_count, :budgets, authorize?: false

    count :made_memory_count, :memories do
      filter expr(origin == :made)
      authorize? false
    end

    count :note_count, :notes do
      read_action :engine_read
      filter expr(is_nil(archived_at))
      authorize? false
    end

    count :archived_note_count, :notes do
      read_action :engine_read
      filter expr(not is_nil(archived_at))
      authorize? false
    end

    count :open_share_count, :share_requests do
      filter expr(state == :open)
      authorize? false
    end

    count :source_count, :sources do
      filter expr(is_nil(archived_at))
      authorize? false
    end
  end

  identities do
    identity :unique_slug, [:site_id, :slug]
  end

  @doc false
  @spec roles() :: [atom()]
  def roles, do: ProjectRole.roles()

  @doc """
  The name of the project a site's first workflow makes when it names none
  (`MishkaAutomation.Resources.Changes.NewProject`).
  """
  @spec default_name() :: String.t()
  def default_name, do: "General"

  @doc "Whether the site `site_id` has a project yet, whoever asks; true with no site."
  @spec any?(String.t() | nil) :: boolean()
  def any?(nil), do: true
  def any?(site_id), do: Ash.exists?(__MODULE__, tenant: site_id, authorize?: false)
end
