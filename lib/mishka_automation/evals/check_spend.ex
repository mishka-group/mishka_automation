# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CheckSpend do
  @moduledoc """
  What the checks of a site cost and caught in the last 30 days (#420), counted from its live runs, for "What
  the checks cost and caught" on Checks and learning. One count for each time a check was asked, whatever
  pack asked it, beside what the trials on examples cost in the same days: three queries.

  A cost is nil when no model said its price, never 0.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalRun, Finding, StepCheck}
  alias MishkaAutomation.Evals.CheckHealth
  alias MishkaAutomation.Helpers.Reads

  # The runs of a suite that try something before a person decides about it.
  @trials ["lesson", "publish", "model", "skill"]

  @type t :: %{
          asked: non_neg_integer(),
          failed: non_neg_integer(),
          repaired: non_neg_integer(),
          let_through: non_neg_integer(),
          cost: Decimal.t() | nil,
          ms: non_neg_integer(),
          judged: non_neg_integer(),
          judges_cost: Decimal.t() | nil,
          trials: non_neg_integer(),
          trials_cost: Decimal.t() | nil
        }

  @doc "The numbers of `site_id`, or of every site (nil), read as the system."
  @spec month(String.t() | nil) :: t()
  def month(site_id) do
    since = DateTime.add(DateTime.utc_now(), -CheckHealth.days(), :day)
    {checks, opts} = Reads.system(StepCheck, site_id)
    {findings, _opts} = Reads.system(Finding, site_id)
    {runs, _opts} = Reads.system(EvalRun, site_id, :everywhere)

    answers =
      checks
      |> Ash.Query.filter(
        inserted_at >= ^since and run.sandbox == false and status not in [:skipped]
      )
      |> Ash.aggregate!(answers(), opts)

    let_through =
      findings
      |> Ash.Query.filter(
        last_at >= ^since and (not is_nil(known_at) or over_why == :let_through)
      )
      |> Ash.count!(opts)

    trials =
      runs
      |> Ash.Query.filter(inserted_at >= ^since and why in ^@trials)
      |> Ash.aggregate!([{:trials, :count}, {:trials_cost, :sum, field: :cost}], opts)

    answers
    |> Map.merge(trials)
    |> Map.merge(%{
      let_through: let_through,
      ms: answers.ms || 0,
      repaired: answers.repaired || 0
    })
  end

  defp answers do
    judges = Ash.Query.filter(StepCheck, source == :judge)

    [
      {:asked, :count},
      {:failed, :count, query: Ash.Query.filter(StepCheck, status == :fail and round == 1)},
      Reads.share(StepCheck, :repaired, Ash.Expr.expr(repaired)),
      {:cost, :sum, field: :cost},
      {:ms, :sum, field: :ms},
      {:judged, :count, query: judges},
      {:judges_cost, :sum, query: judges, field: :cost}
    ]
  end
end
