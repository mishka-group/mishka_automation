# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowStarts do
  @moduledoc """
  The starts of a `MishkaAutomation.Workflow` that wait (#343, `MishkaAutomation.Triggers.Waiting`):

    * `starts_wait_most` and `starts_wait_hours`, set on its Settings tab: how many of its
      triggers' starts may wait and for how long, empty for the site's ("Starts that may wait",
      "A start waits at most", `MishkaAutomation.Triggers.Defaults`), and never more than the site's;
    * what its pages say: `waiting_starts` and `oldest_waiting_at`, `turned_away_now` (this
      minute), `turned_away_before` (the minute before), `turned_away_today` and `too_old_today`
      (UTC), and `gathering_events` and `oldest_gathering_at`, the events that wait to be gathered
      into a run (#344), all read in the row's own query (`shown/0`);
    * what a release asks of each workflow with waiting runs, in one read
      (`MishkaAutomation.Resources.Actions.ReleaseHeld`): `oldest_held_at`, `held_by_hand`,
      `held_for_minute`, `held_with_needs`, `going_count`, `started_lately` and `oldest_started_lately`.

  The AshOban trigger `:start_waiting` (one job a workflow, no scheduler) runs at the time the
  next of its waiting starts may begin. It exists only while starts wait for their minute: the
  first one held queues it, and it queues itself again while more wait.

  `:end_archived` ends the runs of an archived workflow (`MishkaAutomation.Workflow.Archived`).

  `turning_away_since` is set while events and calls are turned away, and `too_old_told_on` on the
  day its owner was told of starts that waited too long: each is written by one conditional update,
  so of two servers one tells. The engine alone may run these actions (the resource's policies).
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban]

  alias MishkaAutomation.Resources.Fragments.WorkflowNeeds

  @shown [
    :waiting_starts,
    :oldest_waiting_at,
    :turned_away_now,
    :turned_away_before,
    :turned_away_today,
    :too_old_today,
    :gathering_events,
    :oldest_gathering_at
  ]

  @doc "What a page loads to say how many starts wait and how many were turned away."
  @spec shown() :: [atom()]
  def shown, do: @shown ++ WorkflowNeeds.needs_shown()

  oban do
    triggers do
      trigger :start_waiting do
        action :start_waiting
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state != :draft)
        queue(:automation)
        scheduler_cron(false)
        lock_for_update?(false)
        max_attempts(3)
        worker_opts(unique: MishkaAutomation.Triggers.Waiting.one_job())
        worker_module_name(MishkaAutomation.Triggers.Workers.StartWaiting)
      end

      trigger :end_archived do
        action :end_archived
        read_action :engine_read
        use_tenant_from_record?(true)

        where expr(
                state == :archived and archived_at <= ago(1, :minute) and
                  exists(runs, state in [:held, :queued, :running, :waiting])
              )

        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_opts(unique: MishkaAutomation.Workflow.Archived.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.EndArchived)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.EndArchived)
      end
    end
  end

  actions do
    update :start_waiting do
      description "The engine: its waiting starts that may begin now begin, oldest first; those that waited too long are ended."
      require_atomic? false
      transaction? false
      accept []
      change MishkaAutomation.Resources.Changes.StartWaiting
    end

    update :end_archived do
      description "The engine: it is archived, so the runs it still has are stopped, with their cards."
      require_atomic? false
      transaction? false
      accept []
      change {MishkaAutomation.Resources.Changes.EndArchived, do: :end}
    end

    update :turning_away do
      description "The engine: a spell of turning away began."
      require_atomic? false
      accept []
      change filter(expr(is_nil(turning_away_since)))
      change set_attribute(:turning_away_since, &DateTime.utc_now/0)
    end

    update :turned_away_over do
      description "The engine: nothing was turned away for a while, so the spell is over."
      require_atomic? false
      accept []
      change filter(expr(not is_nil(turning_away_since)))
      change set_attribute(:turning_away_since, nil)
    end

    update :too_old_told do
      description "The engine: its owner hears today of starts that waited too long."
      require_atomic? false
      accept []
      argument :on, :date, allow_nil?: false
      change filter(expr(is_nil(too_old_told_on) or too_old_told_on < ^arg(:on)))
      change set_attribute(:too_old_told_on, arg(:on))
    end
  end

  attributes do
    attribute :starts_wait_most, :integer do
      public? true
      constraints min: 100, max: 50_000

      description "How many of its triggers' starts may wait; empty for the site's, which also caps it."
    end

    attribute :starts_wait_hours, :integer do
      public? true
      constraints min: 1, max: 168

      description "How many hours a trigger's start waits at most; empty for the site's, which also caps it."
    end

    attribute :turning_away_since, :utc_datetime_usec do
      public? true
      description "Since when its triggers' events and calls are turned away; nil while none is."
    end

    attribute :too_old_told_on, :date do
      public? true
      description "The UTC day its owner last heard of starts that waited too long."
    end
  end

  relationships do
    has_many :start_counts, MishkaAutomation.StartCount
    has_many :gathered_events, MishkaAutomation.GatheredEvent
  end

  aggregates do
    count :waiting_starts, :runs do
      public? true
      filter expr(state == :held and started_by_kind not in [:person, :workflow])
      multitenancy :bypass
      authorize? false
      description "How many of its triggers' starts wait."
    end

    min :oldest_waiting_at, :runs, :inserted_at do
      public? true
      filter expr(state == :held and started_by_kind not in [:person, :workflow])
      multitenancy :bypass
      authorize? false
      description "When the oldest of its triggers' starts that wait came."
    end

    sum :turned_away_now, :start_counts, :turned_away do
      public? true
      filter expr(minute > ago(1, :minute))
      multitenancy :bypass
      authorize? false
      description "Events and calls turned away in the minute that goes on."
    end

    sum :turned_away_before, :start_counts, :turned_away do
      public? true
      filter expr(minute > ago(2, :minute) and minute <= ago(1, :minute))
      multitenancy :bypass
      authorize? false
      description "Events and calls turned away in the whole minute before."
    end

    sum :turned_away_today, :start_counts, :turned_away do
      public? true
      filter expr(minute >= fragment("date_trunc('day', timezone('UTC', now()))"))
      multitenancy :bypass
      authorize? false
      description "Events and calls turned away today (UTC)."
    end

    sum :too_old_today, :start_counts, :too_old do
      public? true
      filter expr(minute >= fragment("date_trunc('day', timezone('UTC', now()))"))
      multitenancy :bypass
      authorize? false
      description "Starts that waited too long and were not started, today (UTC)."
    end

    sum :unlogged_today, :start_counts, :unlogged do
      public? true
      filter expr(minute >= fragment("date_trunc('day', timezone('UTC', now()))"))
      multitenancy :bypass
      authorize? false

      description "Events and calls that start nothing anyway and were counted, not kept as signals, today (UTC)."
    end

    count :gathering_events, :gathered_events do
      public? true
      filter expr(is_nil(gathered_at))
      multitenancy :bypass
      authorize? false
      description "How many events wait to be gathered into a run."
    end

    min :oldest_gathering_at, :gathered_events, :heard_at do
      public? true
      filter expr(is_nil(gathered_at))
      multitenancy :bypass
      authorize? false
      description "When the oldest event that waits to be gathered came."
    end

    min :oldest_held_at, :runs, :inserted_at do
      filter expr(state == :held and held_for != :needs)
      multitenancy :bypass
      authorize? false
    end

    count :held_by_hand, :runs do
      filter expr(
               state == :held and held_for != :needs and started_by_kind in [:person, :workflow]
             )

      multitenancy :bypass
      authorize? false
    end

    count :held_for_minute, :runs do
      filter expr(state == :held and held_for == :per_minute)
      multitenancy :bypass
      authorize? false
    end

    count :held_with_needs, :runs do
      filter expr(state == :held and held_for != :needs and fragment("? <> '{}'", needs))
      multitenancy :bypass
      authorize? false
    end

    count :going_count, :runs do
      filter expr(takes_slot and sandbox == false)
      multitenancy :bypass
      authorize? false
    end

    count :turns_waiting, :runs do
      filter expr(waits_turn)
      multitenancy :bypass
      authorize? false
    end

    count :started_lately, :runs do
      filter expr(started_at > ago(1, :minute) and started_by_kind not in [:person, :workflow])
      multitenancy :bypass
      authorize? false
    end

    min :oldest_started_lately, :runs, :started_at do
      filter expr(started_at > ago(1, :minute) and started_by_kind not in [:person, :workflow])
      multitenancy :bypass
      authorize? false
    end
  end
end
