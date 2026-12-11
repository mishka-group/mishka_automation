# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RefusedStreak do
  @moduledoc """
  How many times in a row one connection was refused to one workflow's runs (ADR 0020): one row
  per workflow and connection, written only by the engine
  (`MishkaAutomation.Connection.Skips`).

  `:refused` adds one, in one upsert (`count + 1` in the database, so two runs refused at the same
  moment both count), unless the run refused is the last one it counted (`last_run`): a run's
  retries count once. A call the other side takes again, a passed "Test it", a new secret and a
  change of "Who may use it" delete the connection's rows (`MishkaAutomation.Connection.Skips.cleared/1`).

  Nobody reads it but the engine, on the refusal's own path: a run's start reads only the flag
  its workflow keeps (`MishkaAutomation.Workflow`'s `skipping_connection_id`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "mishka_automation_refused_streaks"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :connection, on_delete: :delete
    end

    custom_indexes do
      index [:connection_id], all_tenants?: true
      index [:workflow_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read, :destroy]

    create :refused do
      description "The engine counts one more refusal of the connection to the workflow's runs."
      upsert? true
      upsert_identity :one
      upsert_fields [:updated_at, :last_run]
      accept [:workflow_id, :connection_id]

      argument :run, :string do
        constraints max_length: 100

        description "The run refused (its id, or a memory run's key): a run counts once, however many times it tries."
      end

      change set_attribute(:last_run, arg(:run))

      change atomic_update(
               :count,
               expr(if last_run == ^arg(:run), do: count, else: count + 1)
             )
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

    attribute :count, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 0
      description "The refusals in a row, since the connection was last taken."
    end

    attribute :last_run, :string do
      public? true
      constraints max_length: 100
      description "The last run counted (its id, or a memory run's key), so its tries count once."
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
    belongs_to :connection, MishkaAutomation.Connection, allow_nil?: false, public?: true
  end

  identities do
    identity :one, [:workflow_id, :connection_id]
  end
end
