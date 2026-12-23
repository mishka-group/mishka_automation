# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StartCount do
  @moduledoc """
  What a trigger's flood left of itself (#343): one row for a trigger and a minute, never one a
  call. It counts what is not written as a signal or a run:

    * `turned_away`: events and calls that came while the workflow already had as many starts
      waiting as it may (`MishkaAutomation.Triggers.Waiting`);
    * `too_old`: starts that waited as long as they may and were not started; each keeps its run,
      cancelled, so it can be started by hand;
    * `unlogged`: events and calls that would have started nothing anyway (not signed, repeated,
      skipped), over the number of signals a trigger keeps a minute;
    * `unmatched`: events that came and started nothing, as the trigger's "Only when" did not hold.

  Only the engine writes it, with `:add`, an upsert that adds to the minute's row: two servers and
  two batches of one minute are one row. `told_at` says the minute's line stands in the Control
  room's log (`MishkaAutomation.Triggers.Waiting.tell/1`). A row is broadcast on the topic of its
  workflow's triggers (`MishkaAutomation.Topics.triggers/1`), so the Triggers tab reads its counts
  again, and is trimmed with the site's signals
  (`MishkaAutomation.Resources.Actions.TrimSignals`).

  Nobody reads the rows themselves: a workflow's page and its row on Workflows read the sums
  (`MishkaAutomation.Resources.Fragments.WorkflowStarts`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  @counted [:turned_away, :too_old, :unlogged, :unmatched]

  @doc "The counts of a row."
  @spec counted() :: [atom()]
  def counted, do: @counted

  postgres do
    table "mishka_automation_start_counts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :trigger, on_delete: :delete
    end

    custom_indexes do
      index [:workflow_id, :minute], all_tenants?: true
      index [:trigger_id, :minute], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :add do
      description "The engine adds to the counts of a trigger's minute."
      accept [:workflow_id, :trigger_id, :minute | @counted]
      upsert? true
      upsert_identity :one_minute
      upsert_fields [:updated_at | @counted]
      change atomic_update(:turned_away, expr(turned_away + upsert_conflict(:turned_away)))
      change atomic_update(:too_old, expr(too_old + upsert_conflict(:too_old)))
      change atomic_update(:unlogged, expr(unlogged + upsert_conflict(:unlogged)))
      change atomic_update(:unmatched, expr(unmatched + upsert_conflict(:unmatched)))
    end

    update :told do
      description "The minute's line stands in the Control room's log."
      change filter(expr(is_nil(told_at)))
      change set_attribute(:told_at, &DateTime.utc_now/0)
    end

    destroy :trimmed do
      description "One row the nightly trim of the site's signals deletes."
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

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:trigger"
    publish :add, [:workflow_id]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :minute, :utc_datetime do
      allow_nil? false
      public? true
      description "The minute counted, as it began."
    end

    attribute :turned_away, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "Events and calls turned away, as enough starts already waited."
    end

    attribute :too_old, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "Starts that waited as long as they may and were not started."
    end

    attribute :unlogged, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0

      description "Events and calls that start nothing anyway, over the signals a trigger keeps a minute."
    end

    attribute :unmatched, :integer do
      allow_nil? false
      public? true
      default 0
      constraints min: 0
      description "Events that came while the trigger's \"Only when\" did not hold for them."
    end

    attribute :told_at, :utc_datetime_usec do
      public? true
      description "When the minute's line was written in the Control room's log."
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

    belongs_to :workflow, MishkaAutomation.Workflow, allow_nil?: false, public?: true
    belongs_to :trigger, MishkaAutomation.Trigger, allow_nil?: false, public?: true
  end

  identities do
    identity :one_minute, [:trigger_id, :minute]
  end
end
