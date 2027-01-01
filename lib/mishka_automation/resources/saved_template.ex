# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SavedTemplate do
  @moduledoc """
  A template a person saved from a workflow (#34 "Saved here", #56 "Save as a template"): the
  workflow's draft as it was, its name, what it is for, what its setup asks (`asks`), the icon,
  tint and group of its card, and the input its sandbox try uses. The Templates page lists it
  beside the templates of the plugins (`MishkaAutomation.Template`), in its group, "Saved here"
  when none was chosen.

  "Who may use it" decides who reads it (`who` on `:save_from_workflow`):

    * `:project`, the default: the people with a role in the workflow's project (`project_id`),
      checked by the read policy, so a list, a search and the use of it all see it alike;
    * `:site`: everyone on the workflow's site (`project_id` empty).

  ## One site each

  A saved template is of one site, the site of the workflow it was saved from (`site_id`, Ash's
  attribute multitenancy), as a Blog post is. Each write has a site action, run with the person's
  own site as the tenant, and a master action run with no tenant on the site the record is on, or
  the site named when one is saved (`:master_save_from_workflow`, `:master_rename`,
  `:master_refresh`, `:master_destroy`; `MishkaAutomation.Scope` picks one). A site reads its own
  with `:usable`; a master reads one site's, or every site's on All sites, with `:master_usable`.

  `asks` names the questions its setup asks when a workflow is made from it
  (`MishkaAutomation.Template.Questions.Saved`): `approver`, who answers its cards, put on every
  step that asks a person, and `connection`, put on every step that signs in, asked only when one
  does. A workflow has no
  budget and no step has a language yet, so the form does not offer those two.

  Saving one from a workflow needs the `editor` role in the workflow's project, as changing its
  draft does (`MishkaAutomation.Resources.Checks.ProjectRole`); a master and a person holding all of
  Automation hold every role.

  "Save as a template" on One workflow is its gervaz form (`MishkaAutomationWeb.Template.SaveWindow`):
  a name, what it is for, who may use it, what its setup asks, and the icon, tint and group of its card.

  The person who may change one (its maker, a person holding all of Automation on its site, a
  master) renames it (`:rename`: name and what it is for), copies its source workflow's draft again
  (`:refresh`, a workflow that is gone or that the person may not read refuses it) or removes it
  (`:destroy`); every one is announced on telemetry (`MishkaAutomation.Template.event/1`). The
  Templates page offers them in the card's menu to exactly those people.

  Every save, change and removal is broadcast on the endpoint (`Ash.Notifier.PubSub`) on its site's
  `automation:template:<site>:changed` (`MishkaAutomation.Topics.templates/1`), so an open gallery
  shows it without a reload and no site hears another site's templates.

  The draft never holds a secret: a value under a name that reads like one (a header named
  `Authorization`, a `token`) is dropped when it is saved (`MishkaAutomation.Engine.Lines.received/1`
  decides what reads like one), and a step that signs in keeps only its connection's name, which
  the page asks to connect when the template is used.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaGervaz.Resource, GuardedStruct.AshResource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Resources.Changes.{RefreshTemplate, TemplateEvent}
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @areas [
    "admin:dashboard:automation:template",
    "admin:api:automation:template",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @icons ~w(grid send globe pulse bell mail chat bolt flow data doc shield users cal tag star)
  @tints [:blue, :green, :lavender, :peach]

  postgres do
    table "mishka_automation_saved_templates"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :saved_by, on_delete: :nilify
      reference :from_workflow, on_delete: :nilify
      reference :project, on_delete: :delete
    end

    custom_indexes do
      index [:from_workflow_id], where: "from_workflow_id IS NOT NULL", all_tenants?: true
      index [:project_id], where: "project_id IS NOT NULL", all_tenants?: true
      index [:saved_by_id], where: "saved_by_id IS NOT NULL", all_tenants?: true
      index [:site_id]
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :save_template
      end

      source do
        actions do
          create {:master_save_from_workflow, :save_from_workflow}
          update {:master_rename, :rename}
          read {:master_get, :read}
        end
      end

      fields do
        field :site_id, :relation do
          restricted true
          show_on :create
          readonly &SiteField.handed?/1
          display_field :name
          search_field :name
          mode :search

          ui do
            label &SiteField.label/0
          end
        end

        field :workflow_id, :hidden do
          virtual true
          show_on :create
        end

        field :name, :text do
          required true
          max_length 80

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end

            description fn ->
              dgettext("mishka_gervaz", "The name of its card on the Templates page.")
            end
          end
        end

        field :description, :textarea do
          max_length 300

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "What it is for") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Checks the shop every morning and asks before it acts.")
            end
          end
        end

        field :who, :select do
          virtual true
          show_on :create
          options fn state -> state.defaults[:who_choices] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Who may use it") end
          end
        end

        field :asks, :multi_select do
          show_on :create

          options fn state -> MishkaAutomation.SavedTemplate.asks_choices(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Its setup asks for") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Each one is a question when a workflow is made from it, and the answer goes to its steps."
              )
            end
          end
        end

        field :icon, :select do
          show_on :create
          options fn -> MishkaAutomation.SavedTemplate.icon_choices() end

          ui do
            label fn -> dgettext("mishka_gervaz", "Icon") end
          end
        end

        field :tint, :segmented do
          show_on :create
          options fn -> MishkaAutomation.SavedTemplate.tint_choices() end

          ui do
            label fn -> dgettext("mishka_gervaz", "Tint") end
          end
        end

        field :group, :select do
          default ""
          show_on :create
          options fn -> MishkaAutomation.SavedTemplate.group_choices() end

          ui do
            label fn -> dgettext("mishka_gervaz", "Show it under") end
          end
        end
      end

      hooks do
        before_save &MishkaAutomation.Builder.Edits.held/2
        after_save &MishkaAutomationWeb.Template.SaveWindow.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :name, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=80)"

    field :description, :string,
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=300])"

    dynamic_field :draft,
      doc: "The Builder's draft as saved, keys kept; `MishkaAutomation.Workflow.Draft` checks it."

    dynamic_field :sample_input,
      doc: "The input of its sandbox try, checked by the workflow's input shape when it runs."
  end

  actions do
    defaults [:read]

    read :usable do
      description "The saved templates of one site, newest first: the site's gallery."
      argument :id, :uuid, description: "Only this one."
      validate {TenantContext, require_master: false}
      filter expr(is_nil(^arg(:id)) or id == ^arg(:id))
      prepare build(sort: [inserted_at: :desc], load: [:saved_by_text])
    end

    read :master_usable do
      description "The saved templates of the site named, or of every site, newest first: a master."
      multitenancy :bypass

      argument :site_id, :uuid do
        description "The site; empty reads every site's, a master on All sites."
      end

      argument :id, :uuid, description: "Only this one."
      validate {TenantContext, require_master: true}

      filter expr(
               (is_nil(^arg(:site_id)) or site_id == ^arg(:site_id)) and
                 (is_nil(^arg(:id)) or id == ^arg(:id))
             )

      prepare build(sort: [inserted_at: :desc], load: [:saved_by_text])
    end

    read :master_get do
      description "Reads one saved template of any site by id: a master's Rename."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :save_from_workflow do
      description "Saves a workflow's draft as a template of the person's own site."
      accept [:name, :description, :asks, :icon, :tint, :group]

      argument :workflow_id, :uuid, allow_nil?: false

      argument :who, :atom do
        default :project
        constraints one_of: [:project, :site]
        description "Who may use it: the workflow's project, or its whole site."
      end

      validate {TenantContext, require_master: false}
      change MishkaAutomation.Resources.Changes.SaveTemplate
      change relate_actor(:saved_by, allow_nil?: true)
      change {TemplateEvent, event: :saved}
    end

    create :master_save_from_workflow do
      description "Saves a workflow's draft as a template of the site named, the workflow's: a master."
      accept [:site_id, :name, :description, :asks, :icon, :tint, :group]

      argument :workflow_id, :uuid, allow_nil?: false

      argument :who, :atom do
        default :project
        constraints one_of: [:project, :site]
        description "Who may use it: the workflow's project, or its whole site."
      end

      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change MishkaAutomation.Resources.Changes.SaveTemplate
      change relate_actor(:saved_by, allow_nil?: true)
      change {TemplateEvent, event: :saved}
    end

    update :rename do
      description "Changes a saved template's name and what it is for."
      accept [:name, :description]
      validate {TenantContext, require_master: false}
      change {TemplateEvent, event: :updated}
    end

    update :master_rename do
      description "Changes a saved template's name and what it is for, on any site: a master."
      require_atomic? false
      accept [:name, :description]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {TemplateEvent, event: :updated}
    end

    update :refresh do
      description "Copies the draft of the workflow it was saved from again, with no secret."
      require_atomic? false
      validate {TenantContext, require_master: false}
      change RefreshTemplate
      change {TemplateEvent, event: :updated}
    end

    update :master_refresh do
      description "Copies the draft of the workflow it was saved from again, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change RefreshTemplate
      change {TemplateEvent, event: :updated}
    end

    destroy :destroy do
      description "Removes a saved template; workflows made from it stay."
      primary? true
      validate {TenantContext, require_master: false}
      change {TemplateEvent, event: :removed}
    end

    destroy :master_destroy do
      description "Removes a saved template of any site; workflows made from it stay: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change {TemplateEvent, event: :removed}
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type([:read, :update, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if expr(is_nil(project_id))
      authorize_if {ProjectRole, role: :viewer}
    end

    policy action([:save_from_workflow, :master_save_from_workflow]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:from_workflow]}
    end

    policy action([:rename, :master_rename, :refresh, :master_refresh, :destroy, :master_destroy]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if expr(saved_by_id == ^actor(:id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:template"

    publish_all :create, [:site_id, "changed"]
    publish_all :update, [:site_id, "changed"]
    publish_all :destroy, [:site_id, "changed"]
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
      constraints max_length: 80, min_length: 1
    end

    attribute :description, :string do
      public? true
      constraints max_length: 300
      description "What it is for, the text of its card."
    end

    attribute :draft, :map do
      allow_nil? false
      public? true
      default %{}
      description "The Builder's draft of the workflow it was saved from, with no secret."
    end

    attribute :asks, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints items: [match: ~r/^(approver|connection)$/]
      description "The questions its setup asks: `approver`, `connection`, or none."
    end

    attribute :icon, :string do
      allow_nil? false
      public? true
      default "grid"
      constraints match: ~r/^(#{Enum.join(@icons, "|")})$/
      description "The design icon of its card (`MishkaAutomationWeb.Design.Icons`)."
    end

    attribute :tint, :atom do
      allow_nil? false
      public? true
      default :peach
      constraints one_of: @tints
      description "The tint of its card's tile."
    end

    attribute :group, :string do
      public? true
      constraints max_length: 40

      description "The gallery group its card sits in, as the template module wrote it (shown translated); empty for \"Saved here\"."
    end

    attribute :sample_input, :map do
      allow_nil? false
      public? true
      default %{}
      description "The input of its sandbox try: the newest run's input when it was saved."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
      description "The site it belongs to, the site of the workflow it was saved from."
    end

    belongs_to :saved_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end

    belongs_to :from_workflow, MishkaAutomation.Workflow do
      public? true
      read_action :read_any
    end

    belongs_to :project, MishkaAutomation.Project do
      public? true
      read_action :read_any
      description "The project whose people may use it; empty when the site or every site may."
    end
  end

  calculations do
    calculate :saved_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :saved_by_id} do
      description "Who saved it, as the reader may read them; nil when the account is gone."
    end
  end

  @doc """
  What the setup of a template may ask for, as `{label, value}`: the connection only when `defaults`
  (`MishkaAutomationWeb.Template.SaveWindow.defaults/1`) say a step signs in with one.
  """
  @spec asks_choices(map()) :: [{String.t(), String.t()}]
  def asks_choices(defaults) do
    connection = {dgettext("mishka_gervaz", "Connection"), "connection"}
    approver = {dgettext("mishka_gervaz", "Who answers cards"), "approver"}
    if defaults[:signs_in?], do: [connection, approver], else: [approver]
  end

  @doc "The icons a saved template's card may take, as `{label, value}`."
  @spec icon_choices() :: [{String.t(), String.t()}]
  def icon_choices do
    words = %{
      "grid" => dgettext("mishka_gervaz", "Grid"),
      "send" => dgettext("mishka_gervaz", "Send"),
      "globe" => dgettext("mishka_gervaz", "Globe"),
      "pulse" => dgettext("mishka_gervaz", "Pulse"),
      "bell" => dgettext("mishka_gervaz", "Bell"),
      "mail" => dgettext("mishka_gervaz", "Mail"),
      "chat" => dgettext("mishka_gervaz", "Chat"),
      "bolt" => dgettext("mishka_gervaz", "Bolt"),
      "flow" => dgettext("mishka_gervaz", "Flow"),
      "data" => dgettext("mishka_gervaz", "Data"),
      "doc" => dgettext("mishka_gervaz", "Document"),
      "shield" => dgettext("mishka_gervaz", "Shield"),
      "users" => dgettext("mishka_gervaz", "People"),
      "cal" => dgettext("mishka_gervaz", "Calendar"),
      "tag" => dgettext("mishka_gervaz", "Tag"),
      "star" => dgettext("mishka_gervaz", "Star")
    }

    Enum.map(@icons, &{Map.fetch!(words, &1), &1})
  end

  @doc "The tints a saved template's card may take, as `{label, value}`."
  @spec tint_choices() :: [{String.t(), String.t()}]
  def tint_choices do
    [
      {dgettext("mishka_gervaz", "Peach"), "peach"},
      {dgettext("mishka_gervaz", "Blue"), "blue"},
      {dgettext("mishka_gervaz", "Green"), "green"},
      {dgettext("mishka_gervaz", "Lavender"), "lavender"}
    ]
  end

  @doc """
  The groups a saved template may be shown under, as `{label, value}`: "Saved here" (an empty
  value) first, then each group of the template modules (`MishkaAutomation.Plugins`, kind
  `:templates`), read without a query. The label is the group in the reader's language; the value
  is the group as the module wrote it, which is what is kept, so a reader in another language sees
  it translated (`MishkaAutomation.Template.group_label/1`) in the same chip as the module's.
  """
  @spec group_choices() :: [{String.t(), String.t()}]
  def group_choices do
    groups =
      :templates
      |> MishkaAutomation.Plugins.all()
      |> Enum.map(&{&1.info().group, MishkaAutomation.Plugins.values(&1).group})
      |> Enum.uniq_by(&elem(&1, 1))

    [{MishkaAutomation.Template.saved_group(), ""} | groups]
  end
end
