# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PromptShadowAnswer do
  @moduledoc """
  One run a `MishkaAutomation.PromptShadow` was asked beside (#339): how the live answer (`live`) and the
  draft's (`draft`) came out of the step's checks, what they found on the draft's, and what it cost. The
  draft's answer itself is not kept: it may hold what a person sent, and only the checks' word counts.

  `MishkaAutomation.Learning.Shadow` writes it, once a run, and it goes with its run. Who may read the
  workflow reads it.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.{Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @came [:pass, :fail, :unknown]

  postgres do
    table "mishka_automation_prompt_shadow_answers"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :shadow, on_delete: :delete
      reference :run, on_delete: :delete
    end

    custom_indexes do
      index [:shadow_id], all_tenants?: true
      index [:run_id], all_tenants?: true

      index [:site_id, :inserted_at],
        name: "mishka_automation_prompt_shadow_answers_cost_index",
        where: "cost IS NOT NULL",
        all_tenants?: true
    end
  end

  actions do
    read :read do
      description "What each run a prompt ran in shadow beside came to: whether the live answer and the draft's passed the step's checks, and what they found. Filter by `shadow_id`."
      primary? true
      pagination offset?: true, keyset?: true, default_limit: 25, required?: false
    end

    create :keep do
      description "Keeps one run's comparison: the shadow's own."
      accept [:shadow_id, :run_id, :live, :draft, :found, :cost, :ms]
    end
  end

  policies do
    policy action(:keep) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:shadow, :workflow]}
    end

    policy always() do
      authorize_if Master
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

    attribute :live, :atom do
      allow_nil? false
      public? true
      constraints one_of: @came
      description "How the live version's first answer came out of the checks."
    end

    attribute :draft, :atom do
      allow_nil? false
      public? true
      constraints one_of: @came
      description "How the draft's answer came out of the same checks."
    end

    attribute :found, {:array, :string} do
      allow_nil? false
      public? true
      default []
      description "What the checks found on the draft's answer, a sentence each."
    end

    attribute :cost, :decimal, public?: true
    attribute :ms, :integer, public?: true

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      attribute_public? false
      public? true
    end

    belongs_to :shadow, MishkaAutomation.PromptShadow, allow_nil?: false, public?: true
    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true
  end

  identities do
    identity :one_a_run, [:shadow_id, :run_id]
  end
end
