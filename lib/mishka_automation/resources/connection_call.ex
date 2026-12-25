# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionCall do
  @moduledoc """
  One use of a `MishkaAutomation.Connection` (#72, "Calls"): a step of a run that sent a request
  with it (`source: :step`, with its run, workflow and step), or a person who pressed "Test it"
  (`source: :test`, with who). It keeps what a person may see of the call: the method and the
  path (never the query, a header or the body), the status that came back, how long it took and
  the sentence of a call that failed. The secret is never part of it.

  `outcome` is `:answered` (the other side answered and did not refuse), `:refused` (it answered
  401 or 403: the secret is not accepted) or `:failed` (nothing came back, or the step refused the
  answer). A call that never left (the connection paused, ended or sent elsewhere) is not a call
  and is not kept.

  Only the engine and a connection's test write one (`:record`, in AshOban's private context, the
  way `MishkaAutomation.RunEvent` is written). A person who holds the Automation settings area of
  the site reads the calls of its connections (`:of_connection`); a master reads any site's
  (`:master_of_connection`). A call goes with its connection; its run and its workflow may go
  first, and the call stays with them unnamed.

  ## Real time

  Each call is announced on `automation:connection_call:<connection_id>`
  (`MishkaAutomation.Topics.connection_calls/1`), so a connection's page counts it and puts it on
  top of its Calls at once.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @outcomes [:answered, :refused, :failed]
  @readers ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  postgres do
    table "mishka_automation_connection_calls"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :connection, on_delete: :delete
      reference :run, on_delete: :nilify
      reference :workflow, on_delete: :nilify
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:connection_id], all_tenants?: true
      index [:workflow_id], where: "workflow_id IS NOT NULL", all_tenants?: true
      index [:connection_id, :at]
      index [:workflow_id, :at]
      index [:run_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "The engine, or a connection's test, keeps one use of a connection."

      accept [
        :connection_id,
        :run_id,
        :workflow_id,
        :step_id,
        :by_id,
        :source,
        :method,
        :path,
        :status,
        :outcome,
        :ms,
        :message,
        :at
      ]

      change {MishkaAutomation.Resources.Changes.TellLog, line: :connection}
    end

    read :of_connection do
      description "The calls of one connection of the site, newest first."
      argument :connection_id, :uuid, allow_nil?: false
      argument :outcomes, {:array, :atom}, constraints: [items: [one_of: @outcomes]]

      filter expr(
               connection_id == ^arg(:connection_id) and
                 (is_nil(^arg(:outcomes)) or outcome in ^arg(:outcomes))
             )

      prepare build(sort: [at: :desc, id: :desc])
      pagination keyset?: true, offset?: true, countable: true, required?: false
    end

    read :master_of_connection do
      description "The calls of one connection of any site, newest first: a master."
      argument :connection_id, :uuid, allow_nil?: false
      argument :outcomes, {:array, :atom}, constraints: [items: [one_of: @outcomes]]
      multitenancy :bypass
      validate {TenantContext, require_master: true}

      filter expr(
               connection_id == ^arg(:connection_id) and
                 (is_nil(^arg(:outcomes)) or outcome in ^arg(:outcomes))
             )

      prepare build(sort: [at: :desc, id: :desc])
      pagination keyset?: true, offset?: true, countable: true, required?: false
    end
  end

  policies do
    bypass [action(:record), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:record) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:connection_call"
    publish :record, [:connection_id]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :source, :atom do
      allow_nil? false
      public? true
      default :step
      constraints one_of: [:step, :test]
      description "A step of a run sent it, or a person tested the connection."
    end

    attribute :step_id, :string do
      public? true
      constraints max_length: 120
      description "The id of the step that sent it, in its workflow."
    end

    attribute :method, :string do
      public? true
      constraints max_length: 10
    end

    attribute :path, :string do
      public? true
      constraints max_length: 300
      description "The path it went to under the connection's address, without the query."
    end

    attribute :status, :integer do
      public? true
      constraints min: 100, max: 599
      description "The status the other side answered, or nil when nothing came back."
    end

    attribute :outcome, :atom do
      allow_nil? false
      public? true
      constraints one_of: @outcomes
    end

    attribute :ms, :integer do
      public? true
      constraints min: 0
      description "How long the call took."
    end

    attribute :message, :string do
      public? true
      constraints max_length: 500
      description "What a person reads of a call that failed or was refused; never a secret."
    end

    create_timestamp :at do
      public? true
      writable? true
      description "When the call was made: now, or the time a memory run's call was written down."
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :connection, MishkaAutomation.Connection, allow_nil?: false, public?: true
    belongs_to :run, MishkaAutomation.Run, public?: true
    belongs_to :workflow, MishkaAutomation.Workflow, public?: true

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who tested the connection."
    end
  end

  calculations do
    calculate :workflow_name, :string, expr(workflow.name) do
      public? true
      description "The name of the workflow whose run made the call."
    end

    calculate :run_number, :integer, expr(run.number) do
      public? true
      description "The number of the run that made the call, in its site."
    end

    calculate :by_email, :string, expr(by.email) do
      public? true
      description "The address of the person who tested it."
    end
  end

  @doc "The outcomes a call may have."
  @spec outcomes() :: [atom()]
  def outcomes, do: @outcomes
end
