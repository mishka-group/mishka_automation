# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Repairs do
  @moduledoc """
  Which checks a step repaired in its own run (#420).

  A check is repaired when it said no in one round and yes in a later round of the same series: the same
  run, step and check, in one try at the step (`series` of `MishkaAutomation.StepCheck`). A loop that
  comes back to the step is another try, and so is each item of a For each group, so a yes there repairs
  nothing of this one.

  The rule is `repaired` of `MishkaAutomation.StepCheck`, for a filter or a count. This module reads it:
  `of_run/2` for what a run repaired, `how/2` for how the checks of findings went.
  """

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.StepCheck

  @said [:round, :status, :reason]
  # A group of many items writes a row for each; the newest say how it went last.
  @most 2_000

  @typedoc "One repair: `failed` is the row that said no first, `round` the one that said yes."
  @type repair :: %{failed: StepCheck.t(), round: pos_integer()}

  @typedoc "How one check went: each round, the first one first, and the round it passed after it failed, or nil."
  @type how :: %{
          rounds: [%{round: pos_integer(), status: atom(), reason: String.t()}],
          passed_in: pos_integer() | nil
        }

  @doc "What the steps of the run `run_id` repaired, in the order it failed. One query."
  @spec of_run(String.t(), keyword()) :: [repair()]
  def of_run(run_id, opts) do
    StepCheck
    |> Ash.Query.filter(run_id == ^run_id and repaired)
    |> Ash.Query.sort(inserted_at: :asc, place: :asc)
    |> Ash.Query.load(:repaired_in)
    |> Ash.read!(opts)
    |> Enum.map(&%{failed: &1, round: &1.repaired_in})
  end

  @doc """
  What the check of each of `findings` (`id`, `last_run_id`, `step_id`, `check`, `check_name`) said in each
  round of the last series of the run that met it last, and the round that passed after it failed, by the
  finding's id. They are of the site `site_id`, or of several (nil). One query whatever their number, of the
  newest 2,000 rows.
  """
  @spec how([map()], String.t() | nil) :: %{String.t() => how()}
  def how([], _site_id), do: %{}

  def how(findings, site_id) do
    {checks, opts} = Reads.system(StepCheck, site_id)

    rows =
      checks
      |> Ash.Query.filter(
        run_id in ^of(findings, :last_run_id) and step_id in ^of(findings, :step_id) and
          check in ^of(findings, :check)
      )
      |> Ash.Query.select([
        :run_id,
        :step_id,
        :check,
        :name,
        :place,
        :series,
        :inserted_at | @said
      ])
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(@most)
      |> Ash.read!(opts)
      |> Enum.group_by(&{&1.run_id, &1.step_id, &1.check, &1.name})

    for finding <- findings,
        [_one | _more] = rounds <- [last(rows[key(finding)] || [])],
        into: %{},
        do:
          {finding.id,
           %{rounds: Enum.map(rounds, &Map.take(&1, @said)), passed_in: passed_in(rounds)}}
  end

  defp of(findings, field), do: findings |> Enum.map(&Map.fetch!(&1, field)) |> Enum.uniq()

  defp key(finding),
    do: {finding.last_run_id, finding.step_id, finding.check, finding.check_name}

  # The rows of the newest series, by round; a row older than `series` stands alone.
  defp last([]), do: []

  defp last(rows) do
    newest = Enum.max_by(rows, &{DateTime.to_unix(&1.inserted_at, :microsecond), &1.round})

    rows
    |> Enum.filter(&(&1.series == newest.series and &1.place == newest.place))
    |> Enum.sort_by(& &1.round)
  end

  # The one rule, on rows that are read already.
  defp passed_in(rounds) do
    rounds
    |> Enum.drop_while(&(&1.status != :fail))
    |> Enum.find_value(&(&1.status == :pass and &1.round))
    |> then(&(&1 || nil))
  end
end
