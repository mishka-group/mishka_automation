# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Version do
  @moduledoc """
  One published version of a workflow: its number, the built `MishkaAutomation.Workflow.Definition`
  as stored JSON (`Definition.dump/1`), the note written when it was published, who published it,
  and the counts the Workflows page shows. A version never changes; a run is pinned to the version
  it started on (ADR 0003).

  It is made only by publishing or restoring a `MishkaAutomation.Workflow`: its own `:create` is
  refused to everyone, and the workflow's actions make it inside their own transaction.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Workflow.Definition

  @areas ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  postgres do
    table "mishka_automation_versions"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :workflow, on_delete: :delete
      reference :site, on_delete: :delete
      reference :published_by, on_delete: :nilify
    end
  end

  actions do
    defaults [:read]

    create :create do
      description "Made only by a workflow's publish or restore."
      accept [:workflow_id, :number, :definition, :note, :published_by_id]
      change &__MODULE__.counts/2
    end
  end

  policies do
    policy action_type(:create) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions, permissions: @areas}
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

    attribute :number, :integer do
      allow_nil? false
      public? true
      constraints min: 1
    end

    attribute :definition, :map do
      allow_nil? false
      public? true

      description "The built definition, as `MishkaAutomation.Workflow.Definition.dump/1` gives it."
    end

    attribute :note, :string do
      public? true
      constraints max_length: 500
    end

    attribute :step_count, :integer, allow_nil?: false, default: 0, public?: true
    attribute :ai_step_count, :integer, allow_nil?: false, default: 0, public?: true
    attribute :tool_count, :integer, allow_nil?: false, default: 0, public?: true

    create_timestamp :published_at, public?: true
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

    belongs_to :published_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  identities do
    identity :unique_number, [:workflow_id, :number]
  end

  @doc false
  def counts(changeset, _context) do
    with %{} = stored <- Ash.Changeset.get_attribute(changeset, :definition),
         {:ok, definition} <- Definition.builder(stored) do
      kinds = Enum.map(definition.steps, &Definition.step_type_info(&1).kind)

      Ash.Changeset.force_change_attributes(changeset, %{
        step_count: length(kinds),
        ai_step_count: Enum.count(kinds, &(&1 in [:ai, :agent])),
        tool_count: Enum.count(kinds, &(&1 == :tool))
      })
    else
      _ ->
        Ash.Changeset.add_error(changeset,
          field: :definition,
          message: "is not a built definition"
        )
    end
  end
end
