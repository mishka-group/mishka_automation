# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Record do
  @moduledoc """
  How far a judge may be trusted (#333): what it said of the answers the site's own people marked.

  Two shares are kept apart, never one "accuracy": of the answers people called good, how many the judge
  accepted; of those they called not good for this reason, how many it caught. A judge that accepts all
  is right about every good one and worth nothing.

    * `of/1` reads them from the last done run of the suite "Checks and judges"
      (`MishkaAutomation.AI.Evals.Marks`), by the reading they are of
      (`MishkaAutomation.AI.Judge.Rule.version/2`): another model, another wording of the rule or
      another prompt has no record yet.
    * `proven?/2`: whether the judge's word may stop anything. The low end of what each share says of
      similar answers (`MishkaAutomation.Evals.Numbers.range/2`) must reach the site's line, 80 in 100
      or more: 16 right of 16, 24 of 25, 47 of 50, on the good answers and on the bad ones alike.
    * `missing/2`: what it still needs, in counts.

  An answer the judge could not tell about counts against it. One it was not asked (its provider was
  away) counts nowhere.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalResult, EvalRun, Evals}
  alias MishkaAutomation.Evals.Numbers

  @subject "judge.marks"
  @check "judge.agrees"
  @none %{good: 0, accepted: 0, bad: 0, caught: 0}
  # What Husain and Shankar advise for each kind of failure.
  @sure 50

  @typedoc "The four counts."
  @type t :: %{
          good: non_neg_integer(),
          accepted: non_neg_integer(),
          bad: non_neg_integer(),
          caught: non_neg_integer()
        }

  @doc "The key of the suite whose examples are the marked answers."
  @spec subject() :: String.t()
  def subject, do: @subject

  @doc "The key of the check that puts the judge beside a person."
  @spec check() :: String.t()
  def check, do: @check

  @doc "A record with nothing in it."
  @spec none() :: t()
  def none, do: @none

  @doc "Asks for the marked answers of `site_id` to be read again for `why`; the suite is made on a site that has none yet."
  @spec again(String.t(), String.t()) :: :ok
  def again(site_id, why) do
    with {:ok, _suite} <- Evals.suite(@subject, site_id), do: Evals.ask(@subject, site_id, why)
    :ok
  end

  @doc "The records of `site_id`, by the reading they are of. One read of the last done run's results."
  @spec of(String.t()) :: %{optional(String.t()) => t()}
  def of(site_id) do
    site_id
    |> verdicts()
    |> Enum.group_by(& &1["check_version"])
    |> Map.new(fn {version, verdicts} -> {version, counted(verdicts)} end)
  end

  @doc "What the judge said of each marked answer in the last done run, as the results keep it, with its `\"case_id\"`."
  @spec verdicts(String.t()) :: [map()]
  def verdicts(site_id) do
    EvalRun
    |> Ash.Query.filter(suite.subject == @subject and suite.kind == :part and state == :done)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> []
      run -> of_run(run, site_id)
    end
  end

  defp of_run(run, site_id) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.select([:id, :case_id, :verdicts])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.flat_map(fn result ->
      for %{"check" => @check} = verdict <- result.verdicts,
          do: Map.put(verdict, "case_id", result.case_id)
    end)
  end

  @doc """
  Where the judge and a person did not say the same, of the `verdicts` of one reading (`version`): what
  each said, so the person can mend the rule's words or their own mark.

      iex> evidence = %{"person" => "good", "person_said" => "All there.", "words" => "Friday"}
      iex> verdict = %{"check_version" => "a", "status" => "fail", "reason" => "Not on the page.",
      ...>   "evidence" => evidence, "case_id" => "c-1"}
      iex> MishkaAutomation.Evals.Record.disagreed([verdict, %{verdict | "status" => "pass"}], "a")
      [%{case_id: "c-1", person: "good", said: "All there.", judge: "Not on the page.", words: "Friday"}]
      iex> MishkaAutomation.Evals.Record.disagreed([verdict], "b")
      []
  """
  @spec disagreed([map()], String.t() | nil) :: [map()]
  def disagreed(verdicts, version) do
    for %{"check_version" => ^version, "status" => "fail", "evidence" => evidence} = verdict <-
          verdicts,
        do: %{
          case_id: verdict["case_id"],
          person: evidence["person"],
          said: evidence["person_said"],
          judge: verdict["reason"],
          words: evidence["words"]
        }
  end

  @doc """
  How many of the marked answers behind `verdicts` the judge was not asked about, and why; nil when it
  read each of them. A judge's own work is one reason.

      iex> verdict = &%{"status" => &1, "reason" => &2}
      iex> MishkaAutomation.Evals.Record.unread([verdict.("no_result", "Its own work."), verdict.("pass", "")])
      %{count: 1, why: "Its own work."}
      iex> MishkaAutomation.Evals.Record.unread([verdict.("pass", "")])
      nil
  """
  @spec unread([map()]) :: %{count: pos_integer(), why: String.t()} | nil
  def unread(verdicts) do
    case Enum.filter(verdicts, &(&1["status"] == "no_result")) do
      [] -> nil
      [%{"reason" => why} | _more] = unread -> %{count: length(unread), why: why}
    end
  end

  @doc """
  The four counts of `verdicts`.

      iex> said = &%{"status" => &2, "evidence" => %{"person" => &1}}
      iex> MishkaAutomation.Evals.Record.counted([
      ...>   said.("good", "pass"), said.("good", "fail"), said.("not_good", "pass"),
      ...>   said.("not_good", "no_result")])
      %{good: 2, accepted: 1, bad: 1, caught: 1}
  """
  @spec counted([map()]) :: t()
  def counted(verdicts) do
    Enum.reduce(verdicts, @none, fn verdict, counts ->
      case {verdict["evidence"]["person"], verdict["status"]} do
        {"good", "pass"} -> more(counts, [:good, :accepted])
        {"good", "fail"} -> more(counts, [:good])
        {"not_good", "pass"} -> more(counts, [:bad, :caught])
        {"not_good", "fail"} -> more(counts, [:bad])
        _not_asked -> counts
      end
    end)
  end

  defp more(counts, keys), do: Enum.reduce(keys, counts, &Map.update!(&2, &1, fn n -> n + 1 end))

  @doc """
  Whether a judge with this record may stop something on a site whose line is `floor` in 100.

      iex> alias MishkaAutomation.Evals.Record
      iex> for {right, of} <- [{9, 10}, {15, 15}, {16, 16}, {24, 25}, {47, 50}],
      ...>   do: Record.proven?(%{good: of, accepted: right, bad: of, caught: right}, 80)
      [false, false, true, true, true]
      iex> Record.proven?(%{good: 50, accepted: 50, bad: 3, caught: 3}, 80)
      false
  """
  @spec proven?(t(), pos_integer()) :: boolean()
  def proven?(counts, floor),
    do: sure?(counts.accepted, counts.good, floor) and sure?(counts.caught, counts.bad, floor)

  defp sure?(right, of, floor), do: elem(Numbers.range(right, of), 0) * 100 >= floor

  @doc """
  How many marked answers it takes to be sure at `floor` with `misses` of them wrong.

      iex> for misses <- 0..3, do: MishkaAutomation.Evals.Record.needed(misses, 80)
      [16, 25, 33, 40]
  """
  @spec needed(non_neg_integer(), pos_integer()) :: pos_integer()
  def needed(misses, floor),
    do: Enum.find((misses + 1)..10_000, 10_000, &sure?(&1 - misses, &1, floor))

  @doc "What the record still needs before the judge may stop something at `floor`, in one sentence; nil when it may."
  @spec missing(t(), pos_integer()) :: String.t() | nil
  def missing(counts, floor) do
    good = lacks(counts.good, counts.accepted, floor)
    bad = lacks(counts.bad, counts.caught, floor)

    case {good, bad} do
      {nil, nil} ->
        nil

      {{0, needs_good}, {0, needs_bad}} ->
        gettext(
          "It needs at least {$good} good and {$bad} bad marked answers; you have {$have_good} and {$have_bad}.",
          good: needs_good,
          bad: needs_bad,
          have_good: counts.good,
          have_bad: counts.bad
        )

      {good, bad} ->
        [good && lack(:good, good, counts.good), bad && lack(:bad, bad, counts.bad)]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" ")
    end
  end

  defp lacks(of, right, floor),
    do: if(not sure?(right, of, floor), do: {of - right, needed(of - right, floor)})

  defp lack(:good, {0, needs}, have),
    do:
      gettext("It needs at least {$needs} good marked answers; you have {$have}.",
        needs: needs,
        have: have
      )

  defp lack(:bad, {0, needs}, have),
    do:
      gettext("It needs at least {$needs} bad marked answers; you have {$have}.",
        needs: needs,
        have: have
      )

  defp lack(:good, {misses, needs}, have),
    do:
      gettext(
        ".input {$misses :number}\n.match $misses\none {{With 1 miss it needs {$needs} good ones; you have {$have}.}}\n* {{With {$misses} misses it needs {$needs} good ones; you have {$have}.}}",
        misses: misses,
        needs: needs,
        have: have
      )

  defp lack(:bad, {misses, needs}, have),
    do:
      gettext(
        ".input {$misses :number}\n.match $misses\none {{With 1 miss it needs {$needs} bad ones; you have {$have}.}}\n* {{With {$misses} misses it needs {$needs} bad ones; you have {$have}.}}",
        misses: misses,
        needs: needs,
        have: have
      )

  @doc "Whether the record is one to rely on: #{@sure} good and #{@sure} bad ones or more."
  @spec plenty?(t()) :: boolean()
  def plenty?(counts), do: counts.good >= @sure and counts.bad >= @sure
end
