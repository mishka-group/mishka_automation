# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Source.Repairs do
  @moduledoc """
  The runs in which a check failed first and passed in a later round, for a workflow's eval suite (`workflow.repairs`, a
  `MishkaAutomation.Evals.Source`, #423): what the step got wrong once is what an example should ask again. A candidate names
  the check.

  `MishkaAutomation.Learning.RunRepairs` offers a run once it is over, at most five a week for a workflow (`room?/1`), and
  `candidates/1` finds the newest of before when a person asks to read the runs.
  """

  use MishkaAutomation.Evals.Source,
    key: "workflow.repairs",
    label: "Repaired runs",
    summary: "Runs in which a check failed first and passed after a fix round.",
    subjects: ["workflow.steps"]

  require Ash.Query

  alias MishkaAutomation.Engine.StepChecks
  alias MishkaAutomation.{EvalCandidate, StepCheck}

  @newest 20
  @a_week 5

  @impl true
  def candidates(%{workflow_id: nil}), do: {:ok, []}

  def candidates(suite) do
    rows =
      StepCheck
      |> Ash.Query.filter(
        run.workflow_id == ^suite.workflow_id and not run.sandbox and
          run.state in [:succeeded, :failed] and repaired
      )
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(@newest)
      |> Ash.read!(tenant: suite.site_id, authorize?: false)

    {:ok, for(row <- rows, do: of_run(row.run_id, StepChecks.named(row), false))}
  end

  @doc "The candidate of the run `run_id` whose `check` was repaired; `lesson?` says that a lesson came of it."
  @spec of_run(String.t(), String.t(), boolean()) :: map()
  def of_run(run_id, check, lesson?),
    do: %{run_id: run_id, why: :check, check: check, lesson: lesson?}

  @doc "Whether `suite` may take one more this week. One count."
  @spec room?(struct()) :: boolean()
  def room?(suite) do
    came =
      EvalCandidate
      |> Ash.Query.filter(
        suite_id == ^suite.id and source == ^"workflow.repairs" and inserted_at > ago(7, :day)
      )
      |> Ash.count!(tenant: suite.site_id, authorize?: false)

    came < @a_week
  end
end
