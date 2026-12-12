# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowTrust do
  @moduledoc """
  A workflow's level as something earned (#37, #56): asking to go up, raising, and the drop when a
  raise ends, with the evidence each one reads.

  ## Evidence

  `level_since` is when its level last changed: its newest ledger entry
  (`MishkaAutomation.LevelChange`) that made, raised or dropped it and that no `undone` entry
  takes back. A refusal, an undo, a closed or an expired request changes no level. The evidence
  and the drop after failed runs (`MishkaAutomation.Resources.Actions.DropAfterFailures`) both
  count from it, by when each run started (`inserted_at`).

  `evidence` reads, in one grouped query, what the gate measures since then: `runs` at this
  level (the runs that finished well or failed; a cancelled run and a sandbox run never count),
  `clean` (the succeeded runs newer than its newest failed one: the runs in a row that finished
  well, which a cancelled run never breaks), that newest failed run itself (`bad_number`,
  `bad_state`, `bad_at`, none when it has none), `days` (the calendar days, in UTC, the runs
  started on), `people` and `sources` (the kinds of start) they came from, `failed_week` (failed
  runs of the last 7 days), and the cards of its runs of the last 30 days: `approved`,
  `changes`, `rejected`, and `streak`, the approvals in a row since the last card sent back or
  rejected. `MishkaAutomation.Workflow.Trust` turns them into the rule and the gate.

  ## Asking, raising, dropping

    * `:ask_level` (`:master_ask_level`): a publisher of its project asks one person who may
      raise it (`to_id`) to raise it one level, saying why. It opens a level card on Decisions
      (`MishkaAutomation.Wait :open_level`, `MishkaAutomation.Resources.Changes.AskLevel`), only
      while the rule holds (`MishkaAutomation.Workflow.Trust.may_ask/1`) and no request of it is
      open.
    * `:raise_level` (`:master_raise_level`): a master or a person holding all of Automation
      (the site's owner) raises it one level until a day at most three months ahead
      (`MishkaAutomation.Resources.Changes.RaiseLevel`), and a publisher of its project up to the
      level their role allows (`raise_to`, `MishkaAutomation.Workflow.Trust.ceiling/2`), with
      the lines its move needs on record; a master or the site's owner may raise it anyway with
      a reason (`anyway`). Approving a level card does it, as the person who approved.
    * `:undo_raise` (`:master_undo_raise`): a raise taken back a moment after it, as the undo of
      its request's answer (`MishkaAutomation.Wait :undo_level_answer`): back one level, with the
      end of the raise that ran before it (`MishkaAutomation.Resources.Changes.UndoRaise`). The
      same people as `:raise_level` run it.
    * `:drop_level`: the engine drops it one level once its raise ended (`level_until`), every
      ten minutes (the `:level_ended` trigger), by itself. Only AshOban runs it and its read
      (the bypass sits first among the resource's own policies, so no other policy hides a row).
    * `:drop_after_failures`: a run of it ended (`:run_ended`, after commit, `AshOban.Signals`);
      when its last runs at this level ended failed in a row as often as its site says
      (`MishkaAutomation.Workflow.Trust.rule/1`, `drop_after`), it drops one level by itself with
      `:drop_for_failures` (`MishkaAutomation.Resources.Actions.DropAfterFailures`). Only the
      signal runs it.

  Each one that changes the level emits `:level_changed` (`MishkaAutomation.Engine.Signals`), so
  the ledger keeps it with who, why and the evidence.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [AshOban],
    authorizers: [Ash.Policy.Authorizer]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.LevelChanged
  alias MishkaAutomation.Resources.Changes
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  oban do
    triggers do
      trigger :level_ended do
        action :drop_level
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(not is_nil(level_until) and level_until <= now() and level > 1)
        queue(:automation)
        scheduler_cron("*/10 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.LevelEnded)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.LevelEnded)
      end
    end
  end

  actions do
    read :engine_read do
      description "The `:level_ended` trigger's read: every site's workflows when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    update :ask_level do
      description "Asks a person who may raise it to raise it one level, with why: a card on Decisions."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :to_id, :uuid, allow_nil?: false

      argument :reason, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 500]

      change Changes.AskLevel
    end

    update :master_ask_level do
      description "Asks a person who may raise it to raise it one level, with why, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :to_id, :uuid, allow_nil?: false

      argument :reason, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 500]

      change Changes.AskLevel
    end

    update :raise_level do
      description "Raises its level one step until a day, with why and the evidence on record."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :level, :integer, allow_nil?: false, constraints: [min: 2, max: 4]
      argument :until, :utc_datetime_usec, allow_nil?: false
      argument :reason, :string, constraints: [max_length: 500]
      argument :evidence, :map, default: %{}

      argument :request_id, :uuid,
        description: "The request to go up it answers, whose person lines count for its gate."

      argument :anyway, :string,
        constraints: [max_length: 500],
        description: "Why a master or the site's owner raises it with a line of its gate missing."

      change Changes.RaiseLevel

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:raised, [:reason, :evidence, :until, :anyway]),
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    update :master_raise_level do
      description "Raises its level one step until a day, with why and the evidence on record, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :level, :integer, allow_nil?: false, constraints: [min: 2, max: 4]
      argument :until, :utc_datetime_usec, allow_nil?: false
      argument :reason, :string, constraints: [max_length: 500]
      argument :evidence, :map, default: %{}

      argument :request_id, :uuid,
        description: "The request to go up it answers, whose person lines count for its gate."

      argument :anyway, :string,
        constraints: [max_length: 500],
        description: "Why a master or the site's owner raises it with a line of its gate missing."

      change Changes.RaiseLevel

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:raised, [:reason, :evidence, :until, :anyway]),
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    update :undo_raise do
      description "Takes back a raise a moment after it: back one level, with the end of the raise that ran before it."
      require_atomic? false
      validate {TenantContext, require_master: false}
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 3]
      argument :until, :utc_datetime_usec
      argument :evidence, :map, default: %{}
      change Changes.UndoRaise

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:undone, [:evidence]),
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    update :master_undo_raise do
      description "Takes back a raise a moment after it: back one level, with the end of the raise that ran before it, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      argument :level, :integer, allow_nil?: false, constraints: [min: 1, max: 3]
      argument :until, :utc_datetime_usec
      argument :evidence, :map, default: %{}
      change Changes.UndoRaise

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:undone, [:evidence]),
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    update :drop_level do
      description "Its raise ended: it drops one level by itself."
      require_atomic? false
      change Changes.DropLevel

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name, reason: :level_reason],
        values: [from: previous(:level), kind: :dropped],
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    action :drop_after_failures do
      description "A run of it ended (`:run_ended`): it drops one level when its last runs at this level failed in a row as often as its site says."
      transaction? true
      argument :signal, MishkaAutomation.Engine.Signals.RunEnded, allow_nil?: false
      run MishkaAutomation.Resources.Actions.DropAfterFailures
    end

    update :drop_for_failures do
      description "Its last runs failed in a row: it drops one level by itself."
      require_atomic? false
      argument :failed, :integer, allow_nil?: false, constraints: [min: 1]
      change {Changes.DropLevel, why: :failures}

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name, reason: :level_reason],
        values: [from: previous(:level), kind: :dropped],
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :run_ended, :drop_after_failures, delivery: {AshOban.Signals, queue: :automation}
    end
  end

  policies do
    policy action([:engine_read, :drop_level, :drop_for_failures]) do
      forbid_if always()
    end

    policy action([:ask_level, :master_ask_level]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end

    policy action([:raise_level, :master_raise_level]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     exists(project.members, user_id == ^actor(:id) and raise_to >= ^arg(:level))
                   )
    end

    policy action([:undo_raise, :master_undo_raise]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     exists(project.members, user_id == ^actor(:id) and raise_to >= parent(level))
                   )
    end
  end

  attributes do
    attribute :level_until, :utc_datetime_usec do
      public? true
      description "When its raise ends and it drops one level; nil when no raise is running."
    end
  end

  relationships do
    has_many :level_requests, MishkaAutomation.Wait do
      public? true
      filter expr(purpose == :level)
      sort inserted_at: :desc
      description "Its requests to go up, each a level card of Decisions."
    end
  end

  aggregates do
    first :open_request_id, :level_requests, :id do
      public? true
      filter expr(state == :open)
      multitenancy :bypass
      authorize? false
      description "Its open request to go up, nil when none is open."
    end
  end

  calculations do
    calculate :level_since,
              :utc_datetime_usec,
              expr(
                fragment(
                  """
                  (SELECT max(lc.inserted_at) FROM mishka_automation_level_changes AS lc
                   WHERE lc.workflow_id = ? AND lc.kind IN ('created', 'raised', 'dropped')
                     AND NOT EXISTS (SELECT 1 FROM mishka_automation_level_changes AS u
                                     WHERE u.workflow_id = lc.workflow_id AND u.kind = 'undone'
                                       AND u.evidence->>'undoes' = lc.id::text))
                  """,
                  id
                )
              ) do
      public? true

      description "When its level last changed: its newest ledger entry that made, raised or dropped it and was not taken back; nil when the ledger has none (see the moduledoc)."
    end

    calculate :evidence,
              :map,
              expr(
                fragment(
                  """
                  (SELECT jsonb_build_object(
                     'runs', count(r.id),
                     'clean', count(r.id) FILTER (WHERE r.state = 'succeeded' AND r.inserted_at > l.bad_at),
                     'days', count(DISTINCT r.inserted_at::date),
                     'people', count(DISTINCT r.started_by_id),
                     'sources', count(DISTINCT r.started_by_kind),
                     'failed_week', (SELECT count(*) FROM mishka_automation_runs AS f
                                     WHERE f.workflow_id = ? AND NOT f.sandbox AND f.state = 'failed'
                                       AND f.inserted_at >= (now() AT TIME ZONE 'UTC') - interval '7 days'),
                     'approved', max(c.approved), 'changes', max(c.changes),
                     'rejected', max(c.rejected), 'streak', max(c.streak),
                     'bad_number', max(l.bad_number), 'bad_state', max(l.bad_state::text),
                     'bad_at', max(l.bad_when))
                   FROM (SELECT s.since, COALESCE(bad.inserted_at, '-infinity'::timestamp) AS bad_at,
                                bad.number AS bad_number, bad.state AS bad_state, bad.inserted_at AS bad_when
                         FROM (SELECT COALESCE(?, '-infinity'::timestamp) AS since) AS s
                         LEFT JOIN LATERAL (SELECT b.inserted_at, b.number, b.state FROM mishka_automation_runs AS b
                                            WHERE b.workflow_id = ? AND NOT b.sandbox
                                              AND b.state = 'failed' AND b.inserted_at >= s.since
                                            ORDER BY b.inserted_at DESC LIMIT 1) AS bad ON true) AS l
                   CROSS JOIN (SELECT
                       count(*) FILTER (WHERE w.answer_kind = 'approved') AS approved,
                       count(*) FILTER (WHERE w.answer_kind = 'changes') AS changes,
                       count(*) FILTER (WHERE w.answer_kind = 'rejected') AS rejected,
                       count(*) FILTER (WHERE w.answer_kind = 'approved' AND w.answered_at > COALESCE(
                         (SELECT max(w2.answered_at) FROM mishka_automation_waits AS w2
                          JOIN mishka_automation_runs AS r2 ON r2.id = w2.run_id
                          WHERE r2.workflow_id = ? AND r2.inserted_at >= (now() AT TIME ZONE 'UTC') - interval '30 days'
                            AND w2.kind = 'decision' AND w2.answer_kind IN ('changes', 'rejected')
                            AND w2.answered_at >= (now() AT TIME ZONE 'UTC') - interval '30 days'),
                         '-infinity'::timestamp)) AS streak
                     FROM mishka_automation_waits AS w
                     JOIN mishka_automation_runs AS rw ON rw.id = w.run_id
                     WHERE rw.workflow_id = ? AND rw.inserted_at >= (now() AT TIME ZONE 'UTC') - interval '30 days'
                       AND w.kind = 'decision' AND w.state = 'answered'
                       AND w.answered_at >= (now() AT TIME ZONE 'UTC') - interval '30 days') AS c
                   LEFT JOIN mishka_automation_runs AS r
                     ON r.workflow_id = ? AND NOT r.sandbox AND r.inserted_at >= l.since
                        AND r.state IN ('succeeded', 'failed'))
                  """,
                  id,
                  level_since,
                  id,
                  id,
                  id,
                  id
                )
              ) do
      public? true

      description "What the gate measures since its last level change, in one grouped read (see the moduledoc)."
    end
  end
end
