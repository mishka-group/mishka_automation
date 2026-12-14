# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryAction do
  @moduledoc """
  A press of a memory-run control (#142, ADR 0017), with who, when, what and why: a workflow's or
  a site's memory runs paused, moved to durable or turned on again, a workflow's cap or memory
  limits changed, or what was in flight cancelled (`kind`). One row is one line of the core's activity log
  (`MishkaAutomation.Activity.MemoryActions`) and of the Control room's "What was changed".

  A workflow's control is its `:control_memory` action (`MishkaAutomation.Workflow`), which the
  workflow's publisher or owner, or a master, may press; it writes its row here
  (`MishkaAutomation.Resources.Changes.MemoryControlled`). A site's control is `:control_site`
  here, held to the settings area (`admin:dashboard:automation:settings`): it saves the site's
  memory state (`MishkaAutomation.Memory.Control.state_key/0`) and then keeps its row, or cancels the site's runs in flight on every node
  (`MishkaAutomation.Memory.Control.cancel/1`). A master names the site (its tenant). A node's
  control is `:control_node`, a master's only (no site): it stops the node taking memory runs,
  takes them again, or cancels every run in flight on it
  (`MishkaAutomation.Memory.Control.on_node/2`).

  Two controls are a master's for every site and server at once (scope `:global`, no site):
  `:control_node_cap` saves each server's cap (`MishkaAutomation.Memory.NodeCap`, nil for the
  app's ceiling) and `:control_sites` the sites that may run workflows in memory
  (`MishkaAutomation.Memory.sites_key/0`), each through
  `MishkaAutomation.Resources.Changes.MemoryGlobalControlled`, which keeps the row with the value
  before and after. Settings, Memory runs saves both through them
  (`MishkaAutomation.Settings.NodeCapForm`, `MishkaAutomation.Settings.SitesForm`).

  `from` and `to` are the values before and after (`on`, `paused`, `durable`, a cap, empty
  for the site's or the app's ceiling, memory limits as `MishkaAutomation.Resources.Changes.MemoryControlled.limits_text/1`,
  or how many sites the memory sites list named), `count` the runs a cancel stopped on the node it
  was pressed on (none for a node's cancel pressed on another node, whose own Keeper stops them),
  and `added` and `removed` the sites a change of the memory sites list put on and took off.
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

    create :control_node do
      description "Stops or takes again memory runs on one node, or cancels every run in flight on it, and keeps why (on All sites only)."
      accept [:kind, :node, :reason]
      validate one_of(:kind, [:closed, :opened, :cancelled])
      validate present(:node)
      change set_attribute(:scope, :node)
      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.MemoryNodeControlled
    end

    create :control_node_cap do
      description "Saves each server's cap of memory runs at once, nil for the app's ceiling, and keeps the change (on All sites only)."
      accept []

      argument :cap, :integer do
        constraints min: 1
        description "The cap, nil for the app's ceiling."
      end

      change set_attribute(:scope, :global)
      change set_attribute(:kind, :node_cap)
      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.MemoryGlobalControlled
    end

    create :control_sites do
      description "Saves the sites that may run workflows in memory, for every site, and keeps the change (on All sites only)."
      accept []

      argument :site_ids, {:array, :uuid} do
        allow_nil? false
        default []
        description "Every site that may, an empty list for none."
      end

      change set_attribute(:scope, :global)
      change set_attribute(:kind, :sites)
      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.MemoryGlobalControlled
    end
  end

  policies do
    policy action(:record) do
      forbid_if always()
    end

    policy action(:control_site) do
      authorize_if {AccessPermissions, permissions: @settings}
    end

    policy action([:control_node, :control_node_cap, :control_sites]) do
      authorize_if {AccessPermissions, permissions: @settings}
    end

    policy action([:control_node, :control_node_cap, :control_sites]) do
      authorize_if actor_attribute_equals(:site_id, nil)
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
      constraints one_of: [:site, :workflow, :node, :global]

      description "What the control acted on: the site's memory runs, one workflow's, one node's, or every site's and server's at once (the last two a master's)."
    end

    attribute :kind, :atom do
      allow_nil? false
      public? true

      constraints one_of: [
                    :paused,
                    :durable,
                    :on,
                    :cap,
                    :limits,
                    :cancelled,
                    :closed,
                    :opened,
                    :node_cap,
                    :sites
                  ]

      description "What was pressed: a state, a cap, a workflow's memory limits (#163), Cancel what is in flight, a node stopped (`closed`) or taking memory runs again (`opened`), each server's cap (`node_cap`) or the sites that may run workflows in memory (`sites`)."
    end

    attribute :node, :string do
      public? true
      constraints max_length: 255
      description "The node a node's control acted on."
    end

    attribute :from, :string do
      public? true
      constraints max_length: 40

      description "The value before: a state, a cap (empty for the site's), or memory limits (`MishkaAutomation.Resources.Changes.MemoryControlled.limits_text/1`)."
    end

    attribute :to, :string do
      public? true
      constraints max_length: 40
      description "The value after."
    end

    attribute :count, :integer do
      public? true
      constraints min: 0
      description "The runs a cancel stopped on the node it was pressed on."
    end

    attribute :added, {:array, :uuid} do
      public? true
      description "The sites a change of the memory sites list put on it."
    end

    attribute :removed, {:array, :uuid} do
      public? true
      description "The sites a change of the memory sites list took off it."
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
