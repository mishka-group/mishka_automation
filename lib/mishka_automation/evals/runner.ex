# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Runner do
  @moduledoc """
  Runs a `MishkaAutomation.EvalSuite`, whatever it tests (#328): the change of its `:run` action,
  which its job calls (queue `knowledge_eval`, one job a suite at a time). It owns the tries, the
  time limits, what is kept, what is reused, the comparison and the cost; the subject, the checks,
  the reports and the gates are plugins (`MishkaAutomation.Evals`), and one that fails is named in a
  verdict and never ends the run.

  ## A run

    1. **Prepare.** The subject makes ready what its tries need and says which `version` is tested.
       A sentence instead ends the run as failed.
    2. **Begin.** The sources' examples are kept in step (`MishkaAutomation.Evals.Shipped`), the
       run is written and takes the suite's ask in one transaction, and the newest run that was
       done becomes the one it is compared with.
    3. **Try.** Each example is tried as often as the subject says, `at_once` tries at a time, each
       in a process of its own that is ended after `seconds`. Its checks read the outcome. A try
       fails when a check fails, has no result when one could not be judged, and passes otherwise;
       an example passes when every try passes, is unsteady when some do. An example whose first try
       fetches something for the others (`c:MishkaAutomation.Evals.Subject.first_alone?/2`) is tried
       once first and keeps it.
    4. **Keep.** Results are written 20 at a time or every two seconds, whichever is first, with the
       run's progress in the same transaction. That write is also where a run learns that a person
       stopped it: a run that does not run any more takes no result.
    5. **Finish.** One read of the results gives the counts, the reports and the gates, kept in one
       update; then the gates act, and the full run it is one of (`MishkaAutomation.EvalFullRun`)
       asks its next suite.

  ## It goes on

  A job works at most one slice (`MishkaAutomation.Engine.Limits`), then asks for its next turn, so a
  suite of hours never meets Oban's rescue. A server that stops cuts the job in time
  (`MishkaAutomation.Engine.Restart`) and the next one goes on at once. A job that died, or a node that went away, leaves the
  run `:running`: the next job prepares again and runs only the examples with no result. When what
  is tested is another version by then, the run ends as stopped and a new one begins for the same
  reason, so no run mixes two versions.

  Work that takes longer than a try (`waits` of `MishkaAutomation.Evals.Subject`) is not waited for in the job:
  the run keeps which examples have work on (`about.waiting`), asks for its next turn when the subject said, and
  asks those first then. When it ends, the subject hears that nobody waits any more
  (`c:MishkaAutomation.Evals.Subject.dropped/1`).

  ## What it reuses

  A subject that is `repeatable` gives the same version of an example the same result, so an
  example with the same input, the same checks and the same number of tries as in the last done run
  of the same version keeps that verdict (`reused_id`) and is not asked again.

  A night of any other subject asks nothing when nothing changed since the last done run: the version,
  what each step's model is sent (`about.mark`), every example, every check with its version, the
  tries. It asks all the same once an answer is seven days old (`MishkaAutomation.Evals.Night.stale_days/0`), since
  a provider can change a model behind its name, and when an example has no result.

  ## What a person tries before they use it

  A run asked for a draft before its publish, for another model or for a skill's draft version
  (`MishkaAutomation.Evals.Why`) puts
  each example beside its newest answer of the version that is live, wherever that was given, by the
  fingerprint of what the models were sent. The ones that version was not asked yet are asked first, in
  a run of their own (`baseline`), and the one that tries follows in the same job, with what is left of the
  cap. An example that passed through no changed step keeps its answer. Neither run is its suite's own
  result (`:apart`); a publish makes the run of its draft that.

  ## What it may cost

  A suite with a `cap` asks a few examples at a time: only as many as the room left holds at their
  worst (`c:MishkaAutomation.Evals.Subject.worst/2`), those that did not pass last time first, then the
  newest. When not one more fits, the run ends as done with the rest counted in `left_out`, so it
  never costs more than its cap. A run that pays a model is also held to what the site's month has left
  (`MishkaAutomation.Evals.Month`).

  ## Queries

  To begin: the suite's run that runs, the subject's own, the examples, the last done run and its
  results, and two writes. For every 20 examples or two seconds: three (the run's progress, the
  examples still there, one insert). To finish: one read, one update. The subject's and the checks' own come on
  top. One more write for each example that keeps something new. `test/mishka_automation/evals/scale_test.exs` holds it on 500 examples with three tries.

  ## Telemetry

  The span the subject names (`[:mishka_cms, :automation_evals, :run]` unless it does): start
  metadata `site_id`, `suite_id`, `subject` and `why`; stop measurements `cases` and `passing` with
  what the subject measured, and metadata `outcome` (`:passed`, `:below`, `:failed`, `:stopped`,
  `:later` for a slice with more to do). Never an input or an outcome.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.{Limits, Restart}
  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, Evals, EvalSuite, Events, Plugins}

  alias MishkaAutomation.Evals.{
    AfterChange,
    Beside,
    Comparison,
    Example,
    FullRuns,
    Gate,
    Gates,
    Grading,
    JudgeRules,
    Kept,
    Month,
    Night,
    OnModel,
    Sealed,
    Shipped,
    Subject,
    Tally,
    Verdict
  }

  alias MishkaAutomation.Helpers.Chain
  alias MishkaAutomation.Settings.SiteLimits

  @tasks MishkaAutomation.Evals.Tasks
  # A try that ended before its subject said anything: what it asked stays open.
  @open %{cost: nil, unpriced: false, open: true}
  @batch 20
  @every 2_000
  @failure 500
  # Asked since what an answer rests on changed, so no answer of before is taken.
  @anew ~w(case tool plugin)

  defguardp goes_on(run)
            when run.why in ["night", "model"] and run.state in [:done, :apart] and
                   run.reused < run.cases

  @doc "The supervisor of the tries."
  @spec tasks() :: atom()
  def tasks, do: @tasks

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn %{data: suite} = changeset ->
      changeset.context |> Restart.run(&told/1, fn -> run(suite) end) |> went(changeset)
    end)
  end

  # A run says itself how far it is, and the next job tries only the examples with no result.
  defp told(_server_stopped), do: :ok

  defp went({:ok, :nothing}, changeset), do: changeset
  defp went({:ok, :later}, changeset), do: snoozed(changeset, 1)
  defp went({:ok, {:waits, seconds}}, changeset), do: snoozed(changeset, seconds)
  defp went({:ok, :ended}, changeset), do: again(changeset, changeset.data)
  defp went({:error, snooze}, changeset), do: Ash.Changeset.add_error(changeset, snooze)

  # Asked again while it ran: this job takes that run too, once the changes had time to settle.
  defp again(changeset, suite) do
    case EvalSuite
         |> Ash.Query.filter(id == ^suite.id and not is_nil(asked_at))
         |> Ash.exists?(tenant: suite.site_id, authorize?: false) do
      true -> snoozed(changeset, max(Evals.settings().debounce_seconds, 1))
      false -> changeset
    end
  end

  defp snoozed(changeset, seconds),
    do:
      Ash.Changeset.add_error(changeset, AshOban.Errors.SnoozeJob.exception(snooze_for: seconds))

  @doc """
  Runs one slice of what `suite` was asked: goes on with its run that runs, or begins the one asked.
  `:ended` when the run ended, `:later` when it has more to do, `{:waits, seconds}` when its work goes on
  elsewhere until then, `:nothing` when nothing was asked.
  """
  @spec run(EvalSuite.t()) :: :ended | :later | {:waits, pos_integer()} | :nothing
  def run(suite) do
    case {running(suite), suite.asked_at} do
      {nil, nil} -> :nothing
      {run, _asked} -> spanned(suite, run, ask(suite, run))
    end
  end

  defp running(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id and state == :running)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  defp ask(suite, nil) do
    why = suite.asked_why || "hand"

    %{
      why: why,
      by_id: if(why in ["hand", "case"] or is_tried(why), do: suite.asked_by_id),
      for: suite.asked_for || %{},
      at: suite.asked_at,
      changes: if(why == "case", do: 0, else: suite.changes_since),
      full_run_id: suite.full_run_id
    }
  end

  defp ask(_suite, run),
    do: %{
      why: run.why,
      by_id: run.by_id,
      for: run.asked_for,
      at: nil,
      changes: 0,
      full_run_id: run.full_run_id
    }

  defp spanned(suite, run, ask) do
    subject = subject(suite)
    start = %{site_id: suite.site_id, suite_id: suite.id, subject: suite.subject, why: ask.why}

    :telemetry.span(span(subject), start, fn ->
      {answer, run} = slice(subject, suite, run, ask)
      {counts, about} = measured(subject, run)

      {answer, Map.merge(%{cases: run.cases, passing: run.passing}, counts),
       start |> Map.merge(about) |> Map.put(:outcome, outcome(run))}
    end)
  end

  defp subject(suite) do
    case Plugins.fetch(:eval_subjects, suite.subject) do
      {:ok, subject} -> subject
      :error -> nil
    end
  end

  defp span(nil), do: Subject.span()
  defp span(subject), do: Plugins.values(subject).span

  defp measured(subject, run) do
    case subject != nil and function_exported?(subject, :measured, 1) do
      true -> subject.measured(run)
      false -> {%{}, %{}}
    end
  end

  defp outcome(%{state: :running}), do: :later
  defp outcome(%{state: :done, passed: true}), do: :passed
  defp outcome(%{state: :done}), do: :below
  defp outcome(%{state: state}), do: state

  ## Beginning, and going on

  defp slice(subject, suite, run, ask) do
    started = System.monotonic_time(:millisecond)

    case {prepared(subject, suite, ask), run} do
      {{:error, sentence}, nil} ->
        {:ended, suite |> begin(ask, %{}, 0) |> ended(suite, :fail, sentence)}

      {{:error, sentence}, run} ->
        {:ended, ended(run, suite, :fail, sentence)}

      {{:ok, prepared}, nil} ->
        subject |> begun(suite, ask, prepared, started) |> followed(suite)

      {{:ok, %{version: version} = prepared}, %{version: version}} ->
        run |> work(subject, suite, prepared, started) |> followed(suite)

      {{:ok, prepared}, run} ->
        ended(run, suite, :halt, said(gettext_noop("What it tests changed while it ran.")))
        subject |> begun(suite, ask, prepared, started) |> followed(suite)
    end
  end

  # The live version's answers are in, so the draft is asked, in the same job.
  defp followed({:ended, %{why: "baseline", state: :apart} = run}, suite) do
    ask = %{
      why: run.asked_for["then"],
      by_id: run.by_id,
      for: Map.drop(run.asked_for, ["case_ids", "then"]),
      at: nil,
      changes: 0,
      full_run_id: run.full_run_id,
      spent: run.cost || Decimal.new(0)
    }

    suite |> subject() |> slice(suite, nil, ask)
  end

  # A night that asked, and a model's trial, go on with the models it falls back to, within the same cap.
  # Its full run waits for that one (`settled/2`), so the next suite counts what both cost.
  defp followed({:ended, run}, suite) when goes_on(run) do
    with true <- room?(run),
         {:ok, asked} <- OnModel.fallback(suite) do
      ask = %{
        why: "fallback",
        by_id: run.by_id,
        for: Map.merge(asked, Map.take(run.asked_for, ["only"])),
        at: nil,
        changes: 0,
        full_run_id: run.full_run_id,
        spent: run.cost,
        left: room(run)
      }

      suite |> subject() |> slice(suite, nil, ask)
    else
      _nothing ->
        FullRuns.next(run.full_run_id, run.site_id)
        {:ended, run}
    end
  end

  defp followed(answer, _suite), do: answer

  defp room?(run), do: run.cap == nil or Decimal.gt?(room(run), 0)

  defp room(%{cap: nil}), do: nil
  defp room(run), do: Decimal.sub(run.cap, run.cost || 0)

  defp begun(subject, suite, %{why: why} = ask, prepared, started) when is_tried(why) do
    case unasked_live(subject, suite, ask, prepared) do
      [] ->
        suite
        |> begin(ask, prepared, count(suite, ask.for))
        |> work(subject, suite, prepared, started)

      ids ->
        for = Map.merge(ask.for, %{"case_ids" => ids, "then" => why})
        live(subject, suite, %{ask | why: "baseline", for: for})
    end
  end

  defp begun(subject, suite, ask, prepared, started) do
    :ok = Shipped.in_step(suite)

    suite
    |> begin(ask, prepared, count(suite, ask.for))
    |> work(subject, suite, prepared, started)
  end

  # What the live version is asked first. When it cannot run at all, the draft is asked alone.
  defp live(subject, suite, ask) do
    case prepared(subject, suite, ask) do
      {:ok, prepared} ->
        suite
        |> begin(ask, prepared, count(suite, ask.for))
        |> work(subject, suite, prepared, System.monotonic_time(:millisecond))

      {:error, _sentence} ->
        slice(subject, suite, nil, %{
          ask
          | why: ask.for["then"],
            for: ask.for |> Map.drop(["case_ids", "then", "live"])
        })
    end
  end

  # The examples the live version has no answer of that can be put beside the draft's.
  defp unasked_live(_subject, _suite, %{spent: _asked_already}, _prepared), do: []

  defp unasked_live(_subject, _suite, %{for: for}, _prepared) when not is_map_key(for, "live"),
    do: []

  defp unasked_live(_subject, _suite, %{for: %{"live" => nil}}, _prepared), do: []

  defp unasked_live(subject, suite, ask, prepared) do
    {_newest, before} = Beside.answers(suite, ask.for["live"])
    tries = tries(suite, subject)

    for item <- examples(suite, ask.for, subject, Evals.writers(subject, prepared.state)),
        not comparable?(item, before[item.example.id], tries),
        do: item.example.id
  end

  defp comparable?(_item, nil, _tries), do: false

  defp comparable?(item, before, tries),
    do:
      before.run_tries == tries and before.example_key == item.example_key and
        before.checks_key == item.checks_key and before.state != :no_result

  defp prepared(nil, _suite, _ask),
    do: {:error, said(gettext_noop("What this suite tests is not installed now."))}

  defp prepared(_subject, _suite, %{for: %{"refused" => sentence}}), do: {:error, sentence}

  defp prepared(subject, suite, ask) do
    prepare = fn -> subject.prepare(suite, ask.for) end

    case Chain.attempt(Events.eval_subjects(), subject, prepare, &prepared?/1) do
      {:ok, {:ok, prepared}} -> {:ok, %{prepared | version: version(prepared.version)}}
      {:ok, {:error, sentence}} -> {:error, sentence}
      :failed -> {:error, Grading.broke(subject)}
    end
  end

  defp prepared?({:ok, %{state: _state, version: _version}}), do: true
  defp prepared?({:error, sentence}), do: is_binary(sentence)
  defp prepared?(_other), do: false

  defp version(version) when is_binary(version) and byte_size(version) in 1..200, do: version
  defp version(version), do: Comparison.key(version)

  defp count(suite, asked_for),
    do: suite |> cases(asked_for) |> Ash.count!(tenant: suite.site_id, authorize?: false)

  # The suite's examples, or the one a person asked to try again; never one marked as wrong.
  defp cases(suite, asked_for) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id and is_nil(wrong_at))
    |> only(asked_for)
  end

  defp only(query, %{"case_id" => id}), do: Ash.Query.filter(query, id == ^id)
  defp only(query, %{"case_ids" => ids}), do: Ash.Query.filter(query, id in ^ids)
  defp only(query, %{"only" => ids}), do: Ash.Query.filter(query, id in ^ids)
  defp only(query, _every), do: query

  defp about(about, month, suite) do
    suite = Ash.load!(suite, [:workflow], tenant: suite.site_id, authorize?: false, lazy?: true)
    about |> Map.merge(month) |> Map.put("packages", AfterChange.packages(suite))
  end

  # The run and the ask it takes, in one transaction: a job that dies in between leaves the ask.
  defp begin(suite, ask, prepared, count) do
    subject = subject(suite)
    {cap, month} = suite |> cap(ask) |> in_month(suite, subject)

    {:ok, run} =
      Ash.transact([EvalRun, EvalSuite], fn ->
        run =
          Ash.create!(
            EvalRun,
            %{
              suite_id: suite.id,
              why: ask.why,
              by_id: ask.by_id,
              reader_id: prepared[:reader_id],
              version: prepared[:version],
              model: prepared[:model],
              about: about(prepared[:about] || %{}, month, suite),
              asked_for: ask.for,
              against_id: beside(suite, ask),
              tries: tries(suite, subject),
              bar: Evals.bar(suite),
              cap: cap,
              cases: count,
              full_run_id: ask.full_run_id
            },
            action: :begin,
            tenant: suite.site_id,
            authorize?: false
          )

        Ash.update!(
          suite,
          %{
            at: ask.at,
            changes: ask.changes,
            full_run_id: ask.full_run_id,
            settings_key: settings_key(ask, subject) || suite.settings_key
          },
          action: :begun,
          authorize?: false
        )

        run
      end)

    run
  end

  # One example tried again says nothing of the settings the others ran with.
  defp settings_key(%{why: "case"}, _subject), do: nil
  defp settings_key(_ask, subject), do: subject && Evals.settings_key(subject)

  defp tries(%{tries: tries}, _subject) when is_integer(tries), do: tries
  defp tries(_suite, nil), do: 1
  defp tries(_suite, subject), do: Plugins.values(subject).tries

  # What one run of the suite may cost, and in the night what the night has left for it. The two runs
  # of a publish share one cap, and so do a run and the one on the models it falls back to.
  defp cap(_suite, %{left: left}), do: left

  defp cap(%{cap: %Decimal{} = cap}, %{spent: %Decimal{} = spent}),
    do: cap |> Decimal.sub(spent) |> Decimal.max(0)

  defp cap(suite, %{why: "night", full_run_id: id}) when is_binary(id),
    do: least(suite.cap, left(suite, id, Night.of(suite.site_id).cap))

  # What "It may cost at most" of a model's trial on many suites has left for this one.
  defp cap(suite, %{full_run_id: id, for: %{"cap" => cap}}) when is_binary(id) and is_binary(cap),
    do: least(suite.cap, left(suite, id, Decimal.new(cap)))

  defp cap(suite, _ask), do: suite.cap

  defp left(suite, full_run_id, cap) do
    spent =
      EvalRun
      |> Ash.Query.filter(full_run_id == ^full_run_id and not is_nil(cost))
      |> Ash.sum!(:cost, tenant: suite.site_id, authorize?: false, default: Decimal.new(0))

    cap |> Decimal.sub(spent) |> Decimal.max(0)
  end

  # A run that pays a model takes no more than the site's month has left (`MishkaAutomation.Evals.Month`),
  # and says so when that is less than its own cap.
  defp in_month(cap, suite, subject) do
    with true <- subject != nil and function_exported?(subject, :worst, 2),
         left = Month.left(suite.site_id),
         true <- cap == nil or Decimal.lt?(left, cap) do
      {left, %{month: suite.site_id |> SiteLimits.eval_month() |> Decimal.to_string(:normal)}}
    else
      _its_own -> {cap, %{}}
    end
  end

  defp least(nil, left), do: left
  defp least(cap, left), do: Decimal.min(cap, left)

  # The run it is compared with: a publish's is the newest of the version that is live.
  defp beside(suite, %{why: why, for: %{"live" => %{} = live}}) when is_tried(why),
    do: suite |> Beside.answers(live) |> elem(0)

  defp beside(_suite, %{why: why}) when is_aside(why), do: nil
  defp beside(suite, _ask), do: last_done(suite)

  defp last_done(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id and state == :done)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id])
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
    |> then(&(&1 && &1.id))
  end

  ## Trying

  defp work(run, subject, suite, prepared, started) do
    values = Plugins.values(subject)
    {against, before} = against(run, suite)
    done = done(run)

    job = %{
      run: run,
      suite: suite,
      subject: subject,
      values: values,
      state: prepared.state,
      before: before,
      repeats?:
        run.why not in @anew and not is_aside(run.why) and values.repeatable and against != nil and
          against.version == run.version,
      changed: changed(run),
      mark: JudgeRules.of(suite.site_id).mark,
      started: started
    }

    items =
      suite
      |> examples(run.asked_for, subject, Evals.writers(subject, prepared.state))
      |> read_again(run)

    job = Map.put(job, :still?, still?(run, against, items, before))

    {kept, fresh} =
      items
      |> Enum.reject(&MapSet.member?(done, &1.example.id))
      |> Enum.split_with(&reusable?(&1, job))

    progress = %{
      job: job,
      rows: Enum.map(kept, &reused(&1, job)),
      done: MapSet.size(done),
      total: MapSet.size(done) + length(kept) + length(fresh),
      waiting: %{},
      at: System.monotonic_time(:millisecond)
    }

    fresh |> affordable(job) |> Enum.reduce_while(progress, &gathered/2) |> over(job)
  end

  # After a tool or a plugin changed, what was read before is read again.
  defp read_again(items, %{why: why}) when why in ["tool", "plugin"],
    do: Enum.map(items, &put_in(&1.example.kept, %{}))

  defp read_again(items, _run), do: items

  # Whether a night has nothing to ask, as every answer of the last done run still stands.
  defp still?(
         %{why: "night"} = run,
         %{version: version} = against,
         [_one | _more] = items,
         before
       )
       when version == run.version do
    fresh = DateTime.add(run.inserted_at, -Night.stale_days(), :day)

    against.about["mark"] == run.about["mark"] and
      Enum.all?(items, fn item ->
        answer = before[item.example.id]

        comparable?(item, answer, run.tries) and answer.asked_at != nil and
          DateTime.after?(answer.asked_at, fresh)
      end)
  end

  defp still?(_run, _against, _items, _before), do: false

  # The steps a publish changed, when its draft is still the one that was asked for: an example that
  # passed through none of them keeps its answer.
  defp changed(%{why: why, about: %{"mark" => mark}, asked_for: %{"mark" => mark} = for})
       when is_tried(why),
       do: for["changed"] && MapSet.new(for["changed"])

  defp changed(_run), do: nil

  # The run it is compared with, and each example's result there: light, without the outcomes.
  defp against(%{against_id: nil}, _suite), do: {nil, %{}}

  defp against(%{why: why} = run, suite) when is_tried(why) do
    {newest, before} = Beside.answers(suite, run.asked_for["live"])
    {%{id: newest}, before}
  end

  defp against(run, _suite) do
    against =
      EvalRun
      |> Ash.Query.filter(id == ^run.against_id)
      |> Ash.Query.select([:id, :tries, :version, :about])
      |> Ash.read_one!(tenant: run.site_id, authorize?: false)

    before =
      EvalResult
      |> Ash.Query.filter(run_id == ^run.against_id and not is_nil(case_id))
      |> Ash.Query.select([
        :id,
        :case_id,
        :state,
        :passed,
        :example_key,
        :checks_key,
        :verdicts,
        :reused_id,
        :asked_at,
        :through
      ])
      |> Ash.read!(tenant: run.site_id, authorize?: false)
      |> Map.new(&{&1.case_id, Map.put(&1, :run_tries, against.tries)})

    {against, before}
  end

  defp done(run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id and not is_nil(case_id))
    |> Ash.Query.select([:case_id])
    |> Ash.read!(tenant: run.site_id, authorize?: false)
    |> MapSet.new(& &1.case_id)
  end

  defp always(subject),
    do: if(function_exported?(subject, :checks, 0), do: subject.checks(), else: [])

  defp examples(suite, asked_for, subject, writers) do
    always = always(subject)

    cases =
      suite
      |> cases(asked_for)
      |> Ash.Query.sort(name: :asc)
      |> Ash.read!(tenant: suite.site_id, authorize?: false)
      |> Enum.map(&{&1.inserted_at, Example.of(&1)})

    ready =
      cases
      |> Enum.flat_map(fn {_at, example} -> example.expect end)
      |> Kernel.++(always)
      |> Grading.prepared(%{site_id: suite.site_id, suite_id: suite.id, writers: writers})

    for {at, example} <- cases, do: example |> measured_by(always, ready) |> Map.put(:at, at)
  end

  @doc "What the examples of `suite` are now: the fingerprints of each one's input and checks, as its results keep them. One read."
  @spec marks(EvalSuite.t()) :: MapSet.t({String.t(), String.t()})
  def marks(suite) do
    suite
    |> examples(nil, subject(suite), [])
    |> MapSet.new(&{&1.example_key, &1.checks_key})
  end

  # An example with its checks made ready once: their modules, options, versions and fingerprint.
  defp measured_by(example, always, ready) do
    checks = Enum.map(example.expect ++ always, &Grading.ready(&1, ready))

    %{
      example: example,
      checks: checks,
      example_key: Comparison.example_key(example.input),
      checks_key: Comparison.checks_key(checks)
    }
  end

  # Without a cap, or of a subject that costs nothing, every example is asked. With one, a wave at a
  # time that fits the room left even at its worst; `{:capped, count}` says how many are left when
  # none does. One whose work goes on elsewhere always goes in waves, for no more than `at_once` wait.
  defp affordable(fresh, %{values: %{waits: true}} = job), do: in_waves(fresh, job)
  defp affordable(fresh, %{run: %{cap: nil}} = job), do: tried(fresh, job)

  defp affordable(fresh, job) do
    if function_exported?(job.subject, :worst, 2),
      do: in_waves(fresh, job),
      else: tried(fresh, job)
  end

  defp in_waves(fresh, job) do
    room = if job.run.cap, do: Decimal.sub(job.run.cap, spent(job.run)), else: :no_cap

    Stream.resource(
      fn -> %{left: first_in_line(fresh, job), room: room, waiting: 0} end,
      &next_wave(&1, job),
      fn _line -> :ok end
    )
  end

  defp next_wave(%{left: [], waiting: 0} = line, _job), do: {:halt, line}
  defp next_wave(%{left: :over} = line, _job), do: {:halt, line}

  defp next_wave(line, job) do
    case wave(line.left, line.room, job.values.at_once - line.waiting, job) do
      {[], _left} when line.waiting > 0 ->
        {[:waits], %{line | left: :over}}

      {[], left} ->
        {[{:capped, length(left)}], %{line | left: :over}}

      {wave, left} ->
        tries = wave |> tried(job) |> Enum.to_list()
        waiting = line.waiting + Enum.count(tries, &later/1)

        {tries,
         %{
           left: left,
           room: Enum.reduce(tries, line.room, &room_after(&1, &2, job)),
           waiting: waiting
         }}
    end
  end

  # What an example cost is gone, and one that waits counts as the most it may cost.
  defp room_after(_tries, :no_cap, _job), do: :no_cap

  defp room_after(tries, room, job) do
    case later(tries) do
      {item, _seconds} -> Decimal.sub(room, worst(item, job))
      nil -> Enum.reduce(tries, room, &less_paid/2)
    end
  end

  defp less_paid(%{cost: %Decimal{} = cost}, room), do: Decimal.sub(room, cost)
  defp less_paid(_free, room), do: room

  # What waits already stays first, whatever was added since.
  defp first_in_line(fresh, job) do
    waiting = job.run.about["waiting"] || []

    Enum.sort_by(fresh, fn %{example: %{id: id}, at: at} ->
      passed? = match?(%{state: :pass}, job.before[id])

      {id not in waiting, passed? or not is_map_key(job.before, id),
       -DateTime.to_unix(at, :microsecond)}
    end)
  end

  # The next examples in line that fit the room together, `most` at a time; one too dear for it is passed over,
  # so it never keeps out the ones behind it.
  defp wave(left, room, most, job) do
    {fitting, others, _room} =
      Enum.reduce(left, {[], [], room}, fn item, {fitting, others, room} ->
        after_it = if length(fitting) < most, do: room_with(item, room, job)

        if after_it,
          do: {[item | fitting], others, after_it},
          else: {fitting, [item | others], room}
      end)

    {Enum.reverse(fitting), Enum.reverse(others)}
  end

  defp room_with(_item, :no_cap, _job), do: :no_cap

  defp room_with(item, room, job) do
    left = Decimal.sub(room, worst(item, job))
    if not Decimal.negative?(left), do: left
  end

  defp worst(item, job),
    do:
      item.example
      |> worst_of(job)
      |> Decimal.add(Grading.worst(item.checks))
      |> Decimal.mult(job.run.tries)

  defp worst_of(example, %{subject: subject, state: state}) do
    if function_exported?(subject, :worst, 2),
      do: subject.worst(example, state),
      else: Decimal.new(0)
  end

  # What the slices of this run before this one cost.
  defp spent(run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id and not is_nil(cost))
    |> Ash.sum!(:cost, tenant: run.site_id, authorize?: false, default: Decimal.new(0))
  end

  # The examples whose first try is made alone come first, a few at a time, then the rest.
  defp tried(fresh, job) do
    {alone, together} = Enum.split_with(fresh, &first_alone?(&1, job))

    alone
    |> Stream.chunk_every(job.values.at_once)
    |> Stream.flat_map(&first_then_others(&1, job))
    |> Stream.concat(
      together
      |> units(1..job.run.tries)
      |> asked(job)
      |> Stream.chunk_every(job.run.tries)
    )
  end

  defp first_alone?(item, %{subject: subject, state: state}),
    do:
      function_exported?(subject, :first_alone?, 2) and
        subject.first_alone?(item.example, state)

  defp first_then_others(items, %{run: %{tries: tries}} = job) do
    firsts = items |> units(1..1) |> asked(job) |> Enum.to_list()

    others =
      for {item, first} <- Enum.zip(items, firsts),
          is_map(first),
          item = handed(item, first, job.suite.site_id),
          first[:once] != true,
          do: item

    others =
      others
      |> units(2..tries//1)
      |> asked(job)
      |> Enum.group_by(fn
        {:stop, _sentence} = stop -> stop
        {:later, item, _seconds} -> item.example.id
        try -> try.item.example.id
      end)

    stops = for {{:stop, _sentence} = stop, _tries} <- others, do: stop

    Enum.zip_with(items, firsts, fn item, first ->
      [first | Map.get(others, item.example.id, [])] ++ stops
    end)
  end

  # What the first try kept is the example's from now on, for its other tries and for later runs.
  defp handed(item, %{kept: kept}, site_id) when is_map(kept) and kept != %{} do
    kept = Map.merge(item.example.kept, kept)

    EvalCase
    |> Ash.Query.filter(id == ^item.example.id)
    |> Ash.bulk_update!(:keep_reads, %{kept: kept},
      authorize?: false,
      tenant: site_id,
      strategy: [:atomic]
    )

    put_in(item.example.kept, kept)
  end

  defp handed(item, _first, _site_id), do: item

  defp units(items, tries), do: for(item <- items, try <- tries, do: {item, try})

  # Each try is a process of its own, ended at the subject's time limit; the tries of an example
  # come back side by side, in order. An example's tries always fit side by side, so one example
  # takes one time limit past the slice at most (two with a first try made alone) and the job ends
  # before Oban's rescue.
  defp asked(units, %{run: run, values: values} = job) do
    @tasks
    |> Task.Supervisor.async_stream_nolink(units, fn {item, try} -> attempt(item, try, job) end,
      max_concurrency: max(values.at_once, run.tries),
      timeout: :timer.seconds(values.seconds),
      on_timeout: :kill_task,
      zip_input_on_exit: true
    )
    |> Stream.map(&answered(&1, job))
  end

  defp answered({:ok, tried}, _job), do: tried

  defp answered({:exit, {{item, try}, :timeout}}, job) do
    sentence =
      said(gettext_noop("It took longer than its {$seconds} seconds."),
        seconds: job.values.seconds
      )

    unasked(item, try, sentence, :timer.seconds(job.values.seconds), @open, job)
  end

  defp answered({:exit, {{item, try}, _reason}}, job),
    do: unasked(item, try, Grading.broke(job.subject), 0, @open, job)

  defp attempt(item, try, job) do
    started = System.monotonic_time(:millisecond)
    asked = %{run_id: job.run.id, try: try, tries: job.run.tries}
    ask = fn -> %{item.example | asked: asked} |> job.subject.outcome(job.state) |> plained() end

    case Chain.attempt(Events.eval_subjects(), job.subject, ask, &outcome?/1) do
      {:ok, {:ok, outcome}} -> judged(item, try, outcome, started, job)
      {:ok, {:no_result, why, spent}} -> unasked(item, try, why, since(started), spent, job)
      {:ok, {:later, seconds}} -> {:later, item, seconds}
      {:ok, {:stop, sentence}} -> {:stop, sentence}
      :failed -> unasked(item, try, Grading.broke(job.subject), since(started), @open, job)
    end
  end

  defp plained({:ok, %{data: data} = outcome}) when is_map(data),
    do:
      {:ok,
       Map.merge(spent_of(outcome), %{
         data: Kept.plain(data),
         kept: outcome |> Map.get(:kept, %{}) |> Kept.plain(),
         once: Map.get(outcome, :once) == true,
         ms: Map.get(outcome, :ms)
       })}

  defp plained({:no_result, sentence}), do: {:no_result, sentence, spent_of(%{})}

  defp plained({:no_result, sentence, %{} = spent}), do: {:no_result, sentence, spent_of(spent)}
  defp plained(answer), do: answer

  defp spent_of(said),
    do: %{
      cost: said |> Map.get(:cost) |> Verdict.dollars(),
      unpriced: Map.get(said, :unpriced) == true,
      open: Map.get(said, :open) == true
    }

  defp outcome?({:ok, %{data: _data, cost: cost}}), do: cost?(cost)
  defp outcome?({:no_result, sentence, %{cost: cost}}), do: is_binary(sentence) and cost?(cost)
  defp outcome?({:later, seconds}), do: is_integer(seconds) and seconds > 0
  defp outcome?({:stop, sentence}), do: is_binary(sentence)
  defp outcome?(_other), do: false

  defp cost?(cost), do: is_nil(cost) or is_struct(cost, Decimal)

  defp judged(item, try, outcome, started, job) do
    outcome = Map.merge(outcome, counted(outcome, item, job))
    verdicts = graded(item, try, outcome, job)
    {own, always} = Enum.split(verdicts, length(item.example.expect))
    {kept, cut?} = Kept.data(outcome.data)

    %{
      item: item,
      try: try,
      status: status(own, job.mark, always),
      verdicts: verdicts,
      outcome: kept,
      cut: cut?,
      cost: Enum.reduce(verdicts, outcome.cost, &Tally.sum(&1.cost, &2)),
      unpriced: outcome.unpriced or unpriced?(item.checks, verdicts),
      kept: outcome.kept,
      once: outcome.once,
      ms: outcome.ms || since(started)
    }
  end

  # A check that asked a model and says no cost: its model has no price.
  defp unpriced?(checks, verdicts) do
    checks
    |> Enum.zip(verdicts)
    |> Enum.any?(fn {check, said} ->
      said.status in [:pass, :fail] and is_nil(said.cost) and Grading.paid?(check)
    end)
  end

  # Plain code reads it first: a model is asked only of an outcome that failed no rule that counts.
  defp graded(item, try, outcome, job) do
    free =
      for check <- item.checks,
          not Grading.paid?(check),
          into: %{},
          do: {check, verdict(check, item, try, outcome, job)}

    must? = Enum.any?(item.checks, & &1.must)

    failed? =
      Enum.any?(free, fn {check, said} -> said.status == :fail and (check.must or not must?) end)

    Enum.map(item.checks, fn
      check when is_map_key(free, check) -> free[check]
      check when failed? -> Grading.spared(check, try)
      check -> verdict(check, item, try, outcome, job)
    end)
  end

  defp verdict(check, item, try, outcome, job) do
    context = %{
      example: item.example,
      try: try,
      site_id: job.suite.site_id,
      suite_id: job.suite.id,
      run_id: job.run.id
    }

    Grading.verdict(check, outcome.data, context, try)
  end

  # What a try cost. A call that was sent and never answered may be billed, and nobody says how much:
  # the try then counts as the most it may cost, as the door of a coding agent counts one (ADR 0073),
  # never as nothing. A model with no price has no most either.
  defp counted(%{open: true, cost: cost} = spent, item, %{subject: subject, state: state}) do
    unpriced = spent.unpriced or unpriced_models(state) != []

    case function_exported?(subject, :worst, 2) do
      true -> %{cost: item.example |> subject.worst(state) |> most(cost), unpriced: unpriced}
      false -> %{cost: cost, unpriced: unpriced}
    end
  end

  defp counted(spent, _item, _job), do: Map.take(spent, [:cost, :unpriced])

  defp most(worst, nil), do: worst
  defp most(worst, cost), do: Decimal.max(worst, cost)

  defp unpriced_models(%{unpriced: models}) when is_list(models), do: models
  defp unpriced_models(_state), do: []

  # A try with nothing to read: the subject says why, in a verdict of its own.
  defp unasked(item, try, sentence, ms, spent, job) do
    %{cost: cost, unpriced: unpriced} = counted(spent, item, job)
    check = %{key: job.suite.subject, version: "none", must: true}

    %{
      item: item,
      try: try,
      status: :no_result,
      verdicts: [Grading.unanswered(check, sentence, try, ms)],
      outcome: nil,
      cut: false,
      cost: cost,
      unpriced: unpriced,
      ms: ms
    }
  end

  @doc """
  How a try did, from its checks: it fails when one fails, has no result when one could not be
  judged or none read it, and passes otherwise. One that may fail counts only where none must pass
  (`MishkaAutomation.Evals.Verdict.counting/1`).

  The rules a judge reads are counted together: they fail when fewer of them than `mark`, a share, are
  met, but for one that must pass. What a judge without a record says (`counts: false`) neither passes
  nor fails, so an example with nothing else of its own to say has no result, whatever `always`, the
  checks its subject adds to every example, say.

      iex> alias MishkaAutomation.Evals.Runner
      iex> said = fn statuses, must -> Enum.map(statuses, &%{status: &1, must: must}) end
      iex> Runner.status(said.([:pass, :no_result, :fail], true))
      :fail
      iex> Runner.status(said.([:pass, :skipped], true))
      :pass
      iex> Runner.status(said.([:skipped], true))
      :no_result
      iex> Runner.status(said.([:pass], true) ++ said.([:fail, :no_result], false))
      :pass
      iex> Runner.status(said.([:pass, :fail], false))
      :fail
      iex> judged = &%{status: &1, source: :judge, must: false}
      iex> Runner.status([judged.(:fail) | List.duplicate(judged.(:pass), 4)], 0.8)
      :pass
      iex> Runner.status([%{judged.(:fail) | must: true} | List.duplicate(judged.(:pass), 4)], 0.8)
      :fail
      iex> untested = Map.put(judged.(:fail), :counts, false)
      iex> {Runner.status([%{status: :pass}, untested]), Runner.status([untested], 0.8, [%{status: :pass}])}
      {:pass, :no_result}
  """
  @spec status([map()], float(), [map()]) :: :pass | :fail | :no_result
  def status(own, mark \\ 1.0, always \\ []) do
    counting = Verdict.counting(own ++ always)
    {judged, others} = own |> Enum.filter(&(&1 in counting)) |> Enum.split_with(&judged?/1)
    said = judged(judged, mark) ++ Enum.map(others, & &1.status)
    statuses = said ++ for(verdict <- always, verdict in counting, do: verdict.status)

    cond do
      :fail in statuses -> :fail
      :no_result in statuses -> :no_result
      not (Enum.all?(own, &Verdict.counts?/1) or Enum.any?(own, &told?/1)) -> :no_result
      :pass in statuses or Enum.any?(own, &told?/1) -> :pass
      true -> :no_result
    end
  end

  defp told?(verdict), do: Verdict.counts?(verdict) and verdict.status in [:pass, :fail]

  defp judged?(verdict),
    do: Map.get(verdict, :source) == :judge and Map.get(verdict, :must) != true

  # What the ones without a result would say cannot change a share that is met, or missed, already.
  defp judged(verdicts, mark) do
    %{pass: pass, fail: fail, no_result: unsure} =
      Map.merge(%{pass: 0, fail: 0, no_result: 0}, Enum.frequencies_by(verdicts, & &1.status))

    of = pass + fail + unsure

    cond do
      of == 0 -> []
      pass / of >= mark -> [:pass]
      (pass + unsure) / of < mark -> [:fail]
      true -> [:no_result]
    end
  end

  @doc """
  How an example did, from its tries: it passes when every try passes, is unsteady when some pass
  and some fail, fails when some fail and none passes, and has no result otherwise.

      iex> Enum.map([[:pass, :pass], [:pass, :fail], [:fail, :no_result], [:pass, :no_result]],
      ...>   &MishkaAutomation.Evals.Runner.state/1)
      [:pass, :unsteady, :fail, :no_result]
  """
  @spec state([:pass | :fail | :no_result]) :: :pass | :fail | :unsteady | :no_result
  def state(statuses) do
    case {:pass in statuses, :fail in statuses, :no_result in statuses} do
      {true, true, _none} -> :unsteady
      {false, true, _none} -> :fail
      {true, false, false} -> :pass
      _unsure -> :no_result
    end
  end

  ## Keeping

  # Folds one example's tries into the rows that wait, and writes them once they are enough or old
  # enough. The slice and a run that is not running any more end the walk.
  defp gathered({:capped, count}, progress), do: {:halt, {:capped, count, progress}}
  defp gathered(:waits, progress), do: {:halt, {:waits, progress}}

  defp gathered(tries, %{job: job} = progress) do
    case {Enum.find(tries, &match?({:stop, _sentence}, &1)), later(tries)} do
      {{:stop, sentence}, _later} ->
        {:halt, {:stop, sentence, progress}}

      {nil, {item, seconds}} ->
        {:cont, put_in(progress.waiting[item.example.id], seconds)}

      {nil, nil} ->
        %{progress | rows: [row(tries, job) | progress.rows]} |> written() |> step(job)
    end
  end

  # The example of `tries` with the seconds until it is asked again, when one of them is not over.
  defp later(tries) do
    Enum.find_value(tries, fn
      {:later, item, seconds} -> {item, seconds}
      _over -> nil
    end)
  end

  defp written(progress) do
    now = System.monotonic_time(:millisecond)

    case length(progress.rows) >= @batch or now - progress.at >= @every do
      true -> flushed(progress)
      false -> progress
    end
  end

  defp step(:gone, _job), do: {:halt, :gone}

  defp step(progress, job) do
    case since(job.started) >= :timer.seconds(Limits.get().slice) and
           progress.done + length(progress.rows) < progress.total do
      true -> {:halt, {:later, progress}}
      false -> {:cont, progress}
    end
  end

  # The run's row is moved first: a run a person stopped is not running, matches nothing, and
  # the results are not kept. An example removed meanwhile keeps its result under its name.
  defp flushed(%{rows: []} = progress), do: progress

  defp flushed(%{job: %{run: run}, rows: rows} = progress) do
    done = progress.done + length(rows)

    kept =
      Ash.transact([EvalRun, EvalResult, EvalCase], fn ->
        with {:ok, _run} <- progressed(run, done, progress.total) do
          insert(Enum.reverse(rows), run)
        end
      end)

    case kept do
      {:ok, _kept} ->
        %{progress | rows: [], done: done, at: System.monotonic_time(:millisecond)}

      {:error, error} ->
        if stale?(error), do: :gone, else: raise(Ash.Error.to_error_class(error))
    end
  end

  # A run a person stopped meanwhile waits for nothing.
  defp keep_waiting(run, ids) do
    run
    |> Ash.Changeset.for_update(:progress, %{}, tenant: run.site_id, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:about, Map.put(run.about, "waiting", ids))
    |> Ash.update()
  end

  defp progressed(run, done, total) do
    run
    |> Ash.Changeset.for_update(:progress, %{}, tenant: run.site_id, authorize?: false)
    |> Ash.Changeset.force_change_attributes(%{done: done, cases: total})
    |> Ash.update()
  end

  defp stale?(error) do
    error
    |> Ash.Error.to_error_class()
    |> Map.get(:errors, [])
    |> Enum.any?(&is_struct(&1, Ash.Error.Changes.StaleRecord))
  end

  defp insert(rows, run) do
    ids = Enum.map(rows, & &1.case_id)

    there =
      EvalCase
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([:id])
      |> Ash.Query.lock("FOR KEY SHARE")
      |> Ash.read!(tenant: run.site_id, authorize?: false)
      |> MapSet.new(& &1.id)

    %Ash.BulkResult{status: :success} =
      rows
      |> Enum.map(&if(&1.case_id in there, do: &1, else: %{&1 | case_id: nil}))
      |> Ash.bulk_create(EvalResult, :keep,
        tenant: run.site_id,
        authorize?: false,
        return_records?: false,
        return_errors?: true,
        batch_size: 500
      )

    {:ok, length(rows)}
  end

  defp row([%{item: item} | _rest] = tries, job) do
    state = tries |> Enum.map(& &1.status) |> state()

    compared(
      %{
        run_id: job.run.id,
        case_id: item.example.id,
        name: item.example.name,
        state: state,
        passed: state == :pass,
        example_key: item.example_key,
        checks_key: item.checks_key,
        through: tries |> Enum.flat_map(&walked/1) |> Enum.uniq() |> own(item.example),
        verdicts: Enum.flat_map(tries, fn try -> Enum.map(try.verdicts, &Verdict.dump/1) end),
        tries: Enum.map(tries, &kept_try/1),
        asked_at: DateTime.utc_now(),
        ms: Enum.sum_by(tries, & &1.ms),
        cost: Enum.reduce(tries, nil, &Tally.sum(&1.cost, &2))
      },
      job
    )
  end

  # The steps of the outcome of a workflow, which a later publish reads to tell whom it touches.
  defp walked(%{outcome: %{"steps" => %{} = steps}}), do: Map.keys(steps)
  defp walked(_try), do: []

  # A step the example answers itself is not one it depends on.
  defp own(steps, %{input: %{"given" => %{} = given}}), do: steps -- Map.keys(given)
  defp own(steps, _example), do: steps

  defp kept_try(try) do
    %{
      "try" => try.try,
      "status" => to_string(try.status),
      "outcome" => try.outcome,
      "cut" => try.cut,
      "ms" => try.ms,
      "cost" => try.cost && Decimal.to_string(try.cost, :normal),
      "unpriced" => try.unpriced
    }
  end

  defp compared(row, %{run: %{against_id: nil, why: why}}) when not is_tried(why),
    do: Map.put(row, :change, nil)

  defp compared(row, job) do
    before = Map.get(job.before, row.case_id)
    same? = before != nil and before.run_tries == job.run.tries
    Map.put(row, :change, Comparison.change(row, before, same?))
  end

  defp reusable?(_item, %{still?: true}), do: true

  defp reusable?(item, %{repeats?: true} = job) do
    before = job.before[item.example.id]
    comparable?(item, before, job.run.tries) and before.state in [:pass, :fail]
  end

  defp reusable?(item, %{changed: %MapSet{} = changed} = job) do
    before = job.before[item.example.id]

    comparable?(item, before, job.run.tries) and before.through != [] and
      MapSet.disjoint?(changed, MapSet.new(before.through))
  end

  defp reusable?(_item, _job), do: false

  defp reused(item, job) do
    before = Map.fetch!(job.before, item.example.id)

    compared(
      %{
        run_id: job.run.id,
        case_id: item.example.id,
        name: item.example.name,
        state: before.state,
        passed: before.passed,
        example_key: item.example_key,
        checks_key: item.checks_key,
        through: before.through,
        verdicts: before.verdicts,
        tries: [],
        reused_id: before.reused_id || before.id,
        asked_at: before.asked_at,
        ms: 0,
        cost: nil
      },
      job
    )
  end

  ## Ending

  defp over(:gone, job), do: gone(job)

  defp over({:later, progress}, job) do
    case flushed(progress) do
      :gone -> gone(job)
      _kept -> {:later, reload(job.run)}
    end
  end

  # The job sleeps until the first of them wants to be asked again.
  defp over({:waits, %{waiting: waiting} = progress}, %{run: run} = job) do
    ids = waiting |> Map.keys() |> Enum.sort()
    if ids != (run.about["waiting"] || []), do: keep_waiting(run, ids)

    case {flushed(progress), reload(run)} do
      {%{}, %{state: :running} = run} -> {{:waits, waiting |> Map.values() |> Enum.min()}, run}
      _a_person_stopped_it -> gone(job)
    end
  end

  defp over({:stop, sentence, progress}, job) do
    case flushed(progress) do
      :gone -> gone(job)
      _kept -> {:ended, job.run |> reload() |> ended(job.suite, :fail, sentence)}
    end
  end

  defp over({:capped, left, progress}, job), do: done(progress, job, left)
  defp over(progress, job), do: done(progress, job, 0)

  # Stopped meanwhile, so what this slice still started is dropped too.
  defp gone(%{run: run, suite: suite}) do
    run = reload(run)
    :ok = Evals.dropped(run, suite.subject)
    {:ended, run}
  end

  defp done(progress, job, left) do
    case flushed(progress) do
      :gone ->
        gone(job)

      %{done: 0} when left > 0 ->
        {:ended, ended(job.run, job.suite, :fail, none_asked(job.run))}

      %{done: done} ->
        {:ended, finished(job.run, job.suite, done, left)}
    end
  end

  defp none_asked(%{about: %{"month" => limit}}), do: Month.sentence(limit)
  defp none_asked(_run), do: said(gettext_noop("One case alone may cost more than this run may."))

  # One example tried again: its result is kept, and nothing is said of the suite.
  defp finished(%{why: "case"} = run, suite, done, left) do
    results = light(run)
    counts = Tally.counts(results)

    kept =
      counts
      |> Map.merge(%{
        done: done,
        left_out: left,
        passed: counts.passing == counts.cases and counts.cases > 0
      })
      |> Map.merge(Tally.took(results, run))

    run |> moved(:finish_apart, kept) |> settled(suite)
  end

  defp finished(%{why: why} = run, suite, done, left) do
    results = light(run)
    counts = Tally.counts(results)
    ran = struct(run, Map.merge(counts, %{state: :done, done: done, left_out: left}))
    ran = %{ran | passed: Gate.at_bar(ran) == :open}
    ran = %{ran | report: reports(results, ran, suite)}

    kept =
      Map.merge(counts, %{
        done: done,
        left_out: left,
        passed: ran.passed,
        report: ran.report,
        gates: Gates.decide(ran, suite.subject)
      })
      |> Map.merge(Tally.took(results, run))

    action = if(is_aside(why), do: :finish_apart, else: :finish)
    run |> moved(action, kept) |> settled(suite)
  end

  defp light(run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.deselect([:tries])
    |> Ash.Query.load([:held, :unpriced])
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp reports(results, run, suite) do
    for report <- Evals.parts(:eval_reports, suite.subject),
        measure = fn -> results |> report.measure(%{run: run, suite: suite}) |> Kept.plain() end,
        {:ok, kept} <- [Chain.attempt(Events.eval_reports(), report, measure, &is_map/1)],
        kept != %{},
        into: %{},
        do: {Plugins.key(report), kept}
  end

  @doc """
  Ends the run of `suite` that runs, if one does, as failed with `sentence`: what is left when its
  job stopped with an error after its tries.
  """
  @spec failed(EvalSuite.t(), String.t()) :: :ok
  def failed(suite, sentence) do
    case running(suite) do
      nil -> :ok
      run -> run |> ended(suite, :fail, sentence) |> then(fn _run -> :ok end)
    end
  end

  # Ends a run before its last example (`:fail`, `:halt`); its gates are not checked.
  defp ended(run, suite, action, sentence) do
    failure = String.slice(sentence, 0, @failure)
    ended = struct(run, state: :stopped, failure: failure)
    kept = %{failure: failure, gates: Gates.decide(ended, suite.subject)}

    run
    |> moved(action, Map.merge(kept, ran(action, run)))
    |> settled(suite)
  end

  defp ran(:halt, run), do: Tally.so_far(run)
  defp ran(:fail, _run), do: %{}

  # A run that ended meanwhile (a person stopped it) stays as it is.
  defp moved(run, action, input) do
    run
    |> Ash.Changeset.for_update(action, input, tenant: run.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, run} -> {:moved, run}
      {:error, error} -> if stale?(error), do: reload(run), else: raise(error)
    end
  end

  defp settled({:moved, run}, suite) do
    :ok = Sealed.decided(run)
    :ok = Evals.dropped(run, suite.subject)
    Gates.settle(run, suite.subject)
    if to_next?(run), do: FullRuns.next(run.full_run_id, run.site_id)
    run
  end

  defp settled(run, _suite), do: run

  defp to_next?(%{why: "baseline"}), do: false
  defp to_next?(run) when goes_on(run), do: false
  defp to_next?(_run), do: true

  defp reload(run), do: Ash.get!(EvalRun, run.id, tenant: run.site_id, authorize?: false)

  ## Small things

  defp since(started), do: System.monotonic_time(:millisecond) - started

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
