# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.EvalResult do
  @moduledoc """
  What one example of a `MishkaAutomation.EvalRun` gave (#69, #328), one row an example. Its name is
  copied, so a run's results stay readable after the example is removed.

  ## How it is

  `state` says how the example did: `:pass` when every try passed, `:fail` when none did,
  `:unsteady` when some did, `:no_result` when it could not be judged. `change` says what became of
  it since the run it is compared with (`MishkaAutomation.Evals.Comparison`): `:broke`, `:fixed`,
  `:same`, or why it is not compared, since `example_key` or `checks_key` differ, the tries do, or
  one side has no result. The two are apart, for one example can be unsteady and have got worse.

  ## What it keeps

  `verdicts` holds what every check said of every try (`MishkaAutomation.Evals.Verdict`, `try` from
  1); `tries` what each try gave: its `outcome`, whether it was `cut`, its `status`, `ms` and
  `cost`. They may hold what people wrote, so they follow the rules of a run's records: a value
  under a name that reads like a secret is hidden, and an outcome is at most
  `MishkaAutomation.Evals.Kept.limit/0` bytes, cut with a word that says so. Each night the ones
  older than the site keeps them ("Keep eval results for",
  `MishkaAutomation.Settings.SiteLimits.eval_days/1`) are deleted; a site, a suite or a run that is
  deleted takes them along.

  `reused_id` names the result whose verdict this one keeps, when the example, its checks and what
  was tested did not change: it was not asked again, its tries stay on that row, and `asked_at` is
  when that was.

  Written only by the suite's run (`MishkaAutomation.Evals.Runner`), a few at a time as they come.
  Only a person who reads the part a suite belongs to reads them
  (`MishkaAutomation.Resources.Checks.EvalReach`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias MishkaAutomation.Evals.Comparison
  alias MishkaAutomation.Resources.Checks.{EvalReach, Master, ProjectRole}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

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

  oban do
    scheduled_actions do
      schedule :purge, "53 3 * * *" do
        action :purge
        queue(:automation)
        priority 5
        list_tenants(MishkaAutomation.Resources.Actions.TrimJournal)
        worker_module_name(MishkaAutomation.Evals.Workers.PurgeResults)
      end
    end
  end

  actions do
    read :read do
      description "The results of the runs of the suites of the person's own site."
      primary? true
      pagination offset?: true, keyset?: true, countable: true, required?: false
    end

    read :everywhere do
      description "The results a person may read, of every site for a master on All sites: what got worse on the Evals page."
      multitenancy :allow_global
      pagination offset?: true, required?: false
    end

    read :of_run do
      description "The results of one run, the ones that do not pass first."
      argument :run_id, :uuid, allow_nil?: false
      filter expr(run_id == ^arg(:run_id))
      prepare build(sort: [passed: :asc, name: :asc])
    end

    create :keep do
      description "Keeps one example's result of a run: the suite's run's own."
      upsert? true
      upsert_identity :one_of_run
      upsert_fields []

      accept [
        :run_id,
        :case_id,
        :name,
        :state,
        :change,
        :passed,
        :example_key,
        :checks_key,
        :through,
        :verdicts,
        :tries,
        :reused_id,
        :asked_at,
        :ms,
        :cost
      ]
    end

    action :purge, :integer do
      description "Deletes the site's results older than its \"Keep eval results for\" and its removed cases older than theirs, 1,000 at a time; answers how many went."
      transaction? false
      run MishkaAutomation.Resources.Actions.PurgeEvalResults
    end

    destroy :purged do
      description "One slice of results the purge deletes."
    end
  end

  policies do
    bypass [action([:purge, :purged]), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action([:keep, :purge, :purged]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {EvalReach, of: :result}
    end

    policy action_type(:read) do
      authorize_if expr(is_nil(run.suite.workflow_id))
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @all}
      authorize_if {ProjectRole, role: :viewer, through: [:run, :suite, :workflow]}
    end

    policy action_type(:read) do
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

    attribute :state, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:pass, :fail, :unsteady, :no_result]
      description "How it did over its tries."
    end

    attribute :change, :atom do
      public? true
      constraints one_of: Comparison.changes()

      description "What became of it since the run it is compared with, or why it is not compared; nil when its run is compared with none."
    end

    attribute :passed, :boolean, allow_nil?: false, public?: true, default: false

    attribute :example_key, :string do
      allow_nil? false
      public? true
      constraints max_length: 64
      description "A fingerprint of what the subject was handed."
    end

    attribute :checks_key, :string do
      allow_nil? false
      public? true
      constraints max_length: 64
      description "A fingerprint of its checks, their versions, options and which must pass."
    end

    attribute :through, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "The steps of its workflow it passed through, so a publish asks only the examples of a step that changed."
    end

    attribute :verdicts, {:array, :map} do
      allow_nil? false
      public? true
      default []
      description "What each check said of each try (`MishkaAutomation.Evals.Verdict`)."
    end

    attribute :tries, {:array, :map} do
      allow_nil? false
      public? true
      default []

      description "What each try gave: `outcome`, `cut`, `status`, `ms`, `cost` and `unpriced`, whether a call of it has no full price."
    end

    attribute :reused_id, :uuid do
      public? true
      description "The result whose verdict it keeps, nil when it was asked in this run."
    end

    attribute :asked_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      description "When the subject was asked: before its run for a kept verdict."
    end

    attribute :ms, :integer, public?: true
    attribute :cost, :decimal, public?: true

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
    belongs_to :case, MishkaAutomation.EvalCase, public?: true, read_action: :everywhere
  end

  calculations do
    calculate :unpriced,
              :boolean,
              expr(
                fragment(
                  "EXISTS (SELECT 1 FROM unnest(?) AS t WHERE t @> '{\"unpriced\": true}'::jsonb)",
                  tries
                )
              ) do
      public? true

      description "Whether a call of one of its tries has no full price, so `cost` is less than it cost."
    end

    calculate :held, :boolean, expr(case.held) do
      public? true
      description "Whether its example is held back; nil once the example is gone."
    end
  end

  identities do
    identity :one_of_run, [:run_id, :case_id]
  end
end
