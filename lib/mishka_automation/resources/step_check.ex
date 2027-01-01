# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepCheck do
  @moduledoc """
  What one check said of one attempt of a live step (#336): a verdict
  (`MishkaAutomation.Evals.Verdict`) with the step it read, its place in the step's list and the fix
  round it was read in. One run shows them on the step, the card after the last round says them, and
  Checks counts them.

  The engine writes them (`write/4`, `MishkaAutomation.Engine.StepChecks`), all of an attempt in one
  insert, once by the step run and the place: a job that runs again finds them. Nobody else writes
  one. Who may read the run reads them, and they go with it.

  The rounds of one try at the step share its `series`. Each round is a visit of its own, so a loop that
  comes back to the step, and each item of a For each group, begins another series. That is what
  `repaired` stands on: the first no of a check in a series whose later round said yes, in the round
  `repaired_in` (`MishkaAutomation.Evals.Repairs`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [MishkaAutomation.Resources.Fragments.RunRecordPolicies]

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.Evals.{Findings, Verdict}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @statuses [:pass, :fail, :no_result, :skipped]
  # The same check of the same step in the same series.
  @same expr(
          run_id == parent(run_id) and step_id == parent(step_id) and series == parent(series) and
            check == parent(check) and place == parent(place) and
            (name == parent(name) or (is_nil(name) and is_nil(parent(name))))
        )
  @whens [:hold, :ask, :note]

  postgres do
    table "mishka_automation_step_checks"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :run, on_delete: :delete
      reference :step_run, on_delete: :delete
    end

    custom_indexes do
      index [:run_id, :step_id], all_tenants?: true
      index [:step_run_id], all_tenants?: true
      index [:site_id, :check, :inserted_at], all_tenants?: true

      index [:site_id, :pack, :inserted_at], where: "pack IS NOT NULL", all_tenants?: true
    end
  end

  actions do
    read :read do
      description "What the checks of a run's steps said: one row for each check of each attempt, with its status, its sentence, the places it names and the fix round. Filter by `run_id`, and by `step_id` for one step."
      primary? true

      pagination keyset?: true,
                 offset?: true,
                 default_limit: 50,
                 max_page_size: 200,
                 required?: false
    end

    read :master_read do
      description "What the checks of every site's runs said: what a master on All sites counts."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      pagination keyset?: true, offset?: true, required?: false
    end

    create :write do
      description "The engine writes what a check said of an attempt, once by its place."
      upsert? true
      upsert_identity :one_per_place
      upsert_fields []

      accept [
        :run_id,
        :step_run_id,
        :step_id,
        :place,
        :round,
        :series,
        :check,
        :check_version,
        :pack,
        :asked_in,
        :name,
        :work,
        :when_fails,
        :status,
        :reason,
        :evidence,
        :measure,
        :source,
        :cost,
        :ms
      ]
    end
  end

  policies do
    bypass [action(:write), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:write) do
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

    attribute :step_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 40
    end

    attribute :place, :integer do
      allow_nil? false
      public? true
      constraints min: 1
      description "Its place in the step's list, from 1."
    end

    attribute :round, :integer do
      allow_nil? false
      public? true
      default 1
      constraints min: 1
      description "1 for the step's first output, one more for each time it was asked to fix it."
    end

    attribute :series, :string do
      public? true
      constraints max_length: 80

      description "The rounds that belong together: the same text in each of them, another one when the step begins anew. Nil on a row older than it."
    end

    attribute :check, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
    end

    attribute :check_version, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
    end

    attribute :pack, :string do
      public? true
      constraints max_length: 120
      description "The pack it was read for; nil for a check of the step's own."
    end

    attribute :asked_in, {:array, :string} do
      allow_nil? false
      public? true
      default []
      constraints items: [max_length: 260]

      description "The packs it was asked for and its entry in each, such as `content` and `content/text.alt_text`; `step/` and its key for a check of the step's own."
    end

    attribute :name, :string do
      public? true
      constraints max_length: 160
      description "The name it had: the one its pack gave it, else the words it is picked by."
    end

    attribute :work, :string do
      public? true
      constraints max_length: 64
      description "The output it read, as a hash: two answers on the same work are unsteady."
    end

    attribute :when_fails, :atom do
      allow_nil? false
      public? true
      constraints one_of: @whens
    end

    attribute :status, :atom do
      allow_nil? false
      public? true
      constraints one_of: @statuses
    end

    attribute :reason, :string do
      allow_nil? false
      public? true
      constraints max_length: 500
      description "One sentence a person reads, with no secret in it."
    end

    attribute :evidence, :map, allow_nil?: false, public?: true, default: %{}
    attribute :measure, :float, public?: true

    attribute :source, :atom do
      allow_nil? false
      public? true
      default :code
      constraints one_of: [:code, :judge, :person]
    end

    attribute :cost, :decimal, public?: true
    attribute :ms, :integer, public?: true

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :run, MishkaAutomation.Run, allow_nil?: false, public?: true
    belongs_to :step_run, MishkaAutomation.StepRun, allow_nil?: false, public?: true

    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    has_many :later_rounds, __MODULE__ do
      public? true
      no_attributes? true

      filter expr(^@same and round > parent(round))

      description "What the same check said in the later rounds of its series."
    end

    has_many :earlier_rounds, __MODULE__ do
      public? true
      no_attributes? true

      filter expr(^@same and round < parent(round))

      description "What the same check said in the earlier rounds of its series."
    end
  end

  calculations do
    calculate :repaired,
              :boolean,
              expr(
                status == :fail and exists(later_rounds, status == :pass) and
                  not exists(earlier_rounds, status == :fail)
              ) do
      public? true

      description "Whether this is the first time the check said no in its series, and a later round said yes: once for each repair."
    end
  end

  aggregates do
    min :repaired_in, :later_rounds, :round do
      public? true
      filter expr(status == :pass)
      description "The first later round of its series that it passed."
    end
  end

  identities do
    identity :one_per_place, [:step_run_id, :place]
  end

  @doc """
  Writes the verdicts of `read`, each check of a step with what it said of `output`, in one insert;
  `state` is the engine's cursor. None when every pack of the step is switched off.
  """
  @spec write(map(), struct(), [{map(), Verdict.t()}], pos_integer(), term()) :: :ok
  def write(_state, _step_run, [], _round, _output), do: :ok

  def write(state, step_run, read, round, output) do
    work = work(output)

    rows =
      for {{check, verdict}, place} <- Enum.with_index(read, 1) do
        verdict
        |> Map.take([
          :check,
          :check_version,
          :status,
          :reason,
          :evidence,
          :measure,
          :source,
          :cost,
          :ms
        ])
        |> Map.merge(%{
          run_id: step_run.run_id,
          step_run_id: step_run.id,
          step_id: step_run.step_id,
          place: place,
          round: round,
          series: series(step_run, round),
          when_fails: check["when_fails"] || "hold",
          pack: check["pack"],
          asked_in: Findings.asked_in(check),
          name: Findings.name(check),
          work: work
        })
      end

    %{status: :success} =
      Ash.bulk_create(
        rows,
        __MODULE__,
        :write,
        [stop_on_error?: true, return_errors?: true] ++ state.opts
      )

    :ok
  end

  # Each round is the visit after the one before it, so they stay as far apart in one series.
  defp series(%{branch_id: branch, visit: visit}, round), do: "#{branch}:#{visit - round}"

  @doc "How often the checks of `query` answered on live runs, and how many answers were no and unknown: one aggregate."
  @spec answered(Ash.Query.t(), keyword()) :: %{
          asked: non_neg_integer(),
          failed: non_neg_integer(),
          unknown: non_neg_integer()
        }
  def answered(query, opts) do
    query
    |> Ash.Query.filter(run.sandbox == false and status != :skipped)
    |> Ash.aggregate!(
      [
        {:asked, :count},
        {:failed, :count, query: Ash.Query.filter(__MODULE__, status == :fail)},
        {:unknown, :count, query: Ash.Query.filter(__MODULE__, status == :no_result)}
      ],
      opts
    )
  end

  # Maps are written in the order of their keys, so equal work has one hash.
  defp work(output) do
    output
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
