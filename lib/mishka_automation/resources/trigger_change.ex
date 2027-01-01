# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerChange do
  @moduledoc """
  A change a person made by hand that the core's activity log says in one line
  (`MishkaAutomation.Activity.TriggerChanges`), with who did it (`by`) and when (`at`):

    * `secret_replaced` (#56): a webhook trigger got a new secret, so the old address and signature
      stopped. It keeps the trigger, its workflow and the trigger's title at that moment, never the
      secret, sealed or not.
    * `trusted` and `untrusted`: a person of the site trusted a signed webhook or took that back, or it fell by
      itself with nobody named (`MishkaAutomation.Resources.Changes.Trust`).
    * `limits_changed`: how much somebody outside the site may start through a trigger in a day was set
      (`MishkaAutomation.Resources.Changes.TriggerLimits`). It keeps which limits changed (`fields`), never their values.
    * `settings_changed`: a workflow's settings were saved. It keeps the workflow, its name at that
      moment and which settings changed (`fields`), never their values.

  A row is written only inside the action that makes the change, the trigger's `:new_secret`
  (`MishkaAutomation.Resources.Changes.SecretReplaced`) and those that turn its trust, or the workflow's `:update_settings`
  (`MishkaAutomation.Resources.Changes.PutSettings`), so the change and its line are kept together
  or not at all: `:record` passes only that way, and no person may call it. The history is append
  only and outlives its trigger: `trigger_id` points at no row.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  # A held wildcard (`admin:dashboard:automation:*` and above) covers these names already.
  @readers ~w(admin:dashboard:automation:workflow admin:api:automation:workflow)

  postgres do
    table "mishka_automation_trigger_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:trigger_id, :at]
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:at], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "Keeps one line of the history; only the trigger's `:new_secret`, its trust and its limits, and the workflow's `:update_settings` write it."
      accept [:trigger_id, :workflow_id, :title, :kind, :fields, :by_id]
    end
  end

  policies do
    policy action(:record) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :trigger_id, :uuid, public?: true
    attribute :workflow_id, :uuid, allow_nil?: false, public?: true

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints max_length: 200, allow_empty?: true
      description "The trigger's title, or the workflow's name, when it changed."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :secret_replaced

      constraints one_of: [
                    :secret_replaced,
                    :trusted,
                    :untrusted,
                    :limits_changed,
                    :settings_changed
                  ]
    end

    attribute :fields, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "The settings that changed, by their names in `MishkaAutomation.Workflow.Page.SettingsForm`."
    end

    create_timestamp :at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      allow_nil? false
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end
end
