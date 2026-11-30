# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepRun do
  @moduledoc """
  One attempt of one step of a `MishkaAutomation.Run`, at one visit: its state, outcome, output,
  error, the stable key it ran under (`run:step:visit`) and its times. A later attempt or a loop's
  next visit is a new row. Only the engine writes them; reading follows the run's project role.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    fragments: [MishkaAutomation.Resources.Fragments.RunRecordPolicies]

  postgres do
    table "mishka_automation_step_runs"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "The engine records a piece before it runs; running it again finds the same row."
      accept [:run_id, :step_id, :type, :visit, :attempt, :key, :execution_id]
      upsert? true
      upsert_identity :one_per_execution
      upsert_fields []
    end

    update :settle do
      description "The engine writes how the piece ended."
      accept [:state, :outcome, :output, :error, :finished_at]
    end
  end

  policies do
    bypass [action([:record, :settle]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:record, :settle]) do
      forbid_if always()
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:step_run"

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

    attribute :step_id, :string, allow_nil?: false, public?: true
    attribute :type, :string, allow_nil?: false, public?: true
    attribute :visit, :integer, allow_nil?: false, default: 1, public?: true
    attribute :attempt, :integer, allow_nil?: false, default: 1, public?: true
    attribute :key, :string, allow_nil?: false, public?: true
    attribute :execution_id, :string, allow_nil?: false, public?: true

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :running
      constraints one_of: [:running, :succeeded, :failed, :waiting, :skipped]
    end

    attribute :outcome, :string, public?: true
    attribute :output, :map, public?: true
    attribute :error, :string, public?: true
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
  end

  identities do
    identity :one_per_execution, [:execution_id]
  end
end
