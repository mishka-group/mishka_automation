# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryAction do
  @moduledoc """
  A press of a memory-run control (#142, ADR 0017), with who, when, what and why: a workflow's or
  a site's memory runs paused, moved to durable or turned on again, a workflow's cap changed, or
  what was in flight cancelled (`kind`). One row is one line of the core's activity log
  (`MishkaAutomation.Activity.MemoryActions`) and of the Control room's "What was changed".

  A workflow's control is its `:control_memory` action (`MishkaAutomation.Workflow`), which the
  workflow's publisher or owner, or a master, may press; it writes its row here
  (`MishkaAutomation.Resources.Changes.MemoryControlled`). A site's control is `:control_site`
  here, held to the settings area (`admin:dashboard:automation:settings`): it saves the site's
  memory state (`MishkaAutomation.Memory.Control.state_key/0`) and then keeps its row, or cancels the site's runs in flight on every node
  (`MishkaAutomation.Memory.Control.cancel/1`). A master names the site (its tenant).

  `from` and `to` are the values before and after (`on`, `paused`, `durable`, or a cap; empty
  for the site's), `count` the runs a cancel stopped on the node it was pressed on.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]
  @read @settings ++ ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  postgres do
    table "mishka_automation_memory_actions"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :nilify
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:site_id], where: "site_id IS NOT NULL", all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:at], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "The engine keeps one press of a workflow's memory control (no person calls it)."
      accept [:scope, :workflow_id, :kind, :from, :to, :count, :reason, :by_id]
    end

    create :control_site do
      description "Pauses, moves to durable or turns on again a site's memory runs, or cancels those in flight, and keeps why."
      accept [:kind, :reason]
      validate {TenantContext, require_master: false}
      validate one_of(:kind, [:paused, :durable, :on, :cancelled])
      change set_attribute(:scope, :site)
      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.MemorySiteControlled
    end
  end

  policies do
    policy action(:record) do
      forbid_if always()
    end

    policy action(:control_site) do
      authorize_if {AccessPermissions, permissions: @settings}
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:memory_action"

    publish_all :create, [:site_id, "created"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :scope, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:site, :workflow]
      description "What the control acted on: the site's memory runs, or one workflow's."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:paused, :durable, :on, :cap, :cancelled]
      description "What was pressed: a state, a cap, or Cancel what is in flight."
    end

    attribute :from, :string do
      public? true
      constraints max_length: 20
      description "The value before: a state, or a cap; empty for the site's."
    end

    attribute :to, :string do
      public? true
      constraints max_length: 20
      description "The value after."
    end

    attribute :count, :integer do
      public? true
      constraints min: 0
      description "The runs a cancel stopped on the node it was pressed on."
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 500
      description "Why, as the person wrote it."
    end

    create_timestamp :at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow, public?: true

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end
end
