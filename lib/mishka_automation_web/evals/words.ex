# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Words do
  @moduledoc """
  The words of an eval suite's page (#69, #242, #328): what a failure stops, when it runs, a run's
  result and a case's, each in the design's words. They know no subject: what a case asks and what
  a check found come from the subject and the check (`MishkaAutomation.Evals`), and every share, range
  and comparison from the reports a run kept (`said/2`), whose words are
  `MishkaAutomation.Evals.Sentences`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Evals, Plugins}
  alias MishkaAutomation.Evals.Verdict

  @first ["range", "comparison"]

  @doc "What a failure stops."
  @spec stops(atom()) :: String.t()
  def stops(:nothing), do: gettext("Nothing, it warns")
  def stops(:space), do: gettext("A new model going live")
  def stops(:publish), do: gettext("A publish")
  def stops(:level), do: gettext("A level raise")
  def stops(:prompt), do: gettext("A prompt version")
  def stops(:everything), do: gettext("All of them")
  def stops(_other), do: gettext("Nothing, it warns")

  @doc "When it runs by itself."
  @spec runs_on(atom()) :: String.t()
  def runs_on(:always), do: gettext("On every change and each night")
  def runs_on(:change), do: gettext("On every change")
  def runs_on(:hand), do: gettext("Only by hand")
  def runs_on(_other), do: gettext("On every change and each night")

  @doc ~s(A run's result in a few words: "37 of 40 pass", how far it is, or how it ended.)
  @spec result(map()) :: String.t()
  def result(%{state: :running, done: done, cases: cases}),
    do: gettext("Running, {$done} of {$cases}", done: done, cases: cases)

  def result(%{state: :failed}), do: gettext("Could not run")

  def result(%{state: :stopped, done: done, cases: cases}),
    do: gettext("Stopped at {$done} of {$cases}", done: done, cases: cases)

  def result(%{cases: cases, no_result: none}) when cases == none, do: gettext("No result")

  def result(%{passing: passing, cases: cases, no_result: none}),
    do: gettext("{$passing} of {$cases} pass", passing: passing, cases: cases - none)

  @doc """
  What the reports say of `run`, a run of `suite` that ended, as the sentences a page shows: how
  often it works and what changed first, then the rest.
  """
  @spec said(map(), map()) :: [String.t()]
  def said(run, suite) do
    said = Evals.said(run, suite)
    first = Enum.flat_map(@first, &Map.get(said, &1, []))
    first ++ (said |> Map.drop(@first) |> Enum.sort() |> Enum.flat_map(&elem(&1, 1)))
  end

  @doc "The time a running run still needs at its pace so far, or nil before its first result."
  @spec left(map(), DateTime.t()) :: String.t() | nil
  def left(run, now \\ DateTime.utc_now())
  def left(%{done: 0}, _now), do: nil

  def left(%{done: done, cases: cases, started_at: %DateTime{} = at}, now) do
    seconds = ceil(DateTime.diff(now, at, :millisecond) / done * max(cases - done, 0) / 1000)
    if seconds < 60, do: gettext("{$s} s left", s: seconds), else: minutes(seconds)
  end

  def left(_run, _now), do: nil

  defp minutes(seconds), do: gettext("{$m} min left", m: div(seconds + 59, 60))

  @doc "The tone of a run's result: `:ok` at its bar, `:warn` under it, `:bad` when it could not run."
  @spec tone(map() | nil) :: :ok | :warn | :bad | :mute | :info
  def tone(nil), do: :mute
  def tone(%{state: :running}), do: :info
  def tone(%{state: :failed}), do: :bad
  def tone(%{state: :stopped}), do: :mute
  def tone(%{passed: true}), do: :ok
  def tone(_run), do: :warn

  @doc """
  A case's newest result, in a few words: how it did, or that it got worse, with what its check
  found ("Pass, at 1").
  """
  @spec case_result(map() | nil) :: String.t()
  def case_result(nil), do: gettext("Not run yet")
  def case_result(%{state: :no_result}), do: gettext("No result")
  def case_result(%{change: :broke} = result), do: with_short(gettext("Got worse"), result)
  def case_result(%{state: :pass} = result), do: with_short(gettext("Pass"), result)
  def case_result(%{state: :unsteady}), do: gettext("Unsteady")
  def case_result(result), do: with_short(gettext("Does not pass"), result)

  defp with_short(words, result) do
    case result.verdicts |> Verdict.deciding() |> Evals.short() do
      nil -> words
      short -> words <> ", " <> short
    end
  end

  @doc "The verdict that decided a case's newest result: its sentence and what it found, or nil."
  @spec verdict(map() | nil) :: Verdict.t() | nil
  def verdict(nil), do: nil
  def verdict(result), do: Verdict.deciding(result.verdicts)

  @doc "The tone of a case's newest result."
  @spec case_tone(map() | nil) :: :ok | :warn | :bad | :mute
  def case_tone(%{change: :broke}), do: :bad
  def case_tone(%{state: :pass}), do: :ok
  def case_tone(%{state: state}) when state in [:fail, :unsteady], do: :warn
  def case_tone(_none), do: :mute

  @doc "Where a case comes from."
  @spec origin(map()) :: String.t()
  def origin(%{origin: :plugin, input: %{"source" => source}}) when is_binary(source),
    do: gettext("A plugin, for {$source}", source: source)

  def origin(%{origin: :plugin}), do: gettext("A plugin")
  def origin(%{origin: :run}), do: gettext("From a run")
  def origin(_case), do: gettext("By hand")

  @doc "Who checks a case: a rule, a judge or a verifier, each once."
  @spec grader(map()) :: String.t()
  def grader(%{expect: expect}) do
    for %{"check" => key} <- expect,
        {:ok, check} <- [Plugins.fetch(:checks, key)],
        uniq: true do
      kind(Plugins.values(check).kind)
    end
    |> case do
      [] -> gettext("Not installed")
      kinds -> Enum.join(kinds, ", ")
    end
  end

  defp kind(:judge), do: gettext("Judge")
  defp kind(:verifier), do: gettext("Verifier")
  defp kind(_rule), do: gettext("Rule")

  @doc "A number between 0 and 1 as a percent with no decimals, or a dash."
  @spec share(float() | nil) :: String.t()
  def share(nil), do: "—"
  def share(value) when is_number(value), do: "#{round(value * 100)}%"

  @doc "A mean reciprocal rank with two decimals, or a dash."
  @spec mrr(float() | nil) :: String.t()
  def mrr(nil), do: "—"
  def mrr(value) when is_number(value), do: :erlang.float_to_binary(value / 1, decimals: 2)

  @doc "A run's time, in seconds under a minute."
  @spec time(integer() | nil) :: String.t()
  def time(nil), do: "—"
  def time(ms) when ms < 1000, do: gettext("{$ms} ms", ms: ms)
  def time(ms) when ms < 60_000, do: gettext("{$s} s", s: Float.round(ms / 1000, 1))
  def time(ms), do: gettext("{$m} min", m: div(ms, 60_000))
end
