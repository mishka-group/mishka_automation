# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow do
  @moduledoc """
  A workflow of one site: its name, its state, its autonomy level, the draft the Builder edits
  and the version that runs.

  ## Draft and versions

  The draft is the definition as the Builder last saved it, as data, which may still be
  incomplete; `:save_draft` keeps it and records what `MishkaAutomation.Workflow.Definition.builder/1`
  says about it in `draft_problems`, so the Builder shows the problems without blocking a save.
  `:publish` builds the draft and makes the next `MishkaAutomation.Version` from it, which then
  runs; a draft that does not build is refused with the same problems. `:restore` publishes an
  earlier version again as a new one, so the history only grows.

  ## Who may do what

  The pages and the API open with the workflow area (`admin:dashboard:automation:workflow`). What
  a person may then do with one workflow is their role in its project
  (`MishkaAutomation.Resources.Checks.ProjectRole`): a viewer reads it, an editor makes one and
  saves its draft, a publisher publishes, restores, pauses, archives, moves, lowers and deletes
  it; moving needs the publisher role in both projects. A master and a
  person holding all of Automation hold every role.

  ## States

  `draft` (never published), `active`, `paused` (starts nothing; keeps why and who), `archived`
  (hidden from the list, and the only state a workflow can be deleted from). The shown state of
  the pages (failing, waiting, running…) comes from runs, in #11.

  ## Real time

  Every change is broadcast on the endpoint (`Ash.Notifier.PubSub`), so a page updates without a
  reload: `automation:workflow:<site_id>:changed` for a site's list, and
  `automation:workflow:<id>` for one workflow's page.

  Another extension reacts to a workflow through mishka_installer: every action fires
  `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.event_name(MishkaAutomation.Workflow, action)`,
  such as the one after `:publish`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub, MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantIsolation

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_workflows"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :project, on_delete: :restrict
      reference :owner, on_delete: :nilify
      reference :created_by, on_delete: :nilify
      reference :paused_by, on_delete: :nilify
      reference :archived_by, on_delete: :nilify
      reference :live_version, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id, :state]
      index [:project_id]
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    dynamic_field :draft,
      doc:
        "The Builder's draft as given, keys kept; `MishkaAutomation.Workflow.Definition` checks it."

    field :paused_reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"

    field :level_reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"

    field :archived_reason, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=500])"
  end

  actions do
    defaults [:read]

    read :read_any do
      description "Reads a workflow of any site, for the core's site check (TenantIsolation)."
      multitenancy :bypass
    end

    create :create do
      description "Starts a workflow as a draft: a name, and a draft from a template or an import."
      primary? true
      accept [:name, :project_id]

      argument :draft, :map do
        description "A definition to start from, as data; a manual trigger and no steps when empty."
      end

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      change Changes.StartDraft
      change relate_actor(:created_by, allow_nil?: true)
      change relate_actor(:owner, allow_nil?: true)
    end

    update :save_draft do
      description "Keeps the Builder's draft and what is still wrong with it."
      require_atomic? false
      argument :draft, :map, allow_nil?: false
      validate attribute_does_not_equal(:state, :archived)
      change Changes.SaveDraft
    end

    update :publish do
      description "Builds the draft and makes it the next version, which then runs."
      require_atomic? false
      argument :note, :string, constraints: [max_length: 500]
      validate attribute_does_not_equal(:state, :archived)
      change {Changes.Publish, source: :draft}
    end

    update :restore do
      description "Publishes an earlier version again, as a new version, and makes it the draft."
      require_atomic? false
      argument :version_id, :uuid, allow_nil?: false
      argument :note, :string, constraints: [max_length: 500]
      validate attribute_does_not_equal(:state, :archived)
      change {Changes.Publish, source: :version}
    end

    update :pause do
      description "Stops it from starting runs, and keeps why and who."
      require_atomic? false
      argument :reason, :string, constraints: [max_length: 500]
      validate attribute_equals(:state, :active)
      change set_attribute(:state, :paused)
      change set_attribute(:paused_reason, arg(:reason))
      change relate_actor(:paused_by, allow_nil?: true)
    end

    update :resume do
      description "Lets a paused workflow start runs again."
      require_atomic? false
      validate attribute_equals(:state, :paused)
      change set_attribute(:state, :active)
      change set_attribute(:paused_reason, nil)
      change set_attribute(:paused_by_id, nil)
    end

    update :archive do
      description "Hides it from the list and stops it; keeps why, when and who."
      require_atomic? false
      argument :reason, :string, constraints: [max_length: 500]
      validate attribute_does_not_equal(:state, :archived)
      change set_attribute(:state, :archived)
      change set_attribute(:archived_reason, arg(:reason))
      change set_attribute(:archived_at, &DateTime.utc_now/0)
      change relate_actor(:archived_by, allow_nil?: true)
    end

    update :move do
      description "Moves it to another project of the site; publisher in both."
      require_atomic? false
      argument :project_id, :uuid, allow_nil?: false
      validate attribute_does_not_equal(:state, :archived)

      validate {TenantIsolation,
                field: :project_id,
                resource: MishkaAutomation.Project,
                message: dgettext_noop("errors", "Project not found or not of your site.")}

      validate MishkaAutomation.Resources.Validations.PublisherOfTarget
      change set_attribute(:project_id, arg(:project_id))
    end

    update :lower_level do
      description "Lowers its autonomy level, never raising it, and keeps why."
      require_atomic? false
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 4]
      argument :reason, :string, allow_nil?: false, constraints: [min_length: 1, max_length: 500]
      change Changes.LowerLevel
    end

    update :unarchive do
      description "Brings it back, paused when it has a version and as a draft when not."
      require_atomic? false
      validate attribute_equals(:state, :archived)
      change Changes.Unarchive
    end

    destroy :destroy do
      description "Deletes an archived workflow and its versions."
      primary? true
      require_atomic? false
      validate attribute_equals(:state, :archived)
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    # A master reaches every site's rows; a site user only its own site's.
    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer}
    end

    policy action([:create, :save_draft]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor}
    end

    policy action([
             :publish,
             :restore,
             :pause,
             :resume,
             :archive,
             :unarchive,
             :destroy,
             :move,
             :lower_level
           ]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:workflow"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
    publish_all :destroy, [:site_id, "changed"]
    publish_all :update, [:id]
    publish_all :destroy, [:id]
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
      constraints max_length: 120
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :draft
      constraints one_of: [:draft, :active, :paused, :archived]
    end

    attribute :level, :integer do
      allow_nil? false
      public? true
      default 2
      constraints min: 1, max: 4
      description "The autonomy level of the draft, 1 (asks every time) to 4 (runs alone)."
    end

    attribute :draft, :map do
      allow_nil? false
      public? true
      default %{}
    end

    attribute :draft_problems, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What `Definition.builder/1` says about the draft: `message`, and `step` or `edge`."
    end

    attribute :level_reason, :string, public?: true

    attribute :paused_reason, :string, public?: true
    attribute :archived_reason, :string, public?: true
    attribute :archived_at, :utc_datetime_usec, public?: true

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

    belongs_to :project, MishkaAutomation.Project do
      allow_nil? false
      public? true
      description "Who may see, run and change it comes from the roles in this project."
    end

    belongs_to :owner, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Hears about failures; the person who made it until another is chosen."
    end

    belongs_to :live_version, MishkaAutomation.Version do
      public? true
      description "The version that runs; none until the first publish."
    end

    has_many :runs, MishkaAutomation.Run, public?: true

    has_many :versions, MishkaAutomation.Version do
      public? true
      sort number: :desc
    end

    belongs_to :created_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :paused_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end

    belongs_to :archived_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  aggregates do
    count :version_count, :versions, public?: true
  end
end
