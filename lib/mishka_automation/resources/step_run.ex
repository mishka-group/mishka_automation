# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepRun do
  @moduledoc """
  One attempt of one step of a `MishkaAutomation.Run`, at one visit: its state, outcome, output,
  error, the stable key it ran under (`run:step:visit`) and its times. A later attempt or a loop's
  next visit is a new row. A step run made inside a branch of a group carries its `branch_id`.
  Only the engine writes them; reading follows the run's project role.

  A step that waited (a person's card, a timer) goes on in a new step run of the same attempt when
  it wakes, and the one that waited stays `waiting`: it is the record of what the step did up to
  its wait. The state of the step is its newest step run's (`MishkaAutomationWeb.Run.Page.lane/1`).

  Each keeps the kind of step it was and its risk class (`risk_kind`, `risk_class`,
  `MishkaAutomation.Trust.Gate`), as its step and step type said when it ran, so Trust counts the
  calls of each kind from them, and what the level gate did before it (`level_gate`), and the
  blocklist rule that refused it (`blocked_by`). The step run of a "Use a CMS tool" step keeps the
  tool it calls (`tool`), so a tool's page counts its calls in one read
  (`MishkaAutomation.Tools.Use`); each one made or changed is published on its site's
  `tool_called` topic (`MishkaAutomation.Topics.tool_calls/1`).

  ## The gate

  The step run of a `fan_out` or `for_each` step is its group's gate (ADR 0005): it keeps how many
  branches it opened (`branches_total`), how many must succeed (`branches_needed`, the join's
  `count`), how many may run at once (`window`), what a failure does (`on_failure`), the counts so
  far (`branches_ok`, of them `branches_refused` a person said no to, and `branches_failed`), and how and when it closed (`closed_as`, `closed_at`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [
      MishkaAutomation.Resources.Fragments.RunRecordPolicies,
      MishkaAutomation.Resources.Fragments.SiteFilter,
      MishkaAutomation.Resources.Fragments.StepRunAdmin,
      MishkaAutomation.Resources.Fragments.StepRunSpend,
      # Track B
      MishkaAutomation.Resources.Fragments.StepRunKept
    ]

  alias MishkaAutomation.Engine.Signals
  alias MishkaAutomation.Resources.Changes

  # A piece's write goes through while its run goes, its branch still runs and nobody stopped the
  # step itself: the database decides it with the write (`MishkaAutomation.Engine.Walk.settle/3`).
  import Ash.Expr, only: [expr: 1]

  @still_going expr(
                 state not in [:cancelled, :skipped] and
                   exists(run, state in [:queued, :running, :waiting]) and
                   (is_nil(branch_id) or exists(branch, state == :running))
               )

  postgres do
    table "mishka_automation_step_runs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :branch, on_delete: :delete
    end

    custom_indexes do
      index [:run_id], all_tenants?: true
      index [:branch_id], all_tenants?: true

      # the open groups of a run that waits (`MishkaAutomation.Run`'s `left_waiting`)
      index [:run_id],
        name: "mishka_automation_step_runs_open_gate_index",
        where: "join_step_id IS NOT NULL AND closed_at IS NULL",
        all_tenants?: true

      index [:tool, :inserted_at],
        name: "mishka_automation_step_runs_tool_index",
        where: "tool IS NOT NULL"

      index [:inserted_at],
        name: "mishka_automation_step_runs_running_index",
        where: "state = 'running'"

      index [:site_id, :inserted_at],
        name: "mishka_automation_step_runs_level_gate_index",
        where: "level_gate IS NOT NULL"

      index [:site_id, :blocked_by, :inserted_at],
        name: "mishka_automation_step_runs_blocked_by_index",
        where: "blocked_by IS NOT NULL"
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "The engine records a piece before it runs; running it again finds the same row, and one that waited for its card works again. One whose run or branch ended a moment before is written `cancelled`, and never runs."

      accept [
        :run_id,
        :branch_id,
        :step_id,
        :type,
        :visit,
        :attempt,
        :key,
        :execution_id,
        :lane,
        :input,
        :risk_kind,
        :risk_class,
        :level_gate,
        :blocked_by,
        :touched,
        :tool
      ]

      change Changes.RunningWhileGoing
      upsert? true
      upsert_identity :one_per_execution
      upsert_fields []
    end

    create :open_gate do
      description "The engine opens a fan-out's or for-each's gate: its own step run, which counts its branches."

      accept [
        :run_id,
        :branch_id,
        :step_id,
        :type,
        :visit,
        :key,
        :execution_id,
        :join_step_id,
        :branches_total,
        :branches_needed,
        :branches_ok,
        :window,
        :join,
        :on_failure,
        :rule_options,
        :deadline_at
      ]

      change Changes.StillGoing
      change set_attribute(:state, :waiting)
      upsert? true
      upsert_identity :one_per_execution
      upsert_fields []
    end

    read :gate do
      description "One gate by its id; a branch's end reads it with a row lock (`Changes.LockGate`)."
      argument :id, :uuid, allow_nil?: false
      get? true
      filter expr(id == ^arg(:id))
    end

    read :open_gates_of_run do
      description "A run's gates still open: the ones `:run_cancelled` closes as cancelled."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id) and not is_nil(join_step_id) and is_nil(closed_at))
      pagination keyset?: true, required?: false
    end

    read :gate_at do
      description "A run's gate of one fan-out step at one visit: the round a retried group keeps what succeeded of."
      argument :run_id, :uuid, allow_nil?: false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false

      filter expr(
               run_id == ^arg(:run_id) and step_id == ^arg(:step_id) and visit == ^arg(:visit) and
                 not is_nil(join_step_id)
             )
    end

    read :open_gates_under do
      description "The open gates of a closing gate's branches: groups inside the group, cancelled after commit."
      argument :gate_id, :uuid, allow_nil?: false

      filter expr(
               branch.gate_id == ^arg(:gate_id) and not is_nil(join_step_id) and is_nil(closed_at)
             )

      pagination keyset?: true, required?: false
    end

    read :of_run do
      description "A run's step runs: the execution ids whose Jido.Durable records are deleted once it ended."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
    end

    read :every_site do
      description "Every site's step runs at once, for what a master on All sites counts (the Trust page)."
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
    end

    read :open_in_gate do
      description "The step runs still running, or waiting at their branch's current step, in a gate's branches that have not ended: the ones `:gate_closed` skips. A card's step that woke and went on keeps its waiting row."
      argument :gate_id, :uuid, allow_nil?: false

      filter expr(
               branch.gate_id == ^arg(:gate_id) and
                 branch.state not in [:succeeded, :failed] and
                 (state == :running or
                    (state == :waiting and branch.current_step_id == step_id))
             )
    end

    read :at_work_of_run do
      description "The step a run's own cursor works on, the one `:run_cancelled` stops; those of its branches are skipped with their gate."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id) and state == :running and is_nil(branch_id))
    end

    update :count_branch do
      description "A branch ended (`:branch_ended`, inline, under the gate's lock): two atomic adds, then the gate's rule."
      require_atomic? false
      argument :ok, :integer, allow_nil?: false
      argument :refused, :integer, allow_nil?: false, default: 0
      argument :failed, :integer, allow_nil?: false
      change atomic_update(:branches_ok, expr(branches_ok + ^arg(:ok)))
      change atomic_update(:branches_refused, expr(branches_refused + ^arg(:refused)))
      change atomic_update(:branches_failed, expr(branches_failed + ^arg(:failed)))
      emit Signals, :slot_freed, dynamic?: true
      change Changes.CloseGate
    end

    update :close_gate do
      description "The gate's rule is met, or its run was cancelled: its open branches are skipped and, unless cancelled, its run wakes at the join."
      require_atomic? false

      argument :closed_as, :atom,
        allow_nil?: false,
        constraints: [one_of: [:succeeded, :failed, :cancelled]]

      argument :closed_reason, :atom,
        allow_nil?: false,
        constraints: [one_of: [:rule, :timed_out, :cancelled]]

      change filter(expr(is_nil(closed_at)))
      change set_attribute(:closed_as, arg(:closed_as))
      change set_attribute(:closed_reason, arg(:closed_reason))
      change set_attribute(:state, arg(:closed_as))
      change set_attribute(:closed_at, &DateTime.utc_now/0)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      emit Signals, :gate_closed, fields: [gate_id: :id, closed_as: :closed_as]
      emit Signals, :wait_ended, dynamic?: true
      emit Signals, :inner_gate_closed, dynamic?: true
      change Changes.WakeJoin
    end

    update :cancel_gate do
      description "Its run was cancelled (`:run_cancelled`, after commit): the gate closes as cancelled, which skips its branches and wakes nothing."
      require_atomic? false
      change filter(expr(is_nil(closed_at)))
      change set_attribute(:closed_as, :cancelled)
      change set_attribute(:closed_reason, :cancelled)
      change set_attribute(:state, :cancelled)
      change set_attribute(:closed_at, &DateTime.utc_now/0)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      emit Signals, :gate_closed, fields: [gate_id: :id, closed_as: :closed_as]
      change Changes.WakeJoin
    end

    update :skip do
      description "Its branch's gate closed while it ran or waited (`:gate_closed`). One that worked when the gate was stopped is `cancelled`, as a stopped run's own step is."
      argument :closed_as, :atom

      change atomic_update(
               :state,
               expr(
                 if state == :running and ^arg(:closed_as) == :cancelled,
                   do: :cancelled,
                   else: :skipped
               )
             )

      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :stop do
      description "Its run was stopped while it worked (`:run_cancelled`)."
      change set_attribute(:state, :cancelled)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end

    update :late do
      description "What it brought back after its run or its branch had ended: kept to be read, and followed by nothing."
      accept [:outcome, :output, :error, :receipt_id]

      argument :state, :atom,
        allow_nil?: false,
        constraints: [one_of: [:cancelled, :skipped]]

      argument :ran_ms, :integer, allow_nil?: false, default: 0, constraints: [min: 0]

      change atomic_update(
               :state,
               expr(
                 cond do
                   state != :running -> state
                   exists(run, state == :cancelled) -> :cancelled
                   true -> ^arg(:state)
                 end
               )
             )

      change atomic_update(:finished_at, expr(finished_at || now()))
      change atomic_update(:run_ms, expr(run_ms + ^arg(:ran_ms)))
    end

    update :say_made do
      description "What a step of ours made is known only after it ended (an email its provider took): the `made` line of the same recipient (`of`) is written again, and nothing else of its output, so two answers at once keep each other's line."
      argument :line, :map, allow_nil?: false

      change atomic_update(
               :output,
               expr(
                 fragment(
                   "jsonb_set(?, '{made}', COALESCE((SELECT jsonb_agg(CASE WHEN l.line->'of' = ?::jsonb->'of' THEN ? ELSE l.line END ORDER BY l.at) FROM jsonb_array_elements(?->'made') WITH ORDINALITY AS l(line, at)), '[]'::jsonb))",
                   output,
                   ^arg(:line),
                   ^arg(:line),
                   output
                 )
               ),
               cast_atomic?: false
             )
    end

    update :hold do
      description "The checks of the step did not pass, so it does not go on by itself: what they found is kept on the piece they read (`MishkaAutomation.Engine.StepChecks`)."
      accept [:held]
    end

    update :slice do
      description "A checkpointing step did a part of its work: its checkpoint, its calls and its time so far."
      require_atomic? false
      argument :checkpoint, :map
      argument :ran_ms, :integer, allow_nil?: false
      accept [:plugin_settings]
      change filter(@still_going)
      change set_attribute(:checkpoint, arg(:checkpoint))
      change atomic_update(:slices, expr(slices + 1))
      change atomic_update(:run_ms, expr(run_ms + ^arg(:ran_ms)))
    end

    update :called do
      description "A step that must not repeat is about to do its work in the piece `piece`: no row is written when it was before, so the caller knows that its work may be done (`MishkaAutomation.Engine.Step`)."
      argument :piece, :string, allow_nil?: false
      change filter(expr(is_nil(called_piece) or called_piece != ^arg(:piece)))
      change set_attribute(:called_piece, arg(:piece))
    end

    update :settle do
      description "The engine writes how the piece ended, and adds the time its last call ran; refused once its run or its branch ended."

      accept [
        :state,
        :outcome,
        :output,
        :error,
        :final,
        :call_stopped_by,
        :finished_at,
        :recorded,
        :level_gate,
        :blocked_by,
        :receipt_id,
        :touched
      ]

      argument :ran_ms, :integer, allow_nil?: false, default: 0, constraints: [min: 0]
      change filter(@still_going)
      change atomic_update(:run_ms, expr(run_ms + ^arg(:ran_ms)))
    end

    update :settle_with_effects do
      description "As `:settle`, for a step that answered effects of ours: they are written once by key, each with its delivery job, in the same transaction (`MishkaAutomation.Effect`)."
      require_atomic? false

      accept [
        :state,
        :outcome,
        :output,
        :error,
        :final,
        :call_stopped_by,
        :finished_at,
        :recorded,
        :level_gate,
        :blocked_by,
        :receipt_id,
        :touched
      ]

      argument :ran_ms, :integer, allow_nil?: false, default: 0, constraints: [min: 0]
      argument :effects, {:array, :map}, allow_nil?: false, default: []
      change filter(@still_going)
      change atomic_update(:run_ms, expr(run_ms + ^arg(:ran_ms)))
      change Changes.WriteEffects
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [
      action([
        :record,
        :open_gate,
        :slice,
        :settle,
        :settle_with_effects,
        :late,
        :say_made,
        :hold,
        :close_gate
      ]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    bypass action(:master_of_step_type) do
      forbid_unless actor_attribute_equals(:site_id, nil)

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:library",
                      "admin:dashboard:automation:workflow"
                    ]}
    end

    bypass action(:of_step_type) do
      forbid_unless expr(site_id == ^actor(:site_id))

      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:library",
                      "admin:dashboard:automation:workflow"
                    ]}
    end

    bypass [action_type(:read), signal_in(Signals, :branch_ended)] do
      authorize_if always()
    end

    bypass [action(:count_branch), signal_in(Signals, :branch_ended)] do
      authorize_if always()
    end

    bypass [
      action([:open_gates_of_run, :cancel_gate, :at_work_of_run, :stop]),
      signal_in(Signals, :run_cancelled)
    ] do
      authorize_if always()
    end

    bypass [action([:open_gates_under, :cancel_gate]), signal_in(Signals, :gate_closed)] do
      authorize_if always()
    end

    bypass [action([:open_in_gate, :skip]), signal_in(Signals, :gate_closed)] do
      authorize_if always()
    end

    policy action(:every_site) do
      authorize_if actor_attribute_equals(:site_id, nil)
    end

    policy action([
             :gate,
             :open_in_gate,
             :record,
             :open_gate,
             :slice,
             :settle,
             :settle_with_effects,
             :late,
             :say_made,
             :hold,
             :called,
             :at_work_of_run,
             :stop,
             :count_branch,
             :close_gate,
             :cancel_gate,
             :open_gates_of_run,
             :open_gates_under,
             :skip
           ]) do
      forbid_if always()
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:step_run"

    publish_all :create, [:run_id]
    publish_all :update, [:run_id]
    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]

    publish_all :create, [:site_id, "tool_called"], filter: &MishkaAutomation.Tools.Use.call?/1

    publish_all :update, [:site_id, "tool_called"], filter: &MishkaAutomation.Tools.Use.call?/1
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :input, :map do
      public? true

      description "What the attempt received: its settings, the step before's output, the run's input and the answer it woke with; a value under a secret-like name is kept as `\"[hidden]\"` (`MishkaAutomation.Engine.Lines.received/1`)."
    end

    attribute :touched, {:array, :map} do
      allow_nil? false
      default []
      public? true

      description "The marks of words from outside the site in what it read and in its answer, each with its door, its writer and the step that brought it (`MishkaAutomation.Guard.Words`)."
    end

    attribute :recorded, :boolean do
      allow_nil? false
      default false
      public? true

      description "A sandbox run only wrote down what the step would have done (`MishkaAutomation.Engine.Sandbox`)."
    end

    attribute :step_id, :string, allow_nil?: false, public?: true
    attribute :type, :string, allow_nil?: false, public?: true
    attribute :visit, :integer, allow_nil?: false, default: 1, public?: true
    attribute :attempt, :integer, allow_nil?: false, default: 1, public?: true
    attribute :key, :string, allow_nil?: false, public?: true
    attribute :execution_id, :string, allow_nil?: false, public?: true

    attribute :lane, :atom do
      allow_nil? false
      public? true
      default :work
      constraints one_of: [:work, :call]

      description "The lane it runs in (MishkaAutomation.Engine.Lane), which says what limit of its site counts it."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :succeeded, :failed, :waiting, :skipped, :cancelled, :kept]
    end

    attribute :outcome, :string, public?: true
    attribute :output, :map, public?: true
    attribute :error, :string, public?: true

    attribute :final, :boolean do
      public? true

      description "A failed step's: whether the same try would only fail again, as the step itself said (its question was empty, its provider turned the request down), so nothing was tried again. An eval counts such a step as failed work, and any other whose model never answered as no result. Nil for a step that did not fail."
    end

    attribute :call_stopped_by, :map do
      description "What stopped a failed step's model call before it was sent (`t:MishkaAutomation.Spend.Gate.call_stopped_by/0`): the budget or the provider's cap, or a limit of its own run. Nil for a step that was not stopped so."
    end

    attribute :finished_at, :utc_datetime_usec, public?: true

    attribute :join_step_id, :string, public?: true, description: "A gate's: its join step."
    attribute :branches_total, :integer, allow_nil?: false, default: 0, public?: true
    attribute :branches_needed, :integer, allow_nil?: false, default: 0, public?: true
    attribute :branches_ok, :integer, allow_nil?: false, default: 0, public?: true
    attribute :branches_failed, :integer, allow_nil?: false, default: 0, public?: true

    attribute :branches_refused, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      description: "Of `branches_ok`, the ones a person refused (`MishkaAutomation.JoinRule`)."

    attribute :window, :integer, allow_nil?: false, default: 0, public?: true

    attribute :join, :string do
      allow_nil? false
      default "all"
      public? true
      description "A gate's: the key of its join rule (`MishkaAutomation.JoinRule`)."
    end

    attribute :on_failure, :string do
      allow_nil? false
      default "fail"
      public? true
      description "A gate's: the key of its failure rule (`MishkaAutomation.FailureRule`)."
    end

    attribute :rule_options, :map do
      allow_nil? false
      default %{}
      public? true
      description "A gate's: its join and failure rules' own options."
    end

    attribute :deadline_at, :utc_datetime_usec,
      public?: true,
      description: "A gate's: when its group's time limit passes; nil for none."

    attribute :closed_reason, :atom,
      public?: true,
      constraints: [one_of: [:rule, :timed_out, :cancelled]]

    attribute :slices, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      description: "How many checkpointed calls the step made so far."

    attribute :checkpoint, :map,
      public?: true,
      description: "The state a checkpointing step handed back, for its next call."

    attribute :called_piece, :string,
      description:
        "The piece in which a step that must not repeat last began its work; nil for every other step."

    attribute :plugin_settings, :string do
      sensitive? true

      description "What the plugins before the step set it to, for its next calls, sealed (`MishkaAutomation.Engine.PluginSettings`); nil when none changed it. Never public."
    end

    attribute :run_ms, :integer,
      allow_nil?: false,
      default: 0,
      public?: true,
      description: "The time the step ran, over all its slices."

    attribute :closed_as, :atom,
      public?: true,
      constraints: [one_of: [:succeeded, :failed, :cancelled]]

    attribute :closed_at, :utc_datetime_usec, public?: true

    attribute :risk_kind, :string do
      public? true
      constraints max_length: 20

      description "The kind of step it was (`MishkaAutomation.Trust.Gate.kind/1`: read, undo, outside, permanent); nil for a step that only steers the run."
    end

    attribute :risk_class, :string do
      public? true
      constraints max_length: 80
      description "The key of its risk class (`MishkaAutomation.RiskClass`), or nil."
    end

    attribute :level_gate, :atom do
      public? true
      constraints one_of: [:alone, :covered, :asked, :refused, :blocked]

      description "What the level gate did before it (`MishkaAutomation.Trust.Gate`): ran it alone, found it covered by an approval, asked a person first, a person refused it, or the site's blocklist refused it; nil when it had nothing to say."
    end

    attribute :tool, :string do
      public? true
      constraints max_length: 160

      description "The Library tool a \"Use a CMS tool\" step calls (`MishkaAutomation.Tools.Use`), nil for any other step: a tool's numbers and calls are read by it."
    end

    attribute :blocked_by, :string do
      public? true
      constraints max_length: 120

      description "The pattern of the site's `MishkaAutomation.BlockRule` that refused it, when one did."
    end

    attribute :receipt_id, :string do
      public? true
      constraints max_length: 64

      description "The receipt the CMS kept of the tool the step called (`MishkaAutomation.Receipt`), nil when it kept none."
    end

    attribute :held, :string do
      public? true
      constraints max_length: 500

      description "What its checks found when they kept it from going on: it was asked to fix that, or a person decides. nil for a piece that went on."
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

    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true
    belongs_to :branch, MishkaAutomation.Branch, public?: true
    has_many :branches, MishkaAutomation.Branch, destination_attribute: :gate_id, public?: true
  end

  signals_in do
    from Signals do
      on :branch_ended, :count_branch, get_by: [id: :gate_id], inputs: [:ok, :refused, :failed]

      on :gate_closed, :skip,
        read_action: :open_in_gate,
        args: [:gate_id],
        inputs: [:closed_as]

      on :gate_closed, :cancel_inner_gates,
        action: :cancel_gate,
        read_action: :open_gates_under,
        args: [:gate_id],
        delivery: {AshOban.Signals, queue: :automation}

      on :run_cancelled, :stop, read_action: :at_work_of_run, args: [:run_id]

      on :run_cancelled, :cancel_gate,
        read_action: :open_gates_of_run,
        args: [:run_id],
        delivery: {AshOban.Signals, queue: :automation}
    end
  end

  calculations do
    calculate :workflow_name, :string, expr(run.workflow.name) do
      public? true
      description "The name of the workflow whose run made it, read in its own query."
    end

    calculate :workflow_id, :uuid, expr(run.workflow_id) do
      public? true
      description "The workflow whose run made it."
    end

    calculate :run_number, :integer, expr(run.number) do
      public? true
      description "The number of its run, in its site."
    end

    calculate :step_name,
              :string,
              expr(
                fragment(
                  "(SELECT s ->> 'name' FROM jsonb_array_elements(COALESCE(?, ?) -> 'steps') AS s WHERE s ->> 'id' = ? LIMIT 1)",
                  run.definition,
                  run.version.definition,
                  step_id
                )
              ) do
      description "The name of its step, from the definition its run follows, nil for one with no name."
    end

    calculate :acts_as_id, :uuid, expr(run.started_by_id) do
      description "The person its run acts as, a master too, nil for a run nobody started."
    end

    calculate :acts_as_email, :string, expr(run.started_by.email) do
      public? true

      description "The address of the person of the site its run acts as, nil for a master and for a run nobody started."
    end

    calculate :acts_as_name, :string, expr(run.started_by.name) do
      description "The name of the account of the site its run acts as, nil when it has none, for a master and for a run nobody started."
    end

    calculate :started_by_kind, :atom, expr(run.started_by_kind) do
      public? true
      description "What started its run: a person, a schedule, an event..."
    end

    calculate :asked?,
              :boolean,
              expr(
                (state == :waiting and
                   not exists(
                     run.waits,
                     purpose == :needs and state == :open and step_id == parent(step_id) and
                       visit == parent(visit)
                   )) or level_gate == :asked or outcome == "rejected" or
                  exists(
                    run.waits,
                    kind == :decision and step_id == parent(step_id) and visit == parent(visit)
                  )
              ) do
      public? true

      description "Whether a person was asked before it ran: a card of its own, or the level gate's."
    end

    calculate :let_on?,
              :boolean,
              expr(
                not is_nil(held) and
                  exists(
                    run.waits,
                    purpose == :review and answer_kind == :approved and
                      step_id == parent(step_id) and visit == parent(visit) and
                      (branch_id == parent(branch_id) or
                         (is_nil(branch_id) and is_nil(parent(branch_id))))
                  )
              ) do
      public? true
      description "Whether a person let it go on after its checks held it."
    end

    calculate :superseded?,
              :boolean,
              expr(
                exists(
                  run.step_runs,
                  key == parent(key) and execution_id != parent(execution_id) and
                    inserted_at > parent(inserted_at)
                )
              ) do
      public? true

      description "Whether a later row of the same piece followed it: the call it waited or failed before went on there, so one call is counted once."
    end
  end

  aggregates do
    sum :branch_steps, :branches, :steps_done do
      default 0
      multitenancy :bypass
      authorize? false
      description "How many steps the branches of this gate ran, for its join."
    end

    list :branch_touched, :branches, :touched do
      filter expr(not is_nil(touched))
      sort index: :asc
      default []
      multitenancy :bypass
      authorize? false

      description "The marks of words from outside its branches read, for its join (`MishkaAutomation.Guard.Words`), read with it."
    end

    list :branch_ends, :branches, :ended_on do
      filter expr(not is_nil(ended_on))
      sort index: :asc
      default []
      multitenancy :bypass
      authorize? false

      description "What its branches ended on that nothing follows, in their order (`MishkaAutomation.Engine.EndedOn`), read with it."
    end
  end

  identities do
    identity :one_per_execution, [:execution_id]
  end
end
