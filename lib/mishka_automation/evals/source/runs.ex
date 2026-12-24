# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Source.Runs do
  @moduledoc """
  The runs of a workflow, for its eval suite (`workflow.runs`, a `MishkaAutomation.Evals.Source`, #331):
  "Read your runs" offers the newest twenty in which a model answered. A workflow with no real run yet
  offers its tries in the sandbox whose model steps ran for real, so a new site can mark those the same
  way.

  A run that read a person's own note is never offered, nor a trial of an example.
  """

  use MishkaAutomation.Evals.Source,
    key: "workflow.runs",
    label: "Runs of this workflow",
    summary: "The workflow's own runs, for a person to read and mark.",
    subjects: ["workflow.steps"]

  require Ash.Query

  alias MishkaAutomation.{EvalCandidate, KnowledgeRead, Run}
  alias MishkaAutomation.Evals.Provide

  @newest 20

  @impl true
  def candidates(%{workflow_id: nil}), do: {:ok, []}

  def candidates(suite) do
    read =
      EvalCandidate
      |> Ash.Query.filter(suite_id == ^suite.id)
      |> Ash.Query.select([:run_id])
      |> Ash.read!(tenant: suite.site_id, authorize?: false)
      |> Enum.map(& &1.run_id)

    runs =
      Run
      |> Ash.Query.filter(workflow_id == ^suite.workflow_id and id not in ^read)
      |> Ash.Query.filter(state in [:succeeded, :failed, :cancelled])
      |> answered_by_a_model()
      |> Ash.Query.sort(sandbox: :asc, inserted_at: :desc)
      |> Ash.Query.limit(@newest)
      |> Ash.Query.select([:id, :sandbox])
      |> Ash.read!(tenant: suite.site_id, authorize?: false)

    {:ok, runs |> real_first() |> Enum.map(&%{run_id: &1.id, why: :run})}
  end

  @doc "`query` of runs, kept to those in which a model step answered for real and no person's own note was read."
  @spec answered_by_a_model(Ash.Query.t()) :: Ash.Query.t()
  def answered_by_a_model(query) do
    types = Provide.step_types()

    Ash.Query.filter(
      query,
      is_nil(trial_of_id) and
        exists(
          step_runs,
          type in ^types and state == :succeeded and
            not fragment(
              "coalesce(?, '{}'::jsonb) \\?| array['sample','recorded','answered_by']",
              output
            )
        ) and not exists(KnowledgeRead, run_id == parent(id) and scope == :personal)
    )
  end

  # Tries in the sandbox stand in for real runs, never beside them.
  defp real_first(runs) do
    case Enum.reject(runs, & &1.sandbox) do
      [] -> runs
      real -> real
    end
  end
end
