# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingLine do
  @moduledoc """
  One line of the log of a coding task (`MishkaAutomation.CodingTask`, #40): what its agent did, or
  what the site did with it. `number` counts them within the task, with no gap. A line is written
  by an action of the task (`MishkaAutomation.Coding.Tasks.Log`), never changed, and goes with its
  task.

  Each is announced on `MishkaAutomation.Topics.coding/1` as `"line"`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaAutomation.CodingMachine
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @tags [:turn, :git, :server, :proof, :review, :ready, :stopped, :done]

  postgres do
    table "mishka_automation_coding_lines"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :task, on_delete: :delete
    end

    custom_indexes do
      index [:task_id], all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The lines of the coding tasks of one site."
      primary? true
      pagination offset?: true, keyset?: true, required?: false, countable: true
    end

    create :write do
      description "Writes the next line of a task's log."
      primary? true
      accept [:task_id, :number, :turn, :tag, :text]
    end
  end

  policies do
    policy action(:write) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: CodingMachine.readers()}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    publish_all :create, [[nil, :site_id], "agents"], event: "line"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :number, :integer, allow_nil?: false, public?: true

    attribute :turn, :integer do
      allow_nil? false
      public? true
      default 0
      description "The turn of the agent it belongs to, as its machine says."
    end

    attribute :tag, :atom do
      allow_nil? false
      public? true
      default :turn
      constraints one_of: @tags
      description "Who or what it speaks of."
    end

    attribute :text, :string, allow_nil?: false, public?: true, constraints: [max_length: 2000]
    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :task, MishkaAutomation.CodingTask, allow_nil?: false, public?: true
  end

  identities do
    identity :one_number, [:task_id, :number]
  end
end
