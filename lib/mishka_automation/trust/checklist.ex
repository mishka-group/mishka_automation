# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.Checklist do
  @moduledoc """
  The checks a person puts on record before a workflow goes up one level (#168), in the words the
  Trust page uses: "What it may touch", "What can go wrong", "Can a check fail without anyone
  noticing", "Undo was tested" and "Ends on" (the person lines of
  `MishkaAutomation.Workflow.Trust`).

  Which of them a move needs is the site's rule for that level (`required/2`): Settings, Autonomy
  levels sets them per level. The Requests table orders its rows by them (`by_level/1`), and a
  request's panel lists only those.

  Where a request stands (`standing/4`) reads its workflow's evidence and its lines on record: ready
  to raise, or the first thing it still needs. The Trust page counts its requests by it
  (`group/1`: ready, needs checks, needs runs) and keeps its Requests to one of them, which the
  database tells the same way (`MishkaAutomation.Resources.Calculations.RequestStanding`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Workflow.Trust

  @told [:runs, :spread_days, :in_a_row, :checks]

  @doc "The plain name of a person line of the gate, as the request's checklist names it."
  @spec name(String.t()) :: String.t()
  def name("scope"), do: gettext("What it may touch")
  def name("failures"), do: gettext("What can go wrong")
  def name("silent"), do: gettext("Can a check fail without anyone noticing")
  def name("undo"), do: gettext("Undo was tested")
  def name("expiry"), do: gettext("Ends on")
  def name(line), do: Trust.name(line)

  @doc """
  The person lines a move to `to` needs under the site's `rule` (`MishkaAutomation.Workflow.Trust.rule/1`),
  in the gate's order.
  """
  @spec required(map(), pos_integer()) :: [String.t()]
  def required(rule, to),
    do: Enum.filter(Trust.required_lines(rule, to), &(&1 in Trust.person_lines()))

  @doc """
  The lines each move needs under `rule`, by the level it goes to: `%{two: [...], three: [...],
  four: [...]}`, the arguments of the Requests table's order (`ready_rank`).
  """
  @spec by_level(map()) :: %{two: [String.t()], three: [String.t()], four: [String.t()]}
  def by_level(rule),
    do: %{two: required(rule, 2), three: required(rule, 3), four: required(rule, 4)}

  @doc """
  Where a request to go up to `to` stands, from its workflow's `evidence`, the card's `recorded`
  lines and the site's `rule`: `:ready`, or the first thing it still needs, `{:runs, n}`,
  `{:days, n}`, `{:in_a_row, n}`, `{:failed, n}` (failed runs in the last 7 days) or
  `{:checks, n}` (person lines not on record), in that order.
  """
  @spec standing(map() | nil, map() | nil, map(), pos_integer()) ::
          :ready | {:runs | :days | :in_a_row | :failed | :checks, pos_integer()}
  def standing(evidence, recorded, rule, to) do
    on = Trust.on_record(evidence, recorded, rule)
    missing = Enum.count(required(rule, to), &(on[&1] != true))
    evidence |> Trust.numbers() |> standing(rule, missing)
  end

  defp standing(%{runs: runs}, %{runs: need}, _missing) when runs < need, do: {:runs, need - runs}

  defp standing(%{days: days}, %{spread_days: need}, _missing) when days < need,
    do: {:days, need - days}

  defp standing(%{clean: clean}, %{in_a_row: need}, _missing) when clean < need,
    do: {:in_a_row, need - clean}

  defp standing(%{failed_week: failed}, _rule, _missing) when failed > 0, do: {:failed, failed}
  defp standing(_numbers, _rule, missing) when missing > 0, do: {:checks, missing}
  defp standing(_numbers, _rule, _missing), do: :ready

  @doc """
  The group a request's standing (`standing/4`) is counted in: `:ready`, `:checks` (only person
  lines are missing) or `:runs` (its runs do not hold the rule yet: too few, too few days or in a
  row, or one failed in the site's window of days).
  """
  @spec group(:ready | {atom(), pos_integer()}) :: :ready | :checks | :runs
  def group(:ready), do: :ready
  def group({:checks, _n}), do: :checks
  def group({_runs, _n}), do: :runs

  @doc """
  The rule of `site_id` as the `standing` of a request reads it, by the site's id; for nil (a
  master on All sites) the rule of each site with an open request, in one query.
  """
  @spec rules(String.t() | nil) :: %{String.t() => map()}
  def rules(site_id) when is_binary(site_id),
    do: %{site_id => site_id |> Trust.rule() |> Map.take(@told)}

  def rules(nil) do
    MishkaAutomation.Wait
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(purpose == :level and state == :open)
    |> Ash.Query.distinct(:site_id)
    |> Ash.Query.select([:site_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(&rules(&1.site_id))
    |> Enum.reduce(%{}, &Map.merge/2)
  end

  @doc "The days before a request closes by itself that the Trust page calls it closing soon."
  @spec closing_days() :: pos_integer()
  def closing_days, do: 7
end
