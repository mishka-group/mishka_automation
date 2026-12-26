# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Tally do
  @moduledoc """
  What the results of a run add up to (#328): how many examples stand in each state, what they cost
  and how long the run took. `MishkaAutomation.Evals.Runner` keeps it on a run that finished, and
  `so_far/1` is what one that ended early keeps of the examples that ran.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalResult, EvalRun}

  @doc "How many of `results` stand in each state, and how many were taken from a run before."
  @spec counts([EvalResult.t()]) :: map()
  def counts(results) do
    states = Enum.frequencies_by(results, & &1.state)
    changes = Enum.frequencies_by(results, & &1.change)
    reused = for %{reused_id: id, asked_at: at} when is_binary(id) <- results, do: at

    %{
      cases: length(results),
      passing: Map.get(states, :pass, 0),
      unsteady: Map.get(states, :unsteady, 0),
      no_result: Map.get(states, :no_result, 0),
      worse: Map.get(changes, :broke, 0),
      better: Map.get(changes, :fixed, 0),
      reused: length(reused),
      reused_from: Enum.min(reused, DateTime, fn -> nil end)
    }
  end

  @doc "What `results` cost, nil when none said, whether a call of them has no full price (their `unpriced`), and how long `run` has taken by now."
  @spec took([EvalResult.t()], EvalRun.t()) :: %{
          cost: Decimal.t() | nil,
          unpriced: boolean(),
          ms: integer()
        }
  def took(results, run),
    do: %{
      cost: Enum.reduce(results, nil, &sum(&1.cost, &2)),
      unpriced: Enum.any?(results, & &1.unpriced),
      ms: DateTime.diff(DateTime.utc_now(), run.started_at || run.inserted_at, :millisecond)
    }

  @doc "The sum of two costs, either of them nil when nobody said it."
  @spec sum(Decimal.t() | nil, Decimal.t() | nil) :: Decimal.t() | nil
  def sum(nil, total), do: total
  def sum(cost, nil), do: cost
  def sum(cost, total), do: Decimal.add(cost, total)

  @doc """
  What `run`, which ends before its last example, keeps of those that ran: how many pass, what they
  cost and how long it took. Nothing is said of what got worse, since it is compared with no run. One
  read.
  """
  @spec so_far(EvalRun.t()) :: map()
  def so_far(run) do
    results =
      EvalResult
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.Query.select([:state, :change, :cost, :reused_id, :asked_at])
      |> Ash.Query.load(:unpriced)
      |> Ash.read!(tenant: run.site_id, authorize?: false)

    results
    |> counts()
    |> Map.take([:passing, :unsteady, :no_result])
    |> Map.merge(took(results, run))
  end
end
