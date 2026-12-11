# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeSwitch do
  @moduledoc """
  A step type turned off, or on again, on one site (#63, "Turn it off"): one row per site and step
  type key, with why it was turned off and who did it.

  While a step type is off on a site, the builder's library of that site does not offer it
  (`MishkaAutomation.StepType.usable/1`) and a workflow whose new version holds a step of it is
  not published (`MishkaAutomation.Resources.Changes.StepTypesOn`). Live versions keep running:
  the engine does not read the switch. The other sites are not touched.

  `:turn_off` and `:turn_on` both write the one row of the key (an upsert on `:one_per_key`), so
  "Undo" and "Turn it on" are the same action, and the reason and the person who turned it off
  stay on the row after it is on again.

  Each write is told on `"automation:step_type_switch:changed"` (and `…:<site_id>:changed`), so a
  node drops the site's memory gate row (`MishkaAutomation.Memory.Gate`).

  The pages open it with the library area (`admin:dashboard:automation:library`); a site user
  reads and writes only their own site's. Both are a site's actions, with the site as the tenant:
  the One step type page offers the switch only in one site, a site admin's or the one a master
  picked in the top bar (`MishkaCmsCore.Accounts.AdminSite`), never on All sites.

  ## Telemetry

    * `[:mishka_cms, :automation_step_type, :switched]` after a step type was turned off or on,
      with the metadata `:site_id`, `:key` and `:off`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @write ["admin:dashboard:automation:library", "admin:api:automation:library"]
  @read @write ++ ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  postgres do
    table "mishka_automation_step_type_switches"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :off_by, on_delete: :nilify
    end

    custom_indexes do
      index [:off_by_id], where: "off_by_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :turn_off do
      description "Turns a step type off on the site, with why."
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:off, :reason, :off_by_id, :updated_at]
      accept [:key]

      argument :reason, :string do
        allow_nil? false
        constraints min_length: 1, max_length: 500
      end

      validate {TenantContext, require_master: false}
      change set_attribute(:off, true)
      change set_attribute(:reason, arg(:reason))
      change relate_actor(:off_by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.StepTypeSwitched
    end

    create :turn_on do
      description "Lets the site use a step type again; why and who turned it off are kept."
      upsert? true
      upsert_identity :one_per_key
      upsert_fields [:off, :updated_at]
      accept [:key]
      validate {TenantContext, require_master: false}
      change set_attribute(:off, false)
      change MishkaAutomation.Resources.Changes.StepTypeSwitched
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:step_type_switch"

    publish_all :create, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :key, :string do
      allow_nil? false
      public? true
      constraints max_length: 120, match: ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?$/
      description "The step type's key (`MishkaAutomation.StepType`), installed or not."
    end

    attribute :off, :boolean do
      allow_nil? false
      public? true
      default true
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 500
      description "Why it was last turned off; kept after it is on again."
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      allow_nil? false
      public? true
    end

    belongs_to :off_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who last turned it off."
    end
  end

  identities do
    identity :one_per_key, [:site_id, :key]
  end
end
