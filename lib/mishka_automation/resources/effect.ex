# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Effect do
  @moduledoc """
  The outbox (#140): one effect a step of ours asked for, kept as a row and delivered once. A step
  type that says `repeat: :ours` (Notify people, Send a signal) performs nothing itself: it answers
  its effects (`effects: [%{payload: map}]`), and the engine writes them with the step's settle
  (`MishkaAutomation.StepRun`'s `:settle_with_effects`), in one transaction.

  A plugin after a step (`MishkaAutomation.Engine.Hooks`) asks for one the same way, naming the step
  type that delivers it: `%{kind: "knowledge.save", payload: map}`.

  A row is one of its kind by `key` (the step's stable key, `<run>:<step>:<visit>`, then `:<n>`
  for a step's second effect): a step run again after a crash or a retry writes no second row, so
  its effect is never delivered twice. Each new row gets its `:deliver` job in the same
  transaction, so the job exists exactly when the row does. The job calls the step type's
  `deliver/2` with the payload and marks the row `delivered`; a delivery that fails is tried
  again, and after its last try the row is `failed` with its error. A scheduler looks every minute
  for a row still `pending`, as a net.

  Only the engine writes and reads them (AshOban's private context); a person reads a run's
  effects through its step runs.

  ## Telemetry

    * `[:mishka_cms, :automation_effect, :written]`, `%{count: n}` with `:site_id`, `:run_id`,
      `:step_run_id`, `:kind`: new rows written with a settle.
    * `[:mishka_cms, :automation_effect, :delivered]`, `%{count: 1}` with `:site_id`, `:run_id`,
      `:kind`: a row delivered.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban],
    fragments: [MishkaAutomation.Resources.Fragments.RunRecordPolicies]

  alias MishkaAutomation.Resources.Changes

  @states [:pending, :delivered, :failed]

  postgres do
    table "mishka_automation_effects"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :step_run, on_delete: :delete
    end

    custom_indexes do
      index [:run_id], all_tenants?: true
      index [:step_run_id], all_tenants?: true

      index [:inserted_at],
        name: "mishka_automation_effects_pending_index",
        where: "state = 'pending'",
        all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :deliver do
        action :deliver
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(state == :pending)
        queue(:automation)
        scheduler_cron("* * * * *")
        scheduler_queue(:automation)
        lock_for_update?(false)
        max_attempts(5)
        on_error :fail
        actor_persister(MishkaAutomation.Engine.Actor)

        worker_opts(
          unique: [
            period: :infinity,
            states: [:available, :scheduled, :executing, :retryable],
            keys: [:primary_key]
          ]
        )

        worker_module_name(MishkaAutomation.Engine.Workers.Deliver)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.Deliver)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The `:deliver` trigger's read: every site's effects in one query when no tenant is given (its scheduler), one site's when it is (its worker)."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :write do
      description "The engine writes an effect a step asked for, once by its key."
      accept [:run_id, :step_run_id, :kind, :key, :payload]
    end

    update :deliver do
      description "Its job delivers the effect through its step type's `deliver/2`, then marks it delivered."
      require_atomic? false
      change Changes.DeliverEffect
    end

    update :fail do
      description "Its job failed for good: the effect is marked failed with the error."
      require_atomic? false
      argument :error, :term
      change set_attribute(:state, :failed)
      change Changes.PutError
      change Changes.TellUndelivered
    end
  end

  policies do
    bypass [action([:engine_read, :write, :deliver, :fail]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:engine_read, :write, :deliver, :fail]) do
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

    attribute :kind, :string do
      allow_nil? false
      public? true
      constraints max_length: 120

      description "The key of the step type whose `deliver/2` delivers it: the step's own, or the one a plugin after the step names."
    end

    attribute :key, :string do
      allow_nil? false
      public? true
      constraints max_length: 400
      description "The step's stable key, `:<n>` added for its second effect and after."
    end

    attribute :payload, :map do
      allow_nil? false
      public? true
      default %{}
      description "What its step type's `deliver/2` needs; never a secret."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :pending
      constraints one_of: @states
    end

    attribute :delivered_at, :utc_datetime_usec, public?: true

    attribute :error, :string do
      public? true
      constraints max_length: 2000
      description "Why its last delivery failed."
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

    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true
    belongs_to :step_run, MishkaAutomation.StepRun, allow_nil?: false, public?: true
  end

  identities do
    identity :one_per_key, [:kind, :key]
  end

  @doc "The states an effect may be in."
  @spec states() :: [atom()]
  def states, do: @states
end
