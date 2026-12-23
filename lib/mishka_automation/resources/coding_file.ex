# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingFile do
  @moduledoc """
  One file an agent handed in with a coding task that has no repository
  (`MishkaAutomation.CodingTask`, #40): text, by its name. An agent wrote it, so it is a stranger's
  text wherever it is shown. Written only by the task's own `:hand_in`, which replaces the files of an
  earlier try, and gone with its task.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.CodingMachine
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  postgres do
    table "mishka_automation_coding_files"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :task, on_delete: :delete
    end

    custom_indexes do
      index [:task_id], all_tenants?: true
      index [:task_id, :id]
    end
  end

  actions do
    read :read do
      description "The files of the coding tasks of one site."
      primary? true
      pagination offset?: true, keyset?: true, required?: false, countable: true
    end

    create :write do
      description "Keeps one file of a task."
      primary? true
      accept [:name, :text]
    end

    destroy :replaced do
      description "Drops the file of an earlier try."
      primary? true
    end
  end

  policies do
    policy action([:write, :replaced]) do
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

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]

    attribute :text, :string do
      allow_nil? false
      public? true
      constraints max_length: 200_000, trim?: false, allow_empty?: true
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

    belongs_to :task, MishkaAutomation.CodingTask, allow_nil?: false, public?: true
  end
end
