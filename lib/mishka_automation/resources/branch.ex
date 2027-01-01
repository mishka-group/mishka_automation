# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Branch do
  @moduledoc """
  One branch of a group that runs side by side (ADR 0005): one step of a "together" group, or one
  item of a "for each" group, with its own cursor (`current_step_id`, `data`, `steps_done`) and
  the gate it reports to (`gate_id`, the fan-out's or for-each's `MishkaAutomation.StepRun`). A
  step run made inside it carries its `branch_id`. Its outcome stays here (`output`, `error`):
  the join's output on the run is a reference to its gate, resolved to the merged list when a
  later step reads it.

  ## States

  `pending` (made, waiting for a free slot of its gate's window), `ready` (its job may run),
  `running`, `waiting` (for a timer, a person or a retry's backoff, in a `MishkaAutomation.Wait`),
  `succeeded`, `failed`, `skipped` (its gate closed first). Every move is its own guarded action.

  Only the engine makes and moves branches (AshOban's private context); reading follows the
  run's project role (`MishkaAutomation.Resources.Fragments.RunRecordPolicies`). Every change is
  broadcast on `automation:branch:<run_id>` for the One run page.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban],
    fragments: [MishkaAutomation.Resources.Fragments.RunRecordPolicies]

  alias MishkaAutomation.Engine.Signals
  alias MishkaAutomation.Resources.Changes

  @open [:pending, :ready, :running, :waiting]

  postgres do
    table "mishka_automation_branches"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :gate, on_delete: :delete
      reference :parent, on_delete: :delete
    end

    custom_indexes do
      index [:gate_id], all_tenants?: true
      index [:parent_id], where: "parent_id IS NOT NULL", all_tenants?: true
      index [:gate_id, :state]
      index [:run_id], all_tenants?: true

      index [:id],
        name: "mishka_automation_branches_live_id_index",
        where: "state IN ('ready', 'running')",
        all_tenants?: true

      index [:id],
        name: "mishka_automation_branches_waiting_id_index",
        where: "state = 'waiting'",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :advance do
        action :advance
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state in [:ready, :running])
        queue(:automation_branches)
        scheduler_queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(5)
        backoff(:exponential)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_opts(unique: MishkaAutomation.Resources.Changes.EnqueueAdvance.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.Branch)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.Branch)
      end

      # as `MishkaAutomation.Run`'s: a branch something else than the engine left behind
      trigger :left_waiting do
        action :left_waiting
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(left_waiting)
        queue(:automation)
        scheduler_cron("*/5 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        timeout &MishkaAutomation.Engine.Limits.job_timeout/1
        actor_persister(MishkaAutomation.Engine.Actor)
        worker_opts(unique: MishkaAutomation.Resources.Changes.EnqueueAdvance.one_job())
        worker_module_name(MishkaAutomation.Engine.Workers.BranchLeftWaiting)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.BranchLeftWaiting)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The engine's read of branches: every site's when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    read :of_gate do
      description "A gate's branches in fan-out order: what its join merges."
      argument :gate_id, :uuid, allow_nil?: false
      filter expr(gate_id == ^arg(:gate_id))
      prepare build(sort: [index: :asc])
    end

    read :open_of_gate do
      description "A gate's branches that have not ended."
      argument :gate_id, :uuid, allow_nil?: false
      filter expr(gate_id == ^arg(:gate_id) and state in ^@open)
    end

    read :of_run do
      description "A run's branches, of every gate: what `limits.max_branches` counts."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
    end

    read :waiting_one do
      description "One branch while it waits: the one a gate it opened wakes at its join."
      argument :branch_id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:branch_id) and state == :waiting)
      pagination keyset?: true, required?: false
    end

    read :next_pending do
      description "The first branch of a gate still waiting for a slot: the one `:slot_freed` starts."
      argument :gate_id, :uuid, allow_nil?: false
      filter expr(gate_id == ^arg(:gate_id) and state == :pending)
      prepare build(sort: [index: :asc], limit: 1)
      pagination keyset?: true, required?: false
    end

    read :first_failed do
      description "A gate's first failed branch: the one a failed join names."
      argument :gate_id, :uuid, allow_nil?: false
      filter expr(gate_id == ^arg(:gate_id) and state == :failed)
      prepare build(sort: [index: :asc], limit: 1)
    end

    read :live do
      description "The checkpoint before each step: the branch still runs and its run has not ended."
      argument :id, :uuid, allow_nil?: false

      filter expr(
               id == ^arg(:id) and state == :running and
                 run.state in [:queued, :running, :waiting]
             )
    end

    create :open do
      description "The engine opens a gate's branches; opening them again adds nothing."

      accept [
        :run_id,
        :gate_id,
        :parent_id,
        :depth,
        :deadline_at,
        :index,
        :key,
        :scope,
        :item,
        :current_step_id,
        :state,
        :output,
        :data,
        :steps_done,
        :chunk
      ]

      upsert? true
      upsert_identity :one_per_index
      upsert_fields []
    end

    update :advance do
      description "The branch's job: walks its cursor (`MishkaAutomation.Engine.Branches.advance/2`); every move it makes is its own guarded action."
      require_atomic? false
      transaction? false
      change Changes.AdvanceBranch
    end

    update :start do
      description "Its job starts: ready (or running, a job run again) becomes running."
      change filter(expr(state in [:ready, :running]))
      change set_attribute(:state, :running)
      change set_attribute(:started_at, &DateTime.utc_now/0)
    end

    update :progress do
      description "Where its cursor is, after a step."
      accept [:data, :current_step_id, :steps_done]
      change filter(expr(state == :running))
    end

    update :park do
      description "Its cursor waits for a timer, a person or a retry's backoff."
      accept [:data, :current_step_id, :steps_done]
      change filter(expr(state == :running))
      change set_attribute(:state, :waiting)
    end

    update :finish do
      description "The branch ended: it locks its gate first, ends only from ready or running, and its gate counts it in this transaction."
      require_atomic? false
      accept [:state, :output, :error, :refused, :data, :current_step_id, :steps_done]
      validate attribute_in(:state, [:succeeded, :failed])
      change Changes.LockGate
      change filter(expr(state in [:ready, :running]))
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      emit Signals, :branch_ended, dynamic?: true
      change Changes.EmitBranchEnded
    end

    update :wake do
      description "A wait of the branch ended (`:branch_wait_ended`): it goes on, with the answer for its step."
      require_atomic? false
      argument :step_id, :string, allow_nil?: false
      argument :visit, :integer, allow_nil?: false
      argument :payload, :map
      validate attribute_equals(:state, :waiting)
      change filter(expr(state == :waiting))
      change set_attribute(:state, :ready)
      change Changes.PutResume
      change {Changes.EnqueueBranch, successor: true}
    end

    update :left_waiting do
      description "It waits and nothing it could wait for is open (`left_waiting`): it fails, and its gate counts it in this transaction."
      require_atomic? false
      change Changes.LockGate
      change filter(expr(left_waiting))
      change set_attribute(:state, :failed)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
      change Changes.LeftWaiting
      emit Signals, :branch_ended, dynamic?: true
      change Changes.EmitBranchEnded
    end

    update :release do
      description "A slot of its gate's window is free (`:slot_freed`): the branch may start."
      require_atomic? false
      change filter(expr(state == :pending))
      change set_attribute(:state, :ready)
      change Changes.EnqueueBranch
    end

    update :skip do
      description "Its gate closed before it ended (`:gate_closed`)."
      change set_attribute(:state, :skipped)
      change set_attribute(:finished_at, &DateTime.utc_now/0)
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    bypass [
      action([:open, :advance, :start, :progress, :park, :finish, :left_waiting]),
      AshOban.Checks.AshObanInteraction
    ] do
      authorize_if always()
    end

    bypass [action([:open_of_gate, :skip]), signal_in(Signals, :gate_closed)] do
      authorize_if always()
    end

    bypass [action_type(:read), signal_in(Signals, :branch_wait_ended)] do
      authorize_if always()
    end

    bypass [action(:wake), signal_in(Signals, :branch_wait_ended)] do
      authorize_if always()
    end

    bypass [action([:waiting_one, :wake]), signal_in(Signals, :inner_gate_closed)] do
      authorize_if always()
    end

    bypass [action([:next_pending, :release]), signal_in(Signals, :slot_freed)] do
      authorize_if always()
    end

    policy action([
             :engine_read,
             :live,
             :waiting_one,
             :open_of_gate,
             :next_pending,
             :open,
             :advance,
             :start,
             :progress,
             :park,
             :finish,
             :left_waiting,
             :release,
             :wake,
             :skip
           ]) do
      forbid_if always()
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:branch"

    publish_all :create, [:run_id]
    publish_all :update, [:run_id]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :index, :integer,
      allow_nil?: false,
      public?: true,
      description: "Its place in the fan-out, from 0."

    attribute :key, :string do
      allow_nil? false
      public? true
      description "The step it runs (together), or its item's index as text (for each)."
    end

    attribute :scope, :string do
      allow_nil? false
      public? true
      description "What its pieces' ids and stable keys start with: `<run>:g<gate visit>:<key>`."
    end

    attribute :item, :map,
      public?: true,
      description: "`%{\"value\" => item}` for an item of a for-each."

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :ready
      constraints one_of: [:pending, :ready, :running, :waiting, :succeeded, :failed, :skipped]
    end

    attribute :current_step_id, :string, allow_nil?: false, public?: true

    attribute :data, :map,
      allow_nil?: false,
      default: %{},
      public?: true,
      description: "What its own steps answered: `steps.<id>.outcome` and `.output`."

    attribute :steps_done, :integer, allow_nil?: false, default: 0, public?: true
    attribute :output, :map, public?: true
    attribute :error, :string, public?: true

    attribute :refused, :boolean do
      allow_nil? false
      default false
      public? true

      description "It ended because a person said no (a rejected or ended card with no pipe for that answer)."
    end

    attribute :chunk, :boolean do
      allow_nil? false
      default false
      public? true

      description ~s(A chunk of a for-each's items, `item: %{"values" => …, "from" => …}`, run in the chunk lane.)
    end

    attribute :depth, :integer do
      allow_nil? false
      default 1
      public? true
      description "How many gates it sits under: 1 for a branch of a run's own gate."
    end

    attribute :deadline_at, :utc_datetime_usec,
      public?: true,
      description: "The nearest time limit of its gate and every gate above; nil for none."

    attribute :started_at, :utc_datetime_usec, public?: true
    attribute :finished_at, :utc_datetime_usec, public?: true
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
    belongs_to :gate, MishkaAutomation.StepRun, allow_nil?: false, public?: true

    belongs_to :parent, MishkaAutomation.Branch,
      public?: true,
      description: "The branch whose own gate this one sits under; nil under the run's gate."
  end

  signals_in do
    from Signals do
      on :gate_closed, :skip, read_action: :open_of_gate, args: [:gate_id]
      on :slot_freed, :release, read_action: :next_pending, args: [:gate_id]

      on :inner_gate_closed, :wake_at_join,
        action: :wake,
        read_action: :waiting_one,
        args: [:branch_id],
        inputs: [:step_id, :visit, :payload]

      on :branch_wait_ended, :wake,
        get_by: [id: :branch_id],
        inputs: [:step_id, :visit, :payload]
    end
  end

  calculations do
    calculate :left_waiting,
              :boolean,
              expr(
                state == :waiting and
                  not exists(MishkaAutomation.Wait, branch_id == parent(id) and state == :open) and
                  not exists(
                    MishkaAutomation.StepRun,
                    branch_id == parent(id) and not is_nil(join_step_id) and is_nil(closed_at)
                  )
              ) do
      public? false

      description "Whether it waits while nothing it could wait for is open: no wait and no group inside it."
    end

    calculate :touched, :map, expr(data["branch_touched"]) do
      description "The marks of words from outside its steps read (`MishkaAutomation.Guard.Words.of_branch/2`)."
    end

    calculate :ended_on, :map, expr(data["branch_ended_on"]) do
      description "What of it ended on an outcome nothing follows (`MishkaAutomation.Engine.EndedOn`)."
    end
  end

  identities do
    identity :one_per_index, [:gate_id, :index]
  end
end
