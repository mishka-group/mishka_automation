# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.ChecksWords do
  @moduledoc """
  What the page of a coding task says of its checks (`MishkaAutomation.CodingSubmit`, #70): each check
  with its result, what it printed, the evidence and the fix rounds. It reads what the page loaded,
  no row.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.{CodingSubmit, CodingTask}

  @running [:queued, :checking]

  @typedoc "One check of the page. `state` is how it is drawn."
  @type row :: %{
          key: String.t(),
          name: String.t(),
          run: String.t(),
          state: :passed | :failed | :fixing | :running | :none | :no_result,
          seconds: non_neg_integer() | nil,
          why: String.t() | nil,
          lines: [String.t()]
        }

  @doc "Whether the checks of a round are not over."
  @spec running?(CodingSubmit.t() | nil) :: boolean()
  def running?(%{state: state}), do: state in @running
  def running?(nil), do: false

  @doc "The checks `task` must pass, with what its last round says of each."
  @spec rows(CodingTask.t(), CodingSubmit.t() | nil) :: [row()]
  def rows(task, round) do
    known = Map.new(Checks.all(), &{&1.key, &1})
    keys = if handed_in?(round), do: round.wanted, else: Enum.map(Checks.wanted(task), & &1.key)
    said = said(round)
    now = if round && round.state == :checking, do: Enum.find(keys, &(not is_map_key(said, &1)))

    for key <- keys do
      one = Map.get(said, key, %{})
      check = Map.get(known, key, %{label: key, run: key, shown: nil})

      %{
        key: key,
        name: check.label,
        run: check.shown || check.run,
        state: state(one["state"], key == now, task, round),
        seconds: one["seconds"],
        why: one["why"],
        lines: one["lines"] || []
      }
    end
  end

  defp handed_in?(%{state: :open}), do: false
  defp handed_in?(round), do: not is_nil(round)

  defp said(nil), do: %{}

  defp said(round),
    do: for(%{"at" => "head"} = one <- round.results, into: %{}, do: {one["key"], one})

  defp state("passed", _now?, _task, _round), do: :passed
  defp state("failed", _now?, %{state: :writing}, _round), do: :fixing
  defp state("failed", _now?, _task, _round), do: :failed
  defp state("no_result", _now?, _task, _round), do: :no_result
  defp state(nil, true, _task, _round), do: :running
  defp state(nil, _now?, _task, %{state: :no_result}), do: :no_result
  defp state(nil, _now?, _task, _round), do: :none

  @doc "The word of a result."
  @spec result(row()) :: String.t()
  def result(%{state: :passed}), do: gettext("passed")
  def result(%{state: :failed}), do: gettext("failed")
  def result(%{state: :fixing}), do: gettext("failed, being fixed")
  def result(%{state: :running}), do: gettext("running")
  def result(%{state: :no_result}), do: gettext("no result")
  def result(%{state: :none}), do: gettext("not yet")

  @doc "The check whose last lines stand under the list: the one that failed, or the one that ran last."
  @spec shown([row()]) :: row() | nil
  def shown(rows) do
    printed = Enum.filter(rows, &(&1.lines != []))

    Enum.find(printed, &(&1.state in [:failed, :fixing])) ||
      Enum.find(printed, &(&1.state == :no_result)) || List.last(printed)
  end

  @doc "What stands over those lines."
  @spec shown_title(row()) :: String.t()
  def shown_title(%{state: state, run: run}) when state in [:failed, :fixing],
    do: gettext("{$command} · the failing part", command: run)

  def shown_title(%{run: run}), do: gettext("{$command} · the last lines", command: run)

  @doc "How the last round stands, in one line."
  @spec note(CodingSubmit.t() | nil) :: String.t() | nil
  def note(%{state: :queued}), do: gettext("Handed in. The checks wait for the server runner.")
  def note(%{state: :no_result, why: why}) when is_binary(why), do: why
  def note(%{state: :failed, why: why}) when why not in [nil, ""], do: why
  def note(_other), do: nil

  @doc "The evidence of a round, as `MishkaAutomationWeb.Components.drawer_list/1` draws it."
  @spec evidence(CodingSubmit.t() | nil) :: [map()]
  def evidence(%{state: :passed, evidence: %{"before" => before, "after" => now} = one} = round) do
    [
      %{title: gettext("Before"), note: before(before), tone: tone(before == "failed", :danger)},
      %{title: gettext("After"), note: now(now), tone: tone(now == "passed", :ok)},
      first(one["first"], length(round.subjects))
    ]
  end

  def evidence(%{state: :passed}) do
    [
      %{
        title: gettext("Nothing to compare"),
        note: gettext("None of the checks of this task ran on the first commit alone.")
      }
    ]
  end

  def evidence(_not_passed) do
    [
      %{
        title: gettext("Not recorded yet"),
        note: gettext("Evidence is recorded after all server checks pass.")
      }
    ]
  end

  defp tone(true, tone), do: tone
  defp tone(false, _tone), do: :warn

  defp before("failed"), do: gettext("The tests failed on the first commit alone")
  defp before("passed"), do: gettext("The tests passed on the first commit alone")
  defp before(_no_result), do: gettext("The tests could not run on the first commit alone")

  defp now("passed"), do: gettext("The tests pass on the branch")
  defp now(_other), do: gettext("The tests did not pass on the branch")

  defp first(true, commits) do
    %{
      title: gettext("The failing test came first"),
      note: gettext("Commit 1 of {$count} holds the test, the fix came after it", count: commits),
      tone: :ok
    }
  end

  defp first(_no, _commits) do
    %{
      title: gettext("No failing test came first"),
      note:
        gettext(
          "Nothing shows that the tests catch the problem. Look at them before you approve."
        ),
      tone: :warn
    }
  end

  @doc "Each fix round `task` may have, with what became of it."
  @spec rounds(CodingTask.t()) :: [
          %{name: String.t(), text: String.t(), tone: :mute | :warn | :bad}
        ]
  def rounds(%{rounds: 0}), do: []

  def rounds(task) do
    for number <- 1..task.rounds do
      {text, tone} = used(number, task)
      %{name: gettext("Fix round {$number}", number: number), text: text, tone: tone}
    end
  end

  defp used(number, %{fix_round: at}) when number > at,
    do: {gettext("Not needed so far"), :mute}

  defp used(number, %{fix_round: at}) when number < at,
    do: {gettext("Used, a check still failed"), :warn}

  defp used(last, %{rounds: last, state: :failed}),
    do: {gettext("Used. It stopped after this one."), :bad}

  defp used(_now, %{stage: stage}) when stage in [:review, :pull_request],
    do: {gettext("Used, then every check passed"), :mute}

  defp used(_now, %{state: state}) when state in [:claimed, :planning, :writing, :checking],
    do: {gettext("Running now"), :warn}

  defp used(_now, _task), do: {gettext("Used, a check still failed"), :warn}

  @doc "The line under \"Files\"."
  @spec files(CodingSubmit.t() | nil) :: String.t()
  def files(%{files: [_one | _more] = files} = round) do
    gettext("{$files}, {$added} lines added, {$removed} removed",
      files: ngettext("{$count} file", "{$count} files", length(files)),
      added: round.added,
      removed: round.removed
    )
  end

  def files(_nothing), do: gettext("Nothing yet")
end
