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
  level (the runs that finished or failed; a cancelled run and a sandbox run never count),
  `clean` (the runs in a row that finished well: those newer than its newest run that failed or
  finished with a warning, which a cancelled run never breaks), the run that broke that row
  (`bad_number`, `bad_state`, `bad_at`, none when it has none), `days` (the calendar days of its site the runs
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
      a reason (`anyway`). A workflow that is failing now is raised by nobody. Approving a level card
      does it, as the person who approved, and so does "Raise anyway" on its Trust tab
      (`MishkaAutomation.Workflow.Page.RaiseForm`).
    * `:undo_raise` (`:master_undo_raise`): a raise taken back a moment after it
      (`MishkaAutomation.Workflow.RaiseBack`), as the undo of its request's answer
      (`MishkaAutomation.Wait :undo_level_answer`) or of "Raise anyway": back one level, with the
      end of the raise that ran before it (`MishkaAutomation.Resources.Changes.UndoRaise`). The
      same people as `:raise_level` run it.
    * `:drop_level`: the engine drops it one level once its raise ended (`level_until`), every
      ten minutes (the `:level_ended` trigger), by itself. Every way down gives the level it arrives
      at the end that level had (`MishkaAutomation.Workflow.RaiseBack.put_end/2`). Only AshOban runs it and its read
      (the bypass sits first among the resource's own policies, so no other policy hides a row).
    * `:drop_after_checks`: a check held one of its live steps (`:check_held`, after commit); when they held
      its last runs at this level in a row as often as its rule says (`drop_checks`), it drops one level by
      itself with `:drop_for_checks` (`MishkaAutomation.Resources.Actions.DropAfterChecks`). Only the signal
      runs it.
    * `:drop_after_failures`: a run of it ended (`:run_ended`, after commit, `AshOban.Signals`);
      when its last runs at this level ended failed in a row as often as its rule says
      (`MishkaAutomation.Workflow.Trust.rule_of/1`, `drop_after`), it drops one level by itself with
      `:drop_for_failures` (`MishkaAutomation.Resources.Actions.DropAfterFailures`). Only the
      signal runs it.

    * `:set_trust_rule` (`:master_set_trust_rule`): whoever may change its settings gives it its own rule
      (`trust_rule`), or its site's again; a number easier than the site's takes who may raise anyway, a
      reason and a workflow that is not failing (`MishkaAutomation.Resources.Changes.SetTrustRule`). It
      holds at once, with no publish, and its ledger keeps a `rule` line. The level, the count so far and
      an open request stay as they are. A copy and a template start with the site's rule.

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
  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @archived dgettext_noop(
              "errors",
              "It is archived, so it can't be changed. Bring it back first."
            )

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

    update :set_trust_rule do
      description "Gives it its own rule (when it may ask to go up, and when it drops), or its site's again."
      require_atomic? false
      validate {TenantContext, require_master: false}

      argument :rule, :map do
        description "The four numbers together: `runs`, `in_a_row`, `drop_after` and `drop_checks`; nil for the site's rule."
      end

      argument :reason, :string,
        constraints: [max_length: 500],
        description: "Why; needed when a number is easier than the site's."

      argument :evidence, :map, public?: false
      validate attribute_does_not_equal(:state, :archived), message: @archived
      change Changes.SetTrustRule

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:rule, [:reason, :evidence]),
        where: [changing(:trust_rule)]
    end

    update :master_set_trust_rule do
      description "Gives it its own rule (when it may ask to go up, and when it drops), or its site's again, on any site: a master."
      require_atomic? false
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite

      argument :rule, :map do
        description "The four numbers together: `runs`, `in_a_row`, `drop_after` and `drop_checks`; nil for the site's rule."
      end

      argument :reason, :string,
        constraints: [max_length: 500],
        description: "Why; needed when a number is easier than the site's."

      argument :evidence, :map, public?: false
      validate attribute_does_not_equal(:state, :archived), message: @archived
      change Changes.SetTrustRule

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:rule, [:reason, :evidence]),
        where: [changing(:trust_rule)]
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

    action :drop_after_checks do
      description "A check held one of its live steps (`:check_held`): it drops one level when they held its last runs in a row as often as its rule says."
      transaction? true
      argument :signal, MishkaAutomation.Engine.Signals.CheckHeld, allow_nil?: false
      run MishkaAutomation.Resources.Actions.DropAfterChecks
    end

    update :drop_for_checks do
      description "Its checks held its last runs in a row: it drops one level by itself."
      require_atomic? false
      argument :checks, {:array, :string}, allow_nil?: false
      argument :evidence, :map, allow_nil?: false
      change {Changes.DropLevel, why: :checks}

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name, reason: :level_reason],
        values: [from: previous(:level), kind: :dropped, evidence: arg(:evidence)],
        where: [changing(:level)]

      emit MishkaAutomation.Engine.Signals, :workflow_moved,
        fields: [workflow_id: :id],
        where: [changing(:level)]
    end

    action :drop_after_failures do
      description "A run of it ended (`:run_ended`): it drops one level when its last runs at this level failed in a row as often as its rule says."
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
      on :check_held, :drop_after_checks, delivery: {AshOban.Signals, queue: :automation}
    end
  end

  policies do
    policy action([:engine_read, :drop_level, :drop_for_failures, :drop_for_checks]) do
      forbid_if always()
    end

    policy action([:ask_level, :master_ask_level]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end

    policy action([:set_trust_rule, :master_set_trust_rule]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :publisher}
    end

    policy action([:raise_level, :master_raise_level]) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}

      authorize_if expr(
                     exists(project.members, user_id == ^actor(:id) and raise_to >= ^arg(:level))
                   )
    end

    policy action([:undo_raise, :master_undo_raise]) do
      authorize_if Master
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

    attribute :trust_rule, :map do
      public? true

      description "Its own rule, the four numbers of `MishkaAutomation.Workflow.TrustRule`, which win over its site's; nil while it goes by the site's."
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

    calculate :evidence, :map, MishkaAutomation.Resources.Calculations.Evidence do
      public? true

      description "What the gate measures since its last level change, in one grouped read (see the moduledoc)."
    end
  end
end
