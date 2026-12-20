# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalResult do
  @moduledoc """
  What one case of a `MishkaAutomation.EvalRun` gave (#69): `:pass`, `:fail`, or `:worse` (it
  passed in the run before and does not now), and, for Knowledge (#242), the place of the best
  expected hit (`rank`, nil when none came back in the first ten), its place by words alone in a
  hybrid run (`words_rank`), the case's recall at 3 and at 10, and the titles of the first three
  hits as its reader saw them (`top`). The case's name and memory are copied, so a run's results
  stay readable after the case is removed.

  Written only by the suite's run (`MishkaAutomation.Knowledge.Eval`), in one insert per run;
  whoever reads the suite reads them.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @readers [
    "admin:dashboard:automation:knowledge",
    "admin:api:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory",
    "admin:dashboard:automation:knowledge:share",
    "admin:api:automation:knowledge:share"
  ]

  postgres do
    table "mishka_automation_eval_results"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :case, on_delete: :nilify
    end

    custom_indexes do
      index [:run_id], all_tenants?: true
      index [:inserted_at]
      index [:case_id, :inserted_at], where: "case_id IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "The results of the runs of the suites of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :of_run do
      description "The results of one run, the ones that do not pass first."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
      prepare build(sort: [passed: :asc, name: :asc])
    end

    create :keep do
      description "Keeps one case's result of a run: the suite's run's own."

      accept [
        :run_id,
        :case_id,
        :name,
        :memory_id,
        :state,
        :passed,
        :rank,
        :words_rank,
        :recall_3,
        :recall_10,
        :top
      ]
    end
  end

  policies do
    policy action(:keep) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: @readers}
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

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
    end

    attribute :memory_id, :uuid, public?: true

    attribute :state, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:pass, :fail, :worse]
    end

    attribute :passed, :boolean, allow_nil?: false, public?: true, default: false
    attribute :rank, :integer, public?: true
    attribute :words_rank, :integer, public?: true
    attribute :recall_3, :float, public?: true
    attribute :recall_10, :float, public?: true

    attribute :top, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "The titles of the first three hits, or of every hit down to the expected note when it came lower, as its reader saw them; a suite reads no personal note."
    end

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

    belongs_to :run, MishkaAutomation.EvalRun, allow_nil?: false, public?: true
    belongs_to :case, MishkaAutomation.EvalCase, public?: true
  end
end
