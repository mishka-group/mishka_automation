# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryStat do
  @moduledoc """
  The minute summary of a memory workflow's runs on one node (#142, ADR 0017): how many started,
  ended well, failed, ran past their time, took too many steps and were refused, and the
  milliseconds they took in all. A memory run writes no row of its own; each node counts its
  runs in memory and writes one row a workflow each minute
  (`MishkaAutomation.Memory.Stats.flush/0`), so a busy workflow costs one query a minute, not
  one a run.

  A row is one of its kind by workflow, node and minute. A node that writes twice in a minute, as
  it does when it stops (`MishkaAutomation.LastWrites`), adds to it. The counts of the minute a node
  crashed in are lost (`MishkaAutomation.Memory`'s list of what a crash loses).

  Only the engine writes them; a person reads a site's as they read its runs (the workflow area,
  their own site, the `viewer` role in the workflow's project).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  @counted [
    :started,
    :ok,
    :failed,
    :timeout,
    :over_budget,
    :refused,
    :total_ms,
    :crashed,
    :cancelled,
    :spilled
  ]

  postgres do
    table "mishka_automation_memory_stats"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
    end

    custom_indexes do
      index [:workflow_id, :minute], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :write do
      description "The engine writes the minute's counts of one memory workflow on one node."

      accept [:workflow_id, :node, :minute | @counted]
      upsert? true
      upsert_identity :one_a_minute
      upsert_fields @counted
      change atomic_update(:started, expr(started + upsert_conflict(:started)))
      change atomic_update(:ok, expr(ok + upsert_conflict(:ok)))
      change atomic_update(:failed, expr(failed + upsert_conflict(:failed)))
      change atomic_update(:timeout, expr(timeout + upsert_conflict(:timeout)))
      change atomic_update(:over_budget, expr(over_budget + upsert_conflict(:over_budget)))
      change atomic_update(:refused, expr(refused + upsert_conflict(:refused)))
      change atomic_update(:total_ms, expr(total_ms + upsert_conflict(:total_ms)))
      change atomic_update(:crashed, expr(crashed + upsert_conflict(:crashed)))
      change atomic_update(:cancelled, expr(cancelled + upsert_conflict(:cancelled)))
      change atomic_update(:spilled, expr(spilled + upsert_conflict(:spilled)))
    end
  end

  policies do
    bypass [action(:write), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:write) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:workflow",
                      "admin:api:automation:workflow"
                    ]}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if MishkaAutomation.Resources.Checks.Master

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: ["admin:dashboard:automation:*", "admin:api:automation:*"]}

      authorize_if {MishkaAutomation.Resources.Checks.ProjectRole,
                    role: :viewer, through: [:workflow]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :node, :string do
      allow_nil? false
      public? true
      constraints max_length: 255
      description "The node that counted them."
    end

    attribute :minute, :utc_datetime do
      allow_nil? false
      public? true
      description "The minute they were counted in, its first second."
    end

    attribute :started, :integer, allow_nil?: false, default: 0, public?: true
    attribute :ok, :integer, allow_nil?: false, default: 0, public?: true
    attribute :failed, :integer, allow_nil?: false, default: 0, public?: true
    attribute :timeout, :integer, allow_nil?: false, default: 0, public?: true
    attribute :over_budget, :integer, allow_nil?: false, default: 0, public?: true
    attribute :refused, :integer, allow_nil?: false, default: 0, public?: true
    attribute :crashed, :integer, allow_nil?: false, default: 0, public?: true
    attribute :cancelled, :integer, allow_nil?: false, default: 0, public?: true
    attribute :spilled, :integer, allow_nil?: false, default: 0, public?: true

    attribute :total_ms, :integer do
      allow_nil? false
      default 0
      public? true
      description "The milliseconds the minute's runs took, all added up."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true
  end

  identities do
    identity :one_a_minute, [:workflow_id, :node, :minute]
  end
end
