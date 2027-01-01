# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Words do
  @moduledoc """
  The words of the Evals page (#329) and of an eval suite's page (#69, #242, #328): what a failure stops, when it runs, a run's
  result and a case's, each in the design's words. They know no subject: what a case asks and what
  a check found come from the subject and the check (`MishkaAutomation.Evals`), and every share, range
  and comparison from the reports a run kept (`said/2`), whose words are
  `MishkaAutomation.Evals.Sentences`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{EvalRun, Evals, EvalSuite, Plugins}
  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.{Numbers, Runner, Sentences, Verdict}
  alias MishkaAutomationWeb.Design
  alias MishkaCmsCore.Localized

  @first ["range", "comparison"]

  @doc "The name of a part of Automation, as the chip of a suite's row says it (#69)."
  @spec part(atom()) :: String.t()
  def part(:steps), do: gettext("Workflow steps")
  def part(:tools), do: gettext("Agents and tools")
  def part(:bots), do: gettext("Bots")
  def part(:knowledge), do: gettext("Knowledge")
  def part(:hub), do: gettext("MCP hub")
  def part(:coding), do: gettext("Coding agents")
  def part(:checks), do: gettext("Checks and judges")
  def part(:builder), do: gettext("Builder assistant")
  def part(:safety), do: gettext("Safety")

  @doc "The parts whose name holds `word`: what the search of the Evals page reads besides a suite's own words."
  @spec parts_named(String.t()) :: [atom()]
  def parts_named(word) do
    word = String.downcase(word)
    Enum.filter(EvalSuite.parts(), &(&1 |> part() |> String.downcase() |> String.contains?(word)))
  end

  @doc """
  Why "Run it now" of `suite` can't be pressed, on its own page and on its workflow's Checks tab; nil
  when it can. A suite read with `:rests?` alone says that its workflow is archived.
  """
  @spec cannot(map()) :: String.t() | nil
  def cannot(%{current_run: %EvalRun{}}), do: gettext("It is running")
  def cannot(%{unready: %{gone?: true}}), do: gettext("It is not installed")
  def cannot(%{unready: %{why: why}}), do: gettext("It cannot be checked: {$why}", why: why)

  def cannot(%{rests?: true}),
    do: gettext("It cannot be checked: {$why}", why: gettext("its workflow is archived"))

  def cannot(%{cases_count: 0}), do: gettext("It has no case to run")
  def cannot(%{asked_at: %DateTime{}}), do: gettext("It waits its turn")
  def cannot(_ready), do: nil

  @doc """
  What the Passing column of a suite's row says (#329): the share of its last finished run, or a
  word, and the line under it, which leads with its counts ("37 of 40, steady"), with their tone. A share is floored, so 100% is every example, and
  is said only of the examples that gave a result. What was not checked is never `:ok`.

  `suite` is a row of `MishkaAutomation.EvalSuite :overview`.
  """
  @spec passing(map()) :: %{share: String.t(), line: String.t(), tone: :ok | :warn | :mute}
  def passing(%{unready: %{gone?: true}}), do: none(gettext("n/a"), gettext("not installed"))

  def passing(%{last_run: nil, cases_count: 0}),
    do: none(gettext("n/a"), gettext("no example yet"))

  def passing(%{cases_count: 0}), do: none(gettext("n/a"), gettext("no example left"))
  def passing(%{unready: %{why: why}}), do: none(gettext("Not checked"), why)

  def passing(%{could_not: why}) when is_binary(why),
    do: none(gettext("Not checked"), gettext("could not run"))

  def passing(%{last_run: nil}), do: none(gettext("not run"), gettext("run it once"))

  def passing(%{last_run: %{cases: cases, no_result: cases}}),
    do: none(gettext("No result"), gettext("run it again"))

  def passing(%{last_run: run}) do
    counted = run.cases - run.no_result
    {tone, line} = how(run, counted)
    %{share: gettext("{$share}%", share: div(run.passing * 100, counted)), line: line, tone: tone}
  end

  defp none(share, line), do: %{share: share, line: line, tone: :mute}

  defp how(%{worse: worse} = run, counted) when worse > 0,
    do: {:warn, gettext("{$counts}, {$count} got worse", counts: of(run, counted), count: worse)}

  defp how(%{under_bar: true} = run, counted) do
    {_low, high} = Numbers.range(run.passing, counted)

    case high * 100 < run.bar do
      true ->
        {:warn, gettext("{$counts}, needs {$bar}%", counts: of(run, counted), bar: run.bar)}

      false ->
        {:warn, gettext("{$counts}, not proven", counts: of(run, counted))}
    end
  end

  defp how(%{no_result: none, passed: passed} = run, counted) when none > 0 and passed != true,
    do:
      {:warn,
       gettext("{$counts}, {$count} gave no result", counts: of(run, counted), count: none)}

  defp how(run, counted), do: {:ok, gettext("{$counts}, steady", counts: of(run, counted))}

  defp of(run, counted), do: gettext("{$n} of {$of}", n: run.passing, of: counted)

  @doc ~s(Who ships the examples of a suite, from the key of their source: "mishka_blog".)
  @spec shipper(String.t() | nil) :: String.t() | nil
  def shipper(nil), do: nil
  def shipper(source), do: source |> String.split(".") |> hd()

  @doc """
  What `passing` of `of` is as a share, floored so that only every one is 100%.

      iex> MishkaAutomationWeb.Evals.Words.floored(397, 412)
      "96%"
      iex> MishkaAutomationWeb.Evals.Words.floored(0, 0)
      nil
  """
  @spec floored(non_neg_integer(), non_neg_integer()) :: String.t() | nil
  def floored(_passing, 0), do: nil
  def floored(passing, of), do: "#{div(passing * 100, of)}%"

  @doc "What a failure stops."
  @spec stops(atom()) :: String.t()
  def stops(:nothing), do: gettext("Nothing, it warns")
  def stops(:space), do: gettext("A new model going live")
  def stops(:publish), do: gettext("A publish")
  def stops(:level), do: gettext("A level raise")
  def stops(:prompt), do: gettext("A prompt version")
  def stops(:everything), do: gettext("New jobs and publishes with that model")
  def stops(_other), do: gettext("Nothing, it warns")

  @doc ~s(What the night and "Run every suite" leave out: "Safety" asks a model only when a person presses it.)
  @spec by_hand() :: String.t()
  def by_hand, do: gettext("Safety is not in it: it runs when you press it.")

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

  def result(%{why: why, state: :apart} = run) when is_aside(why),
    do: result(%{run | why: nil, state: :done})

  def result(%{state: :apart, unsteady: 1}), do: gettext("One case: unsteady")
  def result(%{state: :apart, passing: 1}), do: gettext("One case: it passes")
  def result(%{state: :apart}), do: gettext("One case: it does not pass")

  def result(%{passing: passing, cases: cases, no_result: none}),
    do: gettext("{$passing} of {$cases} pass", passing: passing, cases: cases - none)

  @doc """
  What a night says that asked no model, as nothing changed since its answers were given
  (`MishkaAutomation.Evals.Runner`, "What it reuses"); nil of every other run.
  """
  @spec kept(map()) :: String.t() | nil
  def kept(%{
        why: "night",
        state: :done,
        cases: cases,
        reused: cases,
        reused_from: %DateTime{} = from
      }),
      do:
        gettext("Nothing changed since {$day}. The last result is kept.",
          day: Localized.date(from, :EEEE)
        )

  def kept(_run), do: nil

  @doc """
  How many examples of those with a result passed, and how many gave none, from the counts a version
  keeps (`MishkaAutomation.Evals.Publish.kept/2`): the counts its run says (`result/1`).

      iex> kept = %{"passing" => 3, "cases" => 4, "no_result" => 0}
      iex> kept |> MishkaAutomationWeb.Evals.Words.passed() |> unmarked()
      "3 of 4 passed"
      iex> kept = %{"passing" => 0, "cases" => 4, "no_result" => 3}
      iex> kept |> MishkaAutomationWeb.Evals.Words.passed() |> unmarked()
      "0 of 1 passed, 3 gave no result"
  """
  @spec passed(%{optional(String.t()) => term()}) :: String.t()
  def passed(%{"cases" => cases, "no_result" => cases}), do: gettext("none gave a result")

  def passed(%{"passing" => passing, "cases" => cases, "no_result" => none}) when none > 0,
    do:
      gettext("{$passed} of {$total} passed, {$none} gave no result",
        passed: passing,
        total: cases - none,
        none: none
      )

  def passed(%{"passing" => passing, "cases" => cases}),
    do: gettext("{$passed} of {$total} passed", passed: passing, total: cases)

  @doc """
  What `suite` says of an example that was run by itself after its last full run, whose result the
  suite's own does not count; nil when none was, or when the runs are not loaded.
  """
  @spec alone(map()) :: String.t() | nil
  def alone(%{alone_run: %{state: :apart, finished_at: at} = run, last_run: %{finished_at: last}}) do
    if DateTime.after?(at, last), do: since(run)
  end

  def alone(_suite), do: nil

  defp since(%{unsteady: 1}), do: gettext("One case was run by itself since, and is unsteady.")
  defp since(%{passing: 1}), do: gettext("One case was run by itself since, and passes.")
  defp since(%{no_result: 1}), do: gettext("One case was run by itself since, with no result.")
  defp since(_run), do: gettext("One case was run by itself since, and does not pass.")

  @doc "The counts behind a run's share, as the tip of its row says them; nil for none."
  @spec counts(map() | nil) :: String.t() | nil
  def counts(nil), do: nil
  def counts(run), do: result(run)

  @doc """
  The pill of a run that ended (\"Latest run\", design board Evals): passed, how many of its cases
  pass, stopped, or not checked when none gave a result. Only a run at its bar with nothing worse
  than before is green.
  """
  @spec pill(map()) :: map()
  def pill(run) do
    {tone, label} = ended(run)
    tone |> Design.tone() |> Map.merge(%{label: label, pulse: nil})
  end

  defp ended(%{state: :apart} = run), do: {:mute, result(run)}
  defp ended(%{state: :stopped}), do: {:mute, gettext("Stopped")}
  defp ended(%{state: :failed}), do: {:mute, gettext("Not checked")}
  defp ended(%{cases: cases, no_result: cases}), do: {:mute, gettext("Not checked")}
  defp ended(%{passed: true, worse: 0}), do: {:ok, gettext("Passed")}

  defp ended(run),
    do:
      {:warn,
       gettext("{$passing} of {$cases}", passing: run.passing, cases: run.cases - run.no_result)}

  @doc """
  What the reports say of `run`, a run of `suite` that ended, as the sentences a page shows: how
  often it works and what changed first, then the rest.
  """
  @spec said(map(), map()) :: [String.t()]
  def said(run, suite) do
    said = Evals.said(run, suite)
    first = Enum.flat_map(@first, &Map.get(said, &1, []))
    rest = said |> Map.drop(@first) |> Enum.sort() |> Enum.flat_map(&elem(&1, 1))
    ran(run) ++ first ++ rest ++ paid(run)
  end

  defp ran(run), do: run |> Sentences.ended_early() |> List.wrap()

  # What the run took: only for one that paid a model.
  defp paid(%{cost: %Decimal{} = cost} = run),
    do: [gettext("It took {$time} and cost {$cost}.", time: time(run.ms), cost: cost(cost))]

  defp paid(_free), do: []

  @doc """
  What a run that did not reach its end tried, from its kept results: how many of its cases, and
  how many of those pass. A run that could not begin says that nothing was tried.
  """
  @spec tried(map(), [map()]) :: String.t()
  def tried(_run, []), do: gettext("No case was tried, so nothing of it counts.")

  def tried(run, results) do
    counted = Enum.reject(results, &(&1.state == :no_result))

    gettext("It tried {$tried} of its {$cases} cases before it ended: {$passing} of {$of} pass.",
      tried: length(results),
      cases: run.cases,
      passing: Enum.count(counted, & &1.passed),
      of: length(counted)
    )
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

  @doc "The tone of a run's result: `:ok` at its bar, `:warn` under it or when a case got worse, `:bad` when it could not run."
  @spec tone(map() | nil) :: :ok | :warn | :bad | :mute | :info
  def tone(nil), do: :mute
  def tone(%{state: :running}), do: :info
  def tone(%{state: :failed}), do: :bad
  def tone(%{state: state}) when state in [:stopped, :apart], do: :mute
  def tone(%{passed: true, worse: worse}) when worse > 0, do: :warn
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
  def case_result(%{state: :unsteady} = result), do: unsteady(result)
  def case_result(result), do: with_short(gettext("Does not pass"), result)

  # A table reads no tries, only what each check said of each: the same count.
  defp unsteady(%{verdicts: [_first | _rest] = verdicts}) do
    tries =
      verdicts
      |> Enum.map(&Verdict.load/1)
      |> Enum.group_by(& &1.try)
      |> Enum.map(fn {_try, verdicts} -> Runner.status(verdicts) end)

    case Enum.count(tries, &(&1 == :pass)) do
      # Kept while a rule that may fail still counted.
      passing when passing in [0, length(tries)] ->
        gettext("Unsteady")

      passing ->
        gettext("Unsteady ({$passing} of {$tries})", passing: passing, tries: length(tries))
    end
  end

  defp unsteady(_result), do: gettext("Unsteady")

  @doc "How one try went."
  @spec try_result(String.t() | nil) :: String.t()
  def try_result("pass"), do: gettext("Passed")
  def try_result("fail"), do: gettext("Does not pass")
  def try_result(_none), do: gettext("No result")

  @doc """
  How a case did in its last runs, from how often it stood in each state.

      iex> MishkaAutomationWeb.Evals.Words.history(%{pass: 7, fail: 3}) |> unmarked()
      "7 passed, 3 did not"
      iex> MishkaAutomationWeb.Evals.Words.history(%{})
      "never ran"
  """
  @spec history(%{optional(atom()) => pos_integer()}) :: String.t()
  def history(states) do
    [:pass, :fail, :unsteady, :no_result]
    |> Enum.filter(&states[&1])
    |> Enum.map(&stood(&1, states[&1]))
    |> case do
      [] -> gettext("never ran")
      words -> Enum.join(words, ", ")
    end
  end

  defp stood(:pass, count), do: gettext("{$count} passed", count: count)
  defp stood(:fail, count), do: gettext("{$count} did not", count: count)
  defp stood(:unsteady, count), do: gettext("{$count} unsteady", count: count)
  defp stood(:no_result, count), do: gettext("{$count} with no result", count: count)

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

  @doc "Where a case comes from; one the development seed wrote is a sample, whoever may change it."
  @spec origin(map()) :: String.t()
  def origin(%{origin: :hand, source: "samples"}), do: gettext("A sample")

  def origin(%{origin: :plugin, input: %{"source" => source}}) when is_binary(source),
    do: gettext("A plugin, for {$source}", source: source)

  def origin(%{origin: :plugin, source: key}) when is_binary(key), do: source(key)
  def origin(%{origin: :plugin}), do: gettext("A plugin")
  def origin(%{origin: :run}), do: gettext("From a run")
  def origin(%{source: "workflow.template"}), do: gettext("Its template")
  def origin(_case), do: gettext("By hand")

  @doc "The name of the source `key` of cases (`MishkaAutomation.Evals.Source`), or the key when it is not installed."
  @spec source(String.t()) :: String.t()
  def source(key) do
    case Plugins.fetch(:eval_sources, key) do
      {:ok, source} -> Plugins.values(source).label
      :error -> key
    end
  end

  @doc "Why a run waits to be read (`MishkaAutomation.EvalCandidate`)."
  @spec waits(map()) :: String.t()
  def waits(%{why: :rejected}), do: gettext("A person refused it")
  def waits(%{why: :changes}), do: gettext("A person sent it back")
  def waits(%{why: :check}), do: gettext("A check found something in it")
  def waits(%{why: :picked}), do: gettext("Approved, picked at random")
  def waits(_candidate), do: gettext("One of its runs")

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

  @doc "What a run cost, `$0.00` when no model was asked."
  @spec cost(Decimal.t() | nil) :: String.t()
  def cost(nil), do: cost(Decimal.new(0))
  def cost(cost), do: MishkaAutomation.Spend.Words.cost(cost, 0)

  @doc "What stands where a cost would, for a model whose price nobody knows."
  @spec unpriced() :: String.t()
  def unpriced, do: gettext("What it costs isn't known: a model it asks has no price.")

  @doc "A run's time, in seconds under a minute."
  @spec time(integer() | nil) :: String.t()
  def time(nil), do: "—"
  def time(ms) when ms < 1000, do: gettext("{$ms} ms", ms: ms)
  def time(ms) when ms < 60_000, do: gettext("{$s} s", s: Float.round(ms / 1000, 1))
  def time(ms), do: gettext("{$m} min", m: div(ms, 60_000))
end
