# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowDraft do
  @moduledoc """
  A named draft of a workflow: the builder's canvas kept under a name beside the one working
  draft (`MishkaAutomation.Workflow`'s `draft`), as the page editor keeps its named drafts. A
  workflow keeps at most 20; writing one more deletes the oldest
  (`MishkaAutomation.Resources.Changes.KeepTwentyDrafts`). A name is used once per workflow and is
  at most 60 characters, said as a sentence when it is longer.

  Opening one in the builder puts its draft in place of the working draft as one undo step
  (`MishkaAutomationWeb.Builder.Snapshot`); nothing here is ever live.

  | Action | What |
  |---|---|
  | `:save_as` | keeps a draft under a new name |
  | `:replace` | writes a newer draft over one of the same name ("Update it") |
  | `:fork` | "Save as a copy": the same draft as "<name> copy" (`MishkaAutomation.Resources.Changes.ForkDraft`) |
  | `:for_workflow` | one workflow's, the newest first |
  | `:destroy` | deletes one |

  ## Who may do what

  The workflow area opens it; a site user reaches only its own site's. Reading needs the
  `viewer` role in the workflow's project, writing the `editor` role, the same as the working
  draft (`MishkaAutomation.Resources.Checks.ProjectRole`). A master and a person holding all of
  Automation hold every role.

  ## Real time

  Each change is broadcast on the endpoint in mishka_gervaz's realtime shape,
  `automation:workflow_draft:created|updated|destroyed` and
  `automation:workflow_draft:<site_id>:…`, and on `automation:workflow_draft:<workflow_id>`, so
  the builder's Drafts tab follows it in every open tab.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaAutomation.Resources.Validations.NoTypedKeys
  alias MishkaAutomationWeb.Builder.DraftsTab
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.{TenantContext, TenantIsolation}

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  postgres do
    table "mishka_automation_workflow_drafts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :made_by, on_delete: :nilify
    end

    custom_indexes do
      index [:made_by_id], where: "made_by_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], all_tenants?: true
      index [:workflow_id, :updated_at]
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :workflow_drafts
        route "/admin/dashboard/automation/workflows/:workflow_id/edit"
        stream_name :workflow_drafts
      end

      source do
        actions do
          read {:master_for_workflow, :for_workflow}
          get {:read_any, :read}
          destroy {:master_destroy, :destroy}
        end

        preload do
          always [:made_by_text]
        end
      end

      columns do
        column :name do
          static true
          requires [:id, :name, :updated_at, :made_by_text]
          label fn -> dgettext("mishka_gervaz", "Draft") end
          render &DraftsTab.name_cell/1

          ui do
            width "minmax(150px,1fr)"
          end
        end
      end

      hooks do
        on_load &DraftsTab.scoped/2
        before_delete &DraftsTab.deletable/2
      end

      row_actions do
        action :open do
          type :event
          event "open_named_draft"
          render &DraftsTab.open_button/1
        end

        action :copy do
          type :event
          event "fork_named_draft"
          render &DraftsTab.copy_button/1
        end

        action :delete do
          type :destroy

          confirm title: dgettext_noop("mishka_gervaz", "Delete this draft?"),
                  body:
                    dgettext_noop(
                      "mishka_gervaz",
                      "The named draft is deleted. The working draft and the versions stay."
                    ),
                  tone: :danger,
                  confirm_label: dgettext_noop("mishka_gervaz", "Delete it"),
                  cancel_label: dgettext_noop("mishka_gervaz", "Keep it")

          ui do
            label fn -> dgettext("mishka_gervaz", "Delete") end
            icon "trash"
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:workflow_draft"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :numbered
        page_size 20
        max_page_size 20
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "wd"
      end

      empty_state message:
                    dgettext_noop(
                      "mishka_gervaz",
                      "No named draft yet. Save one with ⌘S or the Publish menu."
                    ),
                  icon: "document"

      error_state message: dgettext_noop("mishka_gervaz", "The drafts could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    read :for_workflow do
      description "One workflow's named drafts, the newest first."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      prepare build(sort: [updated_at: :desc, id: :desc])
    end

    read :read_any do
      description "Reads one named draft of any site, by id: the table's row of a master on All sites."
      multitenancy :bypass
    end

    read :master_for_workflow do
      description "One workflow's named drafts in any site: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      prepare build(sort: [updated_at: :desc, id: :desc])
    end

    create :save_as do
      description "Keeps the builder's draft under a name the workflow has not used."
      primary? true
      accept [:workflow_id, :name, :draft]
      validate {TenantContext, require_master: false}
      validate NoTypedKeys

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      validate string_length(:name, max: 60),
        message: dgettext_noop("errors", "The name can be at most 60 characters.")

      change relate_actor(:made_by, allow_nil?: true)
      change Changes.KeepTwentyDrafts
    end

    create :master_save_as do
      description "Keeps the builder's draft under a name the workflow has not used, on the site named: a master."
      accept [:site_id, :workflow_id, :name, :draft]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      validate NoTypedKeys
      change TenantFromSite

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      validate string_length(:name, max: 60),
        message: dgettext_noop("errors", "The name can be at most 60 characters.")

      change relate_actor(:made_by, allow_nil?: true)
      change Changes.KeepTwentyDrafts
    end

    update :replace do
      description "Writes a newer draft over a named draft of the same name: \"Update it\"."
      require_atomic? false
      accept [:draft]
      validate {TenantContext, require_master: false}
      validate NoTypedKeys
      change relate_actor(:made_by, allow_nil?: true)
    end

    update :master_replace do
      description "Writes a newer draft over a named draft of the same name, on any site: a master."
      require_atomic? false
      accept [:draft]
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      validate NoTypedKeys
      change TenantFromSite
      change relate_actor(:made_by, allow_nil?: true)
    end

    create :fork do
      description ~s("Save as a copy": one of the workflow's drafts under the next free "<name> copy".)
      accept [:workflow_id]
      argument :draft_id, :uuid, allow_nil?: false
      validate {TenantContext, require_master: false}

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      change Changes.ForkDraft
      change relate_actor(:made_by, allow_nil?: true)
      change Changes.KeepTwentyDrafts
    end

    create :master_fork do
      description ~s("Save as a copy" on the site named: a master.)
      accept [:site_id, :workflow_id]
      argument :draft_id, :uuid, allow_nil?: false
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite

      validate {TenantIsolation,
                field: :workflow_id,
                resource: MishkaAutomation.Workflow,
                message: dgettext_noop("errors", "Workflow not found or not of your site.")}

      change Changes.ForkDraft
      change relate_actor(:made_by, allow_nil?: true)
      change Changes.KeepTwentyDrafts
    end

    destroy :destroy do
      description "Deletes a named draft."
      primary? true
      validate {TenantContext, require_master: false}
    end

    destroy :master_destroy do
      description "Deletes a named draft of any site: a master on All sites."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
    end

    destroy :pruned do
      description "Deletes a draft past the 20 a workflow keeps; only KeepTwentyDrafts runs it."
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
      authorize_if {ProjectRole, role: :viewer, through: [:workflow]}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :editor, through: [:workflow]}
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:workflow_draft"

    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
    publish_all :create, [:workflow_id]
    publish_all :update, [:workflow_id]
    publish_all :destroy, [:workflow_id]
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
      constraints min_length: 1, trim?: true
    end

    attribute :draft, :map do
      allow_nil? false
      public? true

      description "The draft as the builder saves it (`MishkaAutomationWeb.Builder.Document.to_draft/1`)."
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
    end

    belongs_to :workflow, MishkaAutomation.Workflow do
      allow_nil? false
      public? true
    end

    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who wrote it last."
    end
  end

  calculations do
    calculate :made_by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonName, by: :made_by_id} do
      description "Who wrote it last, as the reader may read them; nil when the account is gone."
    end
  end

  identities do
    identity :unique_name, [:workflow_id, :name] do
      message "A draft of this workflow already has that name."
    end
  end
end
