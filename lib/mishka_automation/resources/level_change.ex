# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LevelChange do
  @moduledoc """
  One entry of a workflow's level history (#56, the Trust tab): the level it was made at, or a
  change of its level, with why and who. A row is written only as the listener of
  `:level_changed` (`MishkaAutomation.Engine.Signals`), inline in the workflow's own action, so a level
  that changes always leaves its row and a row is never written alone: `:record` passes only as
  that listener, and no person may call it.

  It reads as its workflow does (`MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [MishkaAutomation.Resources.Fragments.WorkflowRecordPolicies]

  postgres do
    table "mishka_automation_level_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :workflow, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:workflow_id, :inserted_at]
    end
  end

  actions do
    defaults [:read]

    read :of_workflow do
      description "One workflow's level history, the newest first."
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :record do
      description "Keeps one change of a workflow's level; only `:level_changed` writes it."
      accept [:workflow_id, :level, :from, :reason, :by_id]
    end
  end

  policies do
    bypass [action(:record), signal_in(MishkaAutomation.Engine.Signals, :level_changed)] do
      authorize_if always()
    end

    policy action(:record) do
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

    attribute :level, :integer do
      allow_nil? false
      public? true
      constraints min: 1, max: 4
      description "The level it has from then on."
    end

    attribute :from, :integer do
      public? true
      constraints min: 1, max: 4
      description "The level before; nil when the workflow was made."
    end

    attribute :reason, :string do
      public? true
      constraints max_length: 500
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

    belongs_to :workflow, MishkaAutomation.Workflow do
      allow_nil? false
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
      description "Who changed it; nil when nobody did."
    end
  end

  signals_in do
    from MishkaAutomation.Engine.Signals do
      on :level_changed, :record
    end
  end

  calculations do
    calculate :by_text,
              :string,
              {MishkaAutomation.Resources.Calculations.PersonText, relationship: :by} do
      public? true
      description "Who changed it as the reader may see them, a master's included."
    end
  end
end
