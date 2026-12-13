# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerChange do
  @moduledoc """
  A change of a webhook trigger's secret (#56): a person made a new one (`secret_replaced`), so
  the old address and signature stopped. It keeps who did it (`by`), when (`at`), the trigger, its
  workflow and the trigger's title at that moment, never the secret, sealed or not. One row is one
  line of the core's activity log (`MishkaAutomation.Activity.TriggerChanges`).

  A row is written only inside the trigger's own `:new_secret` action
  (`MishkaAutomation.Resources.Changes.SecretReplaced`), so the new secret and its line are kept
  together or not at all: `:record` passes only that way, and no person may call it. The history
  is append only and outlives its trigger: `trigger_id` points at no row.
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
      description "Keeps one line of a trigger's history; only the trigger's `:new_secret` writes it."
      accept [:trigger_id, :workflow_id, :title, :kind, :by_id]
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

    attribute :trigger_id, :uuid, allow_nil?: false, public?: true
    attribute :workflow_id, :uuid, allow_nil?: false, public?: true

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints max_length: 200, allow_empty?: true
      description "The trigger's title when it changed."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      default :secret_replaced
      constraints one_of: [:secret_replaced]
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
