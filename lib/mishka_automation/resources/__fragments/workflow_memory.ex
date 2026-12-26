# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowMemory do
  @moduledoc """
  A memory workflow's controls (#142, ADR 0017, `MishkaAutomation.Memory.Control`):

    * `memory_state`: `:on`, `:paused` (new starts refused, a webhook answers `503`) or
      `:durable` (new starts run as durable runs); runs in flight finish. Read live from the
      trigger cache, so it holds from the next start, without a publish.
    * `:control_memory` (and `:master_control_memory`, any site): sets `memory_state` or
      `memory_at_once`, puts its own memory `limits` in its draft (from its next publish, #163),
      or with `cancel: true` stops what is in flight, with a `reason`. Each
      press is kept as a `MishkaAutomation.MemoryAction` row, one line of the activity log
      (`MishkaAutomation.Resources.Changes.MemoryControlled`). The workflow's publisher or owner,
      or a master, may press it, as they may change its settings.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @archived dgettext_noop(
              "errors",
              "It is archived, so it can't be changed. Bring it back first."
            )

  actions do
    update :control_memory do
      description "Pauses, moves to durable or turns on again its memory runs, changes their cap, or stops those in flight, and keeps why."
      require_atomic? false
      validate {TenantContext, require_master: false}
      accept [:memory_state, :memory_at_once]

      argument :cancel, :boolean do
        default false
        description "Stop its memory runs in flight on every node."
      end

      argument :reason, :string, constraints: [max_length: 500]

      argument :limits, :map do
        description "Its own memory limits (`on_full`, `keep_failures`, `keep_failure_input`, `sample_every`), put in its draft's `limits.memory`: they hold from its next publish (#163)."
      end

      validate attribute_does_not_equal(:state, :archived),
        where: argument_equals(:cancel, false),
        message: @archived

      change Changes.MemoryControlled
    end

    update :master_control_memory do
      description "As `:control_memory`, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      accept [:memory_state, :memory_at_once]

      argument :cancel, :boolean do
        default false
        description "Stop its memory runs in flight on every node."
      end

      argument :reason, :string, constraints: [max_length: 500]

      argument :limits, :map do
        description "Its own memory limits (`on_full`, `keep_failures`, `keep_failure_input`, `sample_every`), put in its draft's `limits.memory`: they hold from its next publish (#163)."
      end

      validate attribute_does_not_equal(:state, :archived),
        where: argument_equals(:cancel, false),
        message: @archived

      change Changes.MemoryControlled
    end
  end

  policies do
    policy action([:control_memory, :master_control_memory]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end
  end

  attributes do
    attribute :memory_state, :atom do
      allow_nil? false
      default :on
      public? true
      constraints one_of: [:on, :paused, :durable]

      description "Its memory runs: `:on`, `:paused` (new starts refused) or `:durable` (new starts run durable); runs in flight finish (#142)."
    end
  end
end
