# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SavedTemplate do
  @moduledoc """
  A template a person saved from a workflow (#34 "Saved here", #56 "Save as a template"): the
  workflow's draft as it was, its name, what it is for, whether its setup asks who approves, and
  the input its sandbox try uses. The Templates page lists it beside the templates of the plugins
  (`MishkaAutomation.Template`), in the group "Saved here".

  It belongs to one site, or to every site of this install when `site_id` is empty: only a master
  saves such a one, and every site reads it. That is why the resource does not use Ash's
  multitenancy: a site's read is its own rows and the global ones, filtered by the policy, and a
  site user removes only their own site's rows.

  Saving one from a workflow needs the `editor` role in the workflow's project, as changing its
  draft does (`MishkaAutomation.Resources.Checks.ProjectRole`); a master and a person holding all of
  Automation hold every role.

  "Save as a template" on One workflow is its gervaz form (`MishkaAutomationWeb.Template.SaveWindow`):
  a name, what it is for, what its setup asks, and, for a master only, "Every site of this
  install".

  The person who may change one (its maker, a person holding all of Automation on its site, a
  master) renames it (`:rename`: name and what it is for), copies its source workflow's draft again
  (`:refresh`, a workflow that is gone or that the person may not read refuses it) or removes it
  (`:destroy`); every one is announced on telemetry (`MishkaAutomation.Template.event/1`). The
  Templates page offers them in the card's menu to exactly those people.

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
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.{RefreshTemplate, TemplateEvent}
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas [
    "admin:dashboard:automation:template",
    "admin:api:automation:template",
    "admin:dashboard:automation:workflow",
    "admin:api:automation:workflow"
  ]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_saved_templates"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :saved_by, on_delete: :nilify
      reference :from_workflow, on_delete: :nilify
    end

    custom_indexes do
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
          create :save_from_workflow
          update :rename
          read :read
        end
      end

      fields do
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

        field :asks, :multi_select do
          show_on :create

          options fn ->
            [{dgettext("mishka_gervaz", "Who approves before it acts"), "approver"}]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Its setup asks for") end
          end
        end

        field :every_site, :toggle do
          virtual true
          show_on :create
          visible fn state -> MishkaCmsCore.Accounts.AdminSite.master?(state.current_user) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Every site of this install") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Off: only this site's people may use it. On: every site sees it under Saved here."
              )
            end
          end
        end
      end

      hooks do
        after_save &MishkaAutomationWeb.Template.SaveWindow.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    read :usable do
      description "The saved templates a site may use: its own and every site's, newest first."

      argument :site_id, :uuid do
        description "The site; empty reads only the templates of every site."
      end

      argument :id, :uuid, description: "Only this one."

      filter expr(
               (is_nil(site_id) or site_id == ^arg(:site_id)) and
                 (is_nil(^arg(:id)) or id == ^arg(:id))
             )

      prepare build(sort: [inserted_at: :desc], load: [saved_by: [:email]])
    end

    create :save_from_workflow do
      description "Saves a workflow's draft as a template of its site, or of every site."
      accept [:name, :description, :asks]

      argument :workflow_id, :uuid, allow_nil?: false

      argument :every_site, :boolean do
        default false
        description "For every site of this install; only a master saves such a one."
      end

      change MishkaAutomation.Resources.Changes.SaveTemplate
      change relate_actor(:saved_by, allow_nil?: true)
      change {TemplateEvent, event: :saved}
    end

    update :rename do
      description "Changes a saved template's name and what it is for."
      accept [:name, :description]
      change {TemplateEvent, event: :updated}
    end

    update :refresh do
      description "Copies the draft of the workflow it was saved from again, with no secret."
      require_atomic? false
      change RefreshTemplate
      change {TemplateEvent, event: :updated}
    end

    destroy :destroy do
      description "Removes a saved template; workflows made from it stay."
      primary? true
      change {TemplateEvent, event: :removed}
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(is_nil(site_id) or site_id == ^actor(:site_id))
    end

    policy action(:save_from_workflow) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:from_workflow]}
    end

    policy action([:rename, :refresh, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action([:rename, :refresh, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if expr(saved_by_id == ^actor(:id))
    end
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
      constraints items: [match: ~r/^approver$/]
      description "The questions its setup asks: `approver`, or none."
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
      public? true
      description "The site it belongs to; empty for every site of this install."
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
  end
end
