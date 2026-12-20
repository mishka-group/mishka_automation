# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Words do
  @moduledoc """
  The words of an eval suite's page and of its pill on Knowledge (#69, #242): why a run ran,
  what a failure stops, when it runs, a run's result and a case's, each in the design's words.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "Why a run ran."
  @spec why(atom()) :: String.t()
  def why(:hand), do: gettext("By hand")
  def why(:notes), do: gettext("Notes were added")
  def why(:space), do: gettext("Before a new model goes live")
  def why(:model), do: gettext("A new model went live")
  def why(:settings), do: gettext("The search settings changed")
  def why(:night), do: gettext("Each night")
  def why(_other), do: gettext("By the system")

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

  @doc "The share of a run's cases that pass, in percent, or nil before it has any."
  @spec percent(map() | nil) :: non_neg_integer() | nil
  def percent(%{cases: cases, passing: passing}) when is_integer(cases) and cases > 0,
    do: div(passing * 100, cases)

  def percent(_run), do: nil

  @doc ~s(A run's result as its pill shows it: "37 of 40 pass", or what stopped it.)
  @spec result(map()) :: String.t()
  def result(%{state: :running}), do: gettext("Running…")
  def result(%{state: :failed}), do: gettext("Could not run")

  def result(%{passing: passing, cases: cases}),
    do: gettext("{$passing} of {$cases} pass", passing: passing, cases: cases)

  @doc "The tone of a run's result: `:ok` at its bar, `:warn` under it, `:bad` when it could not run."
  @spec tone(map() | nil) :: :ok | :warn | :bad | :mute | :info
  def tone(nil), do: :mute
  def tone(%{state: :running}), do: :info
  def tone(%{state: :failed}), do: :bad
  def tone(%{passed: true}), do: :ok
  def tone(_run), do: :warn

  @doc "A case's newest result, in words."
  @spec case_result(map() | nil) :: String.t()
  def case_result(%{state: :pass, rank: rank}), do: gettext("Pass, at {$rank}", rank: rank)
  def case_result(%{state: :worse, rank: nil}), do: gettext("Got worse, not found")
  def case_result(%{state: :worse, rank: rank}), do: gettext("Got worse, at {$rank}", rank: rank)
  def case_result(%{state: :fail, rank: nil}), do: gettext("Fails, not found")
  def case_result(%{state: :fail, rank: rank}), do: gettext("Fails, at {$rank}", rank: rank)
  def case_result(_none), do: gettext("Not run yet")

  @doc "Where a case's note came in its newest result, by its title when the result keeps it."
  @spec expected(map()) :: String.t()
  def expected(%{rank: 1, top: [title | _]}), do: gettext("{$title} came first.", title: title)

  def expected(%{rank: rank, top: top}) when is_integer(rank) and length(top) >= rank,
    do: gettext("{$title} came at {$rank}.", title: Enum.at(top, rank - 1), rank: rank)

  def expected(%{rank: rank}) when is_integer(rank),
    do: gettext("Its note came at {$rank}.", rank: rank)

  def expected(_result), do: gettext("Its note did not come back in the first ten hits.")

  @doc "The tone of a case's newest result."
  @spec case_tone(map() | nil) :: :ok | :warn | :bad | :mute
  def case_tone(%{state: :pass}), do: :ok
  def case_tone(%{state: :worse}), do: :bad
  def case_tone(%{state: :fail}), do: :warn
  def case_tone(_none), do: :mute

  @doc "Where a case comes from."
  @spec origin(map()) :: String.t()
  def origin(%{origin: :plugin, source: source}) when is_binary(source),
    do: gettext("A plugin, for {$source}", source: source)

  def origin(%{origin: :plugin}), do: gettext("A plugin")
  def origin(%{origin: :run}), do: gettext("From a run")
  def origin(_case), do: gettext("By hand")

  @doc "The grader of a case."
  @spec grader(atom()) :: String.t()
  def grader(:judge), do: gettext("Judge")
  def grader(:verifier), do: gettext("Verifier")
  def grader(_rule), do: gettext("Rule")

  @doc "What a Knowledge case expects, in one line."
  @spec rule(map()) :: String.t()
  def rule(%{within: within}),
    do: gettext("An expected note is in the first {$n} results", n: within)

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
