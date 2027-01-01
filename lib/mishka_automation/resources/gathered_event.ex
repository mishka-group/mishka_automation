# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.GatheredEvent do
  @moduledoc """
  One event or call that came to a trigger that gathers them (#344,
  `MishkaAutomation.Triggers.Gather`): the trigger, the event's own `key`, its `payload` as the
  trigger would have given it to a run, and when it was heard. Writing it is all that hearing an
  event costs: no job, no lock, no signal and no run of its own.

  It waits until the trigger's job puts it into a run with the others (`gathered_at`, `run_id`).
  Then its payload is the run's, and the row keeps only its key, so the same event again within the
  site's "drop a repeat" hours is not gathered twice; a row with no key is deleted. The nightly trim
  deletes the rows whose hours are over (`MishkaAutomation.Resources.Actions.TrimSignals`).

  `bytes` is the size of its payload, which bounds how many go into one run. `weight` is what it takes
  of the room for waiting events: 1, and one more for every 10 KB, so a few large bodies fill it as
  many small ones do.

  Only the engine writes and reads it; a page reads the counts of the workflow
  (`MishkaAutomation.Resources.Fragments.WorkflowStarts`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "mishka_automation_gathered_events"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :trigger, on_delete: :delete
      reference :run, on_delete: :nilify
    end

    identity_index_names one_event: "mishka_automation_gathered_events_one_event_index"

    custom_indexes do
      index [:trigger_id, :heard_at],
        name: "mishka_automation_gathered_events_waiting_index",
        where: "gathered_at IS NULL",
        all_tenants?: true

      index [:workflow_id], all_tenants?: true
      index [:trigger_id], all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:site_id, :heard_at]
    end
  end

  actions do
    defaults [:read]

    create :hear do
      description "An event a gathering trigger heard waits for its run. The same key again is not written, unless the one before went into a run longer ago than `forgotten_before`."
      accept [:trigger_id, :workflow_id, :key, :payload, :bytes, :weight, :depth, :touched]
      argument :forgotten_before, :utc_datetime_usec, allow_nil?: false
      change set_attribute(:heard_at, &DateTime.utc_now/0)
      change set_attribute(:gathered_at, nil)
      change set_attribute(:run_id, nil)

      upsert? true
      upsert_identity :one_event

      upsert_fields [
        :payload,
        :bytes,
        :weight,
        :depth,
        :touched,
        :heard_at,
        :gathered_at,
        :run_id
      ]

      upsert_condition expr(not is_nil(gathered_at) and heard_at < ^arg(:forgotten_before))
    end

    update :gathered do
      description "It is in a run: the payload is the run's now."
      accept [:run_id]
      change set_attribute(:gathered_at, &DateTime.utc_now/0)
      change set_attribute(:payload, %{})
    end

    destroy :forget do
      primary? true
      description "It is in a run and has no key, or its key may be heard again."
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    policy always() do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :key, :string do
      public? true
      constraints max_length: 200

      description "The event's own id, which the trigger's dedupe compares; empty when it has none or the trigger drops no repeat."
    end

    attribute :payload, :map do
      allow_nil? false
      public? true
      default %{}
      description "What it hands the run, until it is in one."
    end

    attribute :bytes, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "The size of its payload as JSON."
    end

    attribute :weight, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
      description "The room it takes in the inbox: 1, and 1 more for every 10 KB."
    end

    attribute :depth, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "Its place in a chain of workflows that start each other."
    end

    attribute :touched, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "The marks of words from outside its data holds (`MishkaAutomation.Guard.Words`)."
    end

    attribute :heard_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When it came."
    end

    attribute :gathered_at, :utc_datetime_usec do
      public? true
      description "When it went into its run; empty while it waits."
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true
    belongs_to :trigger, MishkaAutomation.Trigger, allow_nil?: false, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true
  end

  identities do
    identity :one_event, [:trigger_id, :key]
  end
end
