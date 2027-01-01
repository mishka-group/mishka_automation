# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals do
  @moduledoc """
  Evals (#25, #328): suites of examples with known answers that say, before a person finds out,
  whether a part of Automation still does its work. This module is their one door for the rest of
  the app; it knows no part, and Knowledge's suite comes through it as an extension's would.

  ## The five slots

  | Slot | Behaviour | Event | It answers |
  |---|---|---|---|
  | Subject | `MishkaAutomation.Evals.Subject` | `"automation:eval:subjects"` | what is tested: an example in, an outcome out |
  | Source | `MishkaAutomation.Evals.Source` | `"automation:eval:sources"` | examples besides the ones people write |
  | Grader | `MishkaAutomation.Evals.Grader` | `"automation:checks"` | a `MishkaAutomation.Evals.Verdict` of an outcome |
  | Report | `MishkaAutomation.Evals.Report` | `"automation:eval:reports"` | the numbers and sentences of a run |
  | Gate | `MishkaAutomation.Evals.Gate` | `"automation:eval:gates"` | what a run means for a change that waits |

  Each is a kind of `MishkaAutomation.Plugins`: a module with a key, a label and its own options as
  a guarded_struct. A plugin that fails is named, on the verdict and in the log, and the run goes
  on. `docs/evals-plugins.md` is the guide, `MishkaAutomation.Test.Evals` the test kit.

  ## A run

  `MishkaAutomation.EvalSuite` holds what a site set, `ask/4`, `changed/2`, `ask_settings/0` and a full
  run of the site (`MishkaAutomation.EvalFullRun`) ask a run,
  and `MishkaAutomation.Evals.Runner` runs it: every example as often as the subject says, its checks,
  one result an example, the comparison with the last run that finished, the reports, the gates.
  The numbers are `MishkaAutomation.Evals.Numbers`, their words `MishkaAutomation.Evals.Sentences`.

  ## Settings

      config :mishka_automation, MishkaAutomation.Evals, debounce_seconds: 30
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalRun, EvalSuite, Events, Plugins}
  alias MishkaAutomation.Evals.{Example, Findings, Grader, Grading, OnModel, Subject, Verdict}
  alias MishkaAutomation.Evals.Example.Expected
  alias MishkaAutomation.Helpers.Chain

  @doc "The settings in force (see the moduledoc)."
  @spec settings() :: %{debounce_seconds: non_neg_integer()}
  def settings do
    env = Application.get_env(:mishka_automation, __MODULE__, [])
    %{debounce_seconds: Keyword.get(env, :debounce_seconds, 30)}
  end

  ## The parts

  @doc "The sources, reports or gates that serve `subject`: the ones that name it, or name none."
  @spec parts(:eval_sources | :eval_reports | :eval_gates, String.t()) :: [module()]
  def parts(kind, subject) do
    Enum.filter(Plugins.all(kind), fn module ->
      case Plugins.values(module).subjects do
        [] -> true
        subjects -> subject in subjects
      end
    end)
  end

  @doc """
  The draft each example of `suite` runs (`c:MishkaAutomation.Evals.Subject.of/2`), nil when its examples
  bring their own, or its subject is not installed.
  """
  @spec of(EvalSuite.t(), map()) :: {:ok, map()} | {:error, String.t()} | nil
  def of(suite, asked \\ %{}) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(subject, :of, 2) do
      subject.of(suite, asked)
    else
      _own -> nil
    end
  end

  @doc "What the examples of `subject` are called in a sentence: \"questions\"."
  @spec work(String.t()) :: String.t()
  def work(subject) do
    case Plugins.fetch(:eval_subjects, subject) do
      {:ok, module} -> translated(module.info().work)
      :error -> Subject.work()
    end
  end

  defp translated("work"), do: Subject.work()
  defp translated(work), do: work

  @doc """
  Why a run of `subject` ran, in words: `hand`, `changes`, `settings`, `night`, or the subject's
  own (`MishkaAutomation.Evals.Subject`, `reason/1`), which may also name one of these better.
  """
  @spec why(String.t(), String.t() | nil) :: String.t()
  def why(subject, why) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject),
         true <- function_exported?(module, :reason, 1),
         words when is_binary(words) <- module.reason(why) do
      words
    else
      _none -> why(why)
    end
  end

  defp why("hand"), do: gettext("By hand")
  defp why("case"), do: gettext("One case, by hand")
  defp why("changes"), do: gettext("What it tests changed")
  defp why("settings"), do: gettext("The settings changed")
  defp why("night"), do: gettext("Each night")
  defp why("tool"), do: gettext("A tool or its policy changed")
  defp why("plugin"), do: gettext("A plugin was updated")
  defp why("model"), do: gettext("On another model")
  defp why(_other), do: gettext("By the system")

  @doc "Whether every case of a suite of `subject` must pass, whatever its bar: one that `stops: [:everything]`, as \"Safety\"."
  @spec every_case?(String.t()) :: boolean()
  def every_case?(subject) do
    case Plugins.fetch(:eval_subjects, subject) do
      {:ok, module} -> Plugins.values(module).stops == [:everything]
      :error -> false
    end
  end

  @doc "The share of its cases, in percent, `suite` passes at."
  @spec bar(EvalSuite.t()) :: pos_integer()
  def bar(suite), do: if(every_case?(suite.subject), do: 100, else: suite.bar)

  ## A suite and its asks

  @doc """
  The suite of `subject` on `site_id`, made the first time it is asked for with the settings the
  subject gives it (`suite/0`). `:error` when the subject is not installed.
  """
  @spec suite(String.t(), String.t()) :: {:ok, EvalSuite.t()} | {:error, term()} | :error
  def suite(subject, site_id) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject) do
      EvalSuite
      |> Ash.Changeset.for_create(
        :provide,
        Map.merge(module.suite(), %{subject: subject, part: Plugins.values(module).part}),
        tenant: site_id,
        authorize?: false
      )
      |> Ash.create()
    end
  end

  @doc """
  The suite of `subject` on `site_id` as `actor` reads it (`MishkaAutomation.EvalSuite :of_subject`),
  with its reader, its examples' count, the run that runs now and its newest finished run (and who
  asked it), or nil when the site has none yet or `actor` may not read it. One read of the suite
  and one of each of those.
  """
  @spec read_suite(map(), String.t(), String.t()) :: EvalSuite.t() | nil
  def read_suite(actor, subject, site_id) do
    EvalSuite
    |> Ash.Query.for_read(:of_subject, %{subject: subject}, actor: actor, tenant: site_id)
    |> Ash.read_one()
    |> case do
      {:ok, suite} -> suite
      {:error, _error} -> nil
    end
  end

  @doc """
  The newest finished run of the suite of `subject` on `site_id` as `actor` reads it, with its
  counts alone; `{:ok, nil}` before it ran, or when `actor` may not read it. One read.
  """
  @spec last_run(map(), String.t(), String.t() | nil) :: {:ok, EvalRun.t() | nil}
  def last_run(_actor, _subject, nil), do: {:ok, nil}

  def last_run(actor, subject, site_id) do
    EvalRun
    |> Ash.Query.filter(state == :done and suite.subject == ^subject and suite.kind == :part)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id, :cases, :passing, :no_result, :passed, :bar, :finished_at])
    |> Ash.read_one(actor: actor, tenant: site_id)
    |> case do
      {:ok, run} -> {:ok, run}
      {:error, _error} -> {:ok, nil}
    end
  end

  @doc """
  Counts one change of what the suites of `subject` on `site_id` test, the ones people made too
  (`MishkaAutomation.EvalSuite :changed`), and queues the run of each `debounce_seconds` later once
  they reach its `after_changes`. One update, and nothing on a site with no suite.
  """
  @spec changed(String.t(), String.t()) :: :ok
  def changed(subject, site_id),
    do:
      EvalSuite
      |> Ash.Query.filter(subject == ^subject)
      |> asked(site_id, :changed, %{})

  @doc """
  Asks a run of the suite of `subject` on `site_id` for `why` (`hand`, `settings`, `night`, or a
  reason of the subject's own), to try `for` in place of what is live when given, and queues it
  `debounce_seconds` later. A run already asked keeps its reason. Nothing on a site with no suite.
  """
  @spec ask(String.t(), String.t(), String.t(), map() | nil) :: :ok
  def ask(subject, site_id, why, for \\ nil),
    do:
      EvalSuite
      |> Ash.Query.filter(subject == ^subject and kind == :part)
      |> asked(site_id, :asked, %{why: why, for: for})

  @doc """
  Asks `suite` one run that tries `for`, for `why` of `MishkaAutomation.Evals.Why`, with nobody asking:
  only while nothing else is asked of it, so what a person asked keeps its turn and its reason.
  """
  @spec ask_trial(EvalSuite.t(), String.t(), map()) :: :ok
  def ask_trial(suite, why, for),
    do:
      EvalSuite
      |> Ash.Query.filter(id == ^suite.id and is_nil(asked_at))
      |> asked(suite.site_id, :asked, %{why: why, for: for})

  @doc """
  Asks each of `suites`, of any site, one run for `why`, `debounce_seconds` later; one already asked keeps its
  reason. One update a site, and nothing for none.
  """
  @spec ask_all([EvalSuite.t()], String.t()) :: :ok
  def ask_all(suites, why) do
    for {site_id, suites} <- Enum.group_by(suites, & &1.site_id, & &1.id) do
      EvalSuite
      |> Ash.Query.filter(id in ^suites)
      |> asked(site_id, :asked, %{why: why})
    end

    :ok
  end

  defp asked(query, site_id, action, input) do
    %Ash.BulkResult{records: records} =
      Ash.bulk_update(query, action, input,
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        notify?: true,
        return_records?: true,
        return_errors?: true
      )

    for %{asked_at: %DateTime{}} = suite <- records || [], do: queue(suite)
    :ok
  end

  @doc """
  Queues the `:run` of `suite` `debounce_seconds` from now; a run already queued keeps its turn.
  """
  @spec queue(EvalSuite.t()) :: :ok
  def queue(suite) do
    AshOban.run_trigger(suite, :run,
      tenant: suite.site_id,
      schedule_in: settings().debounce_seconds
    )

    :ok
  end

  @doc """
  Asks the run of the suite `suite_id` whose turn it is in `full` (`MishkaAutomation.EvalFullRun`) and
  queues it at once. It keeps the reason of a run asked before, reads as the person who started the
  full run when it reads as nobody yet, and names the full run on the run it makes. One update.
  """
  @spec ask_suite(String.t(), struct()) :: :ok
  def ask_suite(suite_id, full) do
    %Ash.BulkResult{records: records} =
      EvalSuite
      |> Ash.Query.filter(id == ^suite_id)
      |> Ash.bulk_update(
        :asked,
        %{why: full.why, full_run_id: full.id, by_id: full.by_id, for: asked_for(suite_id, full)},
        tenant: full.site_id,
        authorize?: false,
        strategy: :atomic,
        notify?: true,
        return_records?: true,
        return_errors?: true
      )

    for suite <- records || [] do
      AshOban.run_trigger(suite, :run,
        tenant: suite.site_id,
        replace: [scheduled: [:scheduled_at]]
      )
    end

    :ok
  end

  # The trial of a model is worked out for each suite as its turn comes: what its workflow runs by then. A
  # suite that has nothing to try ends its turn with why.
  defp asked_for(suite_id, %{why: "model", asked_for: %{"model" => model} = tried} = full) do
    suite = Ash.get!(EvalSuite, suite_id, tenant: full.site_id, authorize?: false)
    share = if(tried["share"] == "fifth", do: :fifth)

    case OnModel.asking(suite, model, job: tried["job"], share: share) do
      {:ok, asked} -> Map.put(asked, "cap", tried["cap"])
      {:error, sentence} -> Map.put(tried, "refused", sentence)
    end
  end

  defp asked_for(_suite_id, _full), do: nil

  @doc """
  Asks a run of every suite of every site that runs by itself and whose last run read with other
  settings than the ones in force (the subject's `settings_key/0`). One update a subject that has
  a key; their job's scheduler starts them.
  """
  @spec ask_settings() :: :ok
  def ask_settings do
    for module <- Plugins.all(:eval_subjects),
        key = settings_key(module),
        subject = Plugins.key(module) do
      EvalSuite
      |> Ash.Query.filter(
        subject == ^subject and runs_on != :hand and not is_nil(settings_key) and
          settings_key != ^key and not rests?
      )
      |> ask_each("settings")
    end

    :ok
  end

  defp ask_each(query, why) do
    %Ash.BulkResult{status: :success} =
      query
      |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
      |> Ash.bulk_update(:asked, %{why: why},
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true,
        notify?: true
      )

    :ok
  end

  @doc "The key of the settings `subject` reads with on this node, or nil when it has none."
  @spec settings_key(module()) :: String.t() | nil
  def settings_key(subject),
    do: if(function_exported?(subject, :settings_key, 0), do: subject.settings_key())

  @doc """
  Tells `subject` that `run` is over, so work of it that still goes on elsewhere is for nobody
  (`c:MishkaAutomation.Evals.Subject.dropped/1`).
  """
  @spec dropped(EvalRun.t(), String.t()) :: :ok
  def dropped(run, subject) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject),
         true <- function_exported?(module, :dropped, 1) do
      Chain.attempt(Events.eval_subjects(), module, fn -> module.dropped(run) end, &(&1 == :ok))
    end

    :ok
  end

  ## What a run says

  @doc """
  What the reports say of `run`, a run of `suite` that ended, by the report's key: the sentences a
  page shows, in the reader's language. No query: a run keeps the numbers.
  """
  @spec said(EvalRun.t(), EvalSuite.t()) :: %{String.t() => [String.t()]}
  def said(run, suite) do
    for report <- parts(:eval_reports, suite.subject),
        key = Plugins.key(report),
        kept = run.report[key],
        function_exported?(report, :say, 2),
        into: %{} do
      ask = fn -> report.say(kept, %{run: run, suite: suite}) end

      case Chain.attempt(Events.eval_reports(), report, ask, &is_list/1) do
        {:ok, sentences} -> {key, sentences}
        :failed -> {key, []}
      end
    end
  end

  ## What a run may cost

  @doc """
  The most a run of `suite` may cost, in US dollars: each of its examples at its dearest, as often as it
  is tried, held to the suite's cap. `:unpriced` when the price of a model it asks isn't known
  (`unpriced` of `c:MishkaAutomation.Evals.Subject.rehearsed/2`), so nobody reads the sum as all of it.
  Nil for a suite that asks no model, has no example or cannot run now. One read of its examples, and what its subject reads
  (`c:MishkaAutomation.Evals.Subject.rehearsed/2`).
  """
  @spec at_most(EvalSuite.t()) :: Decimal.t() | :unpriced | nil
  def at_most(suite) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(subject, :rehearsed, 2),
         [_first | _rest] = examples <- examples(suite),
         {:ok, state} <- subject.rehearsed(suite, %{}),
         ready = ready(suite, subject, state, examples),
         read = Enum.map(examples, &{&1, graded(&1, ready)}),
         [] <- Map.get(state, :unpriced, []) ++ Enum.flat_map(read, &unpriced/1) do
      read
      |> Enum.reduce(Decimal.new(0), fn {example, checks}, sum ->
        checks
        |> Grading.worst()
        |> Decimal.add(subject.worst(example, state))
        |> Decimal.add(sum)
      end)
      |> Decimal.mult(suite.tries || Plugins.values(subject).tries)
      |> capped(suite.cap)
    else
      [_model | _others] -> :unpriced
      _none -> nil
    end
  end

  defp graded(example, ready), do: Enum.map(example.expect, &Grading.ready(&1, ready))
  defp unpriced({_example, checks}), do: Grading.unpriced(checks)

  defp ready(suite, subject, state, examples) do
    examples
    |> Enum.flat_map(& &1.expect)
    |> Grading.prepared(%{
      site_id: suite.site_id,
      suite_id: suite.id,
      writers: writers(subject, state)
    })
  end

  @doc "The ids of the models that write what `subject` hands its checks, out of its prepared `state`."
  @spec writers(module(), term()) :: [String.t()]
  def writers(subject, state),
    do: if(function_exported?(subject, :writers, 1), do: subject.writers(state), else: [])

  defp examples(suite) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id and is_nil(wrong_at))
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Enum.map(&Example.of/1)
  end

  defp capped(sum, nil), do: sum
  defp capped(sum, cap), do: Decimal.min(sum, cap)

  ## What an example says

  @doc "What an example of `subject` asks, in the one line a list shows; \"\" when it cannot say."
  @spec asks(String.t(), map()) :: String.t()
  def asks(subject, input) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject),
         true <- function_exported?(module, :asks, 1) do
      module.asks(input)
    else
      _none -> ""
    end
  end

  @doc "Where an example of `subject` is asked, as `context.actor` may read it, or nil."
  @spec place(String.t(), map(), map()) :: String.t() | nil
  def place(subject, input, context) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject),
         true <- function_exported?(module, :place, 2) do
      module.place(input, context)
    else
      _none -> nil
    end
  end

  @doc """
  The checks of an example, from its row's `expect`: each one's key, its label and what a good
  answer has by it, in a sentence. A check that is not installed says so.
  """
  @spec checks([map()]) :: [%{key: String.t(), label: String.t(), expects: String.t()}]
  def checks(expect) do
    for %{check: key, options: given} <- Enum.map(expect, &Expected.load/1) do
      with {:ok, grader} <- Plugins.fetch(:checks, key),
           {:ok, options} <- Grader.options(grader, given) do
        named = Findings.name(%{"check" => key, "options" => given})
        %{key: key, label: named, expects: Grader.expects(grader, options)}
      else
        _none ->
          %{key: key, label: key, expects: gettext("This check is not installed now.")}
      end
    end
  end

  @doc """
  What the checks of `cases` name (`MishkaAutomation.EvalCase`s with their `expect`), by the case's
  id: the titles of the notes a question must bring back, as `actor` may read them. A case whose
  checks name nothing is not here. One read a kind of check and a site.
  """
  @spec named([EvalCase.t()], map()) :: %{String.t() => [String.t()]}
  def named(cases, actor) do
    cases
    |> Enum.flat_map(&naming/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {{grader, site_id}, asked} ->
      {ids, options} = Enum.unzip(asked)
      Enum.zip(ids, names(grader, options, %{actor: actor, site_id: site_id}))
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, names} -> {id, names |> Enum.concat() |> Enum.uniq()} end)
  end

  defp naming(kase) do
    for %{check: key, options: given} <- Enum.map(kase.expect, &Expected.load/1),
        {:ok, grader} <- [Plugins.fetch(:checks, key)],
        function_exported?(grader, :names, 2),
        {:ok, options} <- [Grader.options(grader, given)],
        do: {{grader, kase.site_id}, {kase.id, options}}
  end

  defp names(grader, options, context) do
    name = fn -> grader.names(options, context) end

    case Chain.attempt(
           Events.checks(),
           grader,
           name,
           &(is_list(&1) and length(&1) == length(options))
         ) do
      {:ok, names} -> names
      :failed -> Enum.map(options, fn _none -> [] end)
    end
  end

  @doc """
  What puts right why `suite` cannot be checked now, as its subject says it: the words of a button
  and the page it opens, or nil when a new run is what to press.
  """
  @spec remedy(EvalSuite.t()) :: %{label: String.t(), path: String.t()} | nil
  def remedy(suite) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(module, :remedy, 1) do
      module.remedy(suite)
    else
      _none -> nil
    end
  end

  @doc "What decided a result, in two or three words of its check (\"at 5\"), or nil."
  @spec short(Verdict.t() | nil) :: String.t() | nil
  def short(nil), do: nil

  def short(verdict) do
    case Plugins.fetch(:checks, verdict.check) do
      {:ok, grader} -> Grader.short(grader, verdict)
      :error -> nil
    end
  end
end
