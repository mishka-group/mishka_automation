# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LevelChange do
  @moduledoc """
  One entry of a workflow's level history (#56, the Trust tab): the level it was made at, or a
  change of its level, with why and who. A row is written only as the listener of
  `:level_changed` (`MishkaAutomation.Signals`), inline in the workflow's own action, so a level
  that changes always leaves its row and a row is never written alone.

  It reads as its workflow does: the workflow area, the site, and the `viewer` role in the
  workflow's project (`MishkaAutomation.Resources.Checks.ProjectRole`). A master and a person
  holding all of Automation read every one.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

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
    policy always() do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions, permissions: @areas}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions, permissions: @all}

      authorize_if {MishkaAutomation.Resources.Checks.ProjectRole,
                    role: :viewer, through: [:workflow]}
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
    from MishkaAutomation.Signals do
      on :level_changed, :record
    end
  end
end
