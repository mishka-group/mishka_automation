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
  suite of hours never meets Oban's rescue. A job that died, or a node that went away, leaves the
  run `:running`: the next job prepares again and runs only the examples with no result. When what
  is tested is another version by then, the run ends as stopped and a new one begins for the same
  reason, so no run mixes two versions.

  ## What it reuses

  A subject that is `repeatable` gives the same version of an example the same result, so an
  example with the same input, the same checks and the same number of tries as in the last done run
  of the same version keeps that verdict (`reused_id`) and is not asked again.

  ## What it may cost

  A suite with a `cap` asks a few examples at a time: only as many as the room left holds at their
  worst (`c:MishkaAutomation.Evals.Subject.worst/2`), those that did not pass last time first, then the
  newest. When not one more fits, the run ends as done with the rest counted in `left_out`, so it
  never costs more than its cap.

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

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.Limits
  alias MishkaAutomation.{EvalCase, EvalResult, EvalRun, Evals, EvalSuite, Events, Plugins}

  alias MishkaAutomation.Evals.{
    Comparison,
    Example,
    FullRuns,
    Gate,
    Gates,
    Grader,
    Kept,
    Night,
    Shipped,
    Subject,
    Verdict
  }

  alias MishkaAutomation.Helpers.Chain

  @tasks MishkaAutomation.Evals.Tasks
  @batch 20
  @every 2_000
  @failure 500

  @doc "The supervisor of the tries."
  @spec tasks() :: atom()
  def tasks, do: @tasks

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn %{data: suite} = changeset ->
      case run(suite) do
        :nothing -> changeset
        :later -> snoozed(changeset, 1)
        :ended -> again(changeset, suite)
      end
    end)
  end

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
  `:ended` when the run ended, `:later` when it has more to do, `:nothing` when nothing was asked.
  """
  @spec run(EvalSuite.t()) :: :ended | :later | :nothing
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
      by_id: if(why in ["hand", "case"], do: suite.asked_by_id),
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
        begun(subject, suite, ask, prepared, started)

      {{:ok, %{version: version} = prepared}, %{version: version}} ->
        work(run, subject, suite, prepared, started)

      {{:ok, prepared}, run} ->
        ended(run, suite, :halt, said(gettext_noop("What it tests changed while it ran.")))
        begun(subject, suite, ask, prepared, started)
    end
  end

  defp begun(subject, suite, ask, prepared, started) do
    :ok = Shipped.in_step(suite)

    suite
    |> begin(ask, prepared, count(suite, ask.for))
    |> work(subject, suite, prepared, started)
  end

  defp prepared(nil, _suite, _ask),
    do: {:error, said(gettext_noop("What this suite tests is not installed now."))}

  defp prepared(subject, suite, ask) do
    prepare = fn -> subject.prepare(suite, ask.for) end

    case Chain.attempt(Events.eval_subjects(), subject, prepare, &prepared?/1) do
      {:ok, {:ok, prepared}} -> {:ok, %{prepared | version: version(prepared.version)}}
      {:ok, {:error, sentence}} -> {:error, sentence}
      :failed -> {:error, broke(subject)}
    end
  end

  defp prepared?({:ok, %{state: _state, version: _version}}), do: true
  defp prepared?({:error, sentence}), do: is_binary(sentence)
  defp prepared?(_other), do: false

  defp version(version) when is_binary(version) and byte_size(version) in 1..200, do: version
  defp version(version), do: Comparison.key(version)

  defp count(suite, asked_for),
    do: suite |> cases(asked_for) |> Ash.count!(tenant: suite.site_id, authorize?: false)

  # The suite's examples, or the one a person asked to try again.
  defp cases(suite, %{"case_id" => id}),
    do: Ash.Query.filter(EvalCase, suite_id == ^suite.id and id == ^id)

  defp cases(suite, _asked_for), do: Ash.Query.filter(EvalCase, suite_id == ^suite.id)

  # The run and the ask it takes, in one transaction: a job that dies in between leaves the ask.
  defp begin(suite, ask, prepared, count) do
    subject = subject(suite)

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
              about: prepared[:about] || %{},
              asked_for: ask.for,
              against_id: last_done(suite),
              tries: tries(suite, subject),
              bar: suite.bar,
              cap: cap(suite, ask),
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

  # What one run of the suite may cost, and in the night what the night has left for it.
  defp cap(suite, %{why: "night", full_run_id: id}) when is_binary(id) do
    spent =
      EvalRun
      |> Ash.Query.filter(full_run_id == ^id and not is_nil(cost))
      |> Ash.sum!(:cost, tenant: suite.site_id, authorize?: false)
      |> Kernel.||(Decimal.new(0))

    left = Decimal.max(Decimal.sub(Night.of(suite.site_id).cap, spent), 0)
    if suite.cap, do: Decimal.min(suite.cap, left), else: left
  end

  defp cap(suite, _ask), do: suite.cap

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
    {against, before} = against(run)
    done = done(run)

    job = %{
      run: run,
      suite: suite,
      subject: subject,
      values: values,
      state: prepared.state,
      before: before,
      same_tries?: against != nil and against.tries == run.tries,
      repeats?:
        run.why != "case" and values.repeatable and against != nil and
          against.version == run.version,
      started: started
    }

    {kept, fresh} =
      suite
      |> examples(run.asked_for, always(subject))
      |> Enum.reject(&MapSet.member?(done, &1.example.id))
      |> Enum.split_with(&reusable?(&1, job))

    progress = %{
      job: job,
      rows: Enum.map(kept, &reused(&1, job)),
      done: MapSet.size(done),
      total: MapSet.size(done) + length(kept) + length(fresh),
      at: System.monotonic_time(:millisecond)
    }

    fresh |> affordable(job) |> Enum.reduce_while(progress, &gathered/2) |> over(job)
  end

  # The run it is compared with, and each example's result there: light, without the outcomes.
  defp against(%{against_id: nil}), do: {nil, %{}}

  defp against(run) do
    against =
      EvalRun
      |> Ash.Query.filter(id == ^run.against_id)
      |> Ash.Query.select([:id, :tries, :version])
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
        :asked_at
      ])
      |> Ash.read!(tenant: run.site_id, authorize?: false)
      |> Map.new(&{&1.case_id, &1})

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

  defp examples(suite, asked_for, always) do
    suite
    |> cases(asked_for)
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Enum.map(fn kase ->
      kase |> Example.of() |> measured_by(always) |> Map.put(:at, kase.inserted_at)
    end)
  end

  # An example with its checks made ready once: their modules, options, versions and fingerprint.
  defp measured_by(example, always) do
    checks = Enum.map(example.expect ++ always, &check/1)

    %{
      example: example,
      checks: checks,
      example_key: Comparison.example_key(example.input),
      checks_key: Comparison.checks_key(checks)
    }
  end

  defp check(expected) do
    check = %{
      key: expected.check,
      must: expected.must,
      given: expected.options,
      grader: nil,
      version: "none",
      options: nil
    }

    with {:ok, grader} <- Plugins.fetch(:checks, expected.check),
         ready = fn -> ready(grader, expected.options) end,
         {:ok, {:ok, options, version}} <-
           Chain.attempt(Events.checks(), grader, ready, &ready?/1) do
      %{check | grader: grader, options: options, version: version}
    else
      :error ->
        Map.put(check, :said, gettext_noop("The check {$check} is not installed now."))

      :failed ->
        Map.put(check, :said, gettext_noop("The check {$check} failed."))

      {:ok, {:error, _errors}} ->
        Map.put(check, :said, gettext_noop("The check {$check} cannot read its options."))
    end
  end

  defp ready(grader, given) do
    with {:ok, options} <- Grader.options(grader, given),
         do: {:ok, options, Grader.version(grader, options)}
  end

  defp ready?({:ok, _options, version}), do: is_binary(version) and version != ""
  defp ready?({:error, _errors}), do: true
  defp ready?(_other), do: false

  # Without a cap, or of a subject that costs nothing, every example is asked. With one, a wave at a
  # time that fits the room left even at its worst; `{:capped, count}` says how many are left when
  # none does.
  defp affordable(fresh, %{run: %{cap: nil}} = job), do: tried(fresh, job)

  defp affordable(fresh, job) do
    if function_exported?(job.subject, :worst, 2), do: capped(fresh, job), else: tried(fresh, job)
  end

  defp capped(fresh, job) do
    Stream.resource(
      fn -> {first_in_line(fresh, job), spent(job.run)} end,
      fn
        {[], spent} ->
          {:halt, {[], spent}}

        {left, spent} ->
          case wave(left, Decimal.sub(job.run.cap, spent), job) do
            {[], left} ->
              {[{:capped, length(left)}], {[], spent}}

            {wave, left} ->
              tries = wave |> tried(job) |> Enum.to_list()
              {tries, {left, tries |> List.flatten() |> Enum.reduce(spent, &paid/2)}}
          end
      end,
      fn _left -> :ok end
    )
  end

  defp first_in_line(fresh, job) do
    Enum.sort_by(fresh, fn %{example: %{id: id}, at: at} ->
      passed? = match?(%{state: :pass}, job.before[id])
      {passed? or not is_map_key(job.before, id), -DateTime.to_unix(at, :microsecond)}
    end)
  end

  # The next examples in line that fit the room together; one too dear for it is passed over, so it
  # never keeps out the ones behind it.
  defp wave(left, room, job) do
    {fitting, others, _room} =
      Enum.reduce(left, {[], [], room}, fn item, {fitting, others, room} ->
        after_it =
          if length(fitting) < job.values.at_once, do: Decimal.sub(room, worst(item, job))

        if after_it && not Decimal.negative?(after_it),
          do: {[item | fitting], others, after_it},
          else: {fitting, [item | others], room}
      end)

    {Enum.reverse(fitting), Enum.reverse(others)}
  end

  defp worst(item, job),
    do: item.example |> job.subject.worst(job.state) |> Decimal.mult(job.run.tries)

  defp paid(%{cost: %Decimal{} = cost}, spent), do: Decimal.add(cost, spent)
  defp paid(_free, spent), do: spent

  # What the slices of this run before this one cost.
  defp spent(run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id and not is_nil(cost))
    |> Ash.sum!(:cost, tenant: run.site_id, authorize?: false)
    |> Kernel.||(Decimal.new(0))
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
          not match?({:stop, _sentence}, first),
          item = handed(item, first, job.suite.site_id),
          first[:once] != true,
          do: item

    others =
      others
      |> units(2..tries//1)
      |> asked(job)
      |> Enum.group_by(fn
        {:stop, _sentence} = stop -> stop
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

    unasked(item, try, sentence, :timer.seconds(job.values.seconds), job)
  end

  defp answered({:exit, {{item, try}, _reason}}, job),
    do: unasked(item, try, broke(job.subject), 0, job)

  defp attempt(item, try, job) do
    started = System.monotonic_time(:millisecond)
    ask = fn -> item.example |> job.subject.outcome(job.state) |> plained() end

    case Chain.attempt(Events.eval_subjects(), job.subject, ask, &outcome?/1) do
      {:ok, {:ok, outcome}} -> judged(item, try, outcome, started, job)
      {:ok, {:no_result, sentence}} -> unasked(item, try, sentence, since(started), job)
      {:ok, {:stop, sentence}} -> {:stop, sentence}
      :failed -> unasked(item, try, broke(job.subject), since(started), job)
    end
  end

  defp plained({:ok, %{data: data} = outcome}) when is_map(data),
    do:
      {:ok,
       %{
         data: Kept.plain(data),
         cost: outcome |> Map.get(:cost) |> Verdict.dollars(),
         kept: outcome |> Map.get(:kept, %{}) |> Kept.plain(),
         once: Map.get(outcome, :once) == true
       }}

  defp plained(answer), do: answer

  defp outcome?({:ok, %{data: _data, cost: cost}}), do: cost?(cost)
  defp outcome?({kind, sentence}) when kind in [:no_result, :stop], do: is_binary(sentence)
  defp outcome?(_other), do: false

  defp cost?(cost), do: is_nil(cost) or is_struct(cost, Decimal)

  defp judged(item, try, outcome, started, job) do
    verdicts = Enum.map(item.checks, &verdict(&1, item, try, outcome, job))
    {kept, cut?} = Kept.data(outcome.data)

    %{
      item: item,
      try: try,
      status: status(verdicts),
      verdicts: verdicts,
      outcome: kept,
      cut: cut?,
      cost: Enum.reduce(verdicts, outcome.cost, &sum(&1.cost, &2)),
      kept: outcome.kept,
      once: outcome.once,
      ms: since(started)
    }
  end

  defp verdict(%{grader: nil} = check, _item, try, _outcome, _job),
    do: stamped(Verdict.no_result(said(check.said, check: check.key)), check, try, :code, 0)

  defp verdict(check, item, try, outcome, job) do
    started = System.monotonic_time(:millisecond)

    context = %{
      example: item.example,
      try: try,
      site_id: job.suite.site_id,
      suite_id: job.suite.id,
      run_id: job.run.id
    }

    grade = fn ->
      check.grader.grade(%{data: outcome.data}, check.options, context)
      |> Verdict.stamped(stamp(check, try, Grader.source(check.grader), since(started)))
    end

    case Chain.attempt(Events.checks(), check.grader, grade, &match?({:ok, _verdict}, &1)) do
      {:ok, {:ok, verdict}} ->
        verdict

      :failed ->
        stamped(Verdict.no_result(broke(check.grader)), check, try, :code, since(started))
    end
  end

  defp stamped(answer, check, try, source, ms) do
    {:ok, verdict} = Verdict.stamped(answer, stamp(check, try, source, ms))
    verdict
  end

  defp stamp(check, try, source, ms),
    do: %{
      check: check.key,
      check_version: check.version,
      must: check.must,
      source: source,
      try: try,
      ms: ms
    }

  # A try with nothing to read: the subject says why, in a verdict of its own.
  defp unasked(item, try, sentence, ms, job) do
    check = %{key: job.suite.subject, version: "none", must: false}

    %{
      item: item,
      try: try,
      status: :no_result,
      verdicts: [stamped(Verdict.no_result(sentence), check, try, :code, ms)],
      outcome: nil,
      cut: false,
      cost: nil,
      ms: ms
    }
  end

  @doc """
  How a try did, from its checks: it fails when one fails, has no result when one could not be
  judged or none read it, and passes otherwise.

      iex> alias MishkaAutomation.Evals.Runner
      iex> Runner.status([%{status: :pass}, %{status: :no_result}, %{status: :fail}])
      :fail
      iex> Runner.status([%{status: :pass}, %{status: :skipped}])
      :pass
      iex> Runner.status([%{status: :skipped}])
      :no_result
  """
  @spec status([%{status: atom()}]) :: :pass | :fail | :no_result
  def status(verdicts) do
    statuses = Enum.map(verdicts, & &1.status)

    cond do
      :fail in statuses -> :fail
      :no_result in statuses -> :no_result
      :pass in statuses -> :pass
      true -> :no_result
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

  defp gathered(tries, %{job: job} = progress) do
    case Enum.find(tries, &match?({:stop, _sentence}, &1)) do
      {:stop, sentence} ->
        {:halt, {:stop, sentence, progress}}

      nil ->
        %{progress | rows: [row(tries, job) | progress.rows]} |> written() |> step(job)
    end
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
        verdicts: Enum.flat_map(tries, fn try -> Enum.map(try.verdicts, &Verdict.dump/1) end),
        tries: Enum.map(tries, &kept_try/1),
        asked_at: DateTime.utc_now(),
        ms: Enum.sum_by(tries, & &1.ms),
        cost: Enum.reduce(tries, nil, &sum(&1.cost, &2))
      },
      job
    )
  end

  defp kept_try(try) do
    %{
      "try" => try.try,
      "status" => to_string(try.status),
      "outcome" => try.outcome,
      "cut" => try.cut,
      "ms" => try.ms,
      "cost" => try.cost && Decimal.to_string(try.cost, :normal)
    }
  end

  defp compared(row, %{run: %{against_id: nil}}), do: Map.put(row, :change, nil)

  defp compared(row, job) do
    before = Map.get(job.before, row.case_id)
    Map.put(row, :change, Comparison.change(row, before, job.same_tries?))
  end

  defp reusable?(item, %{repeats?: true, same_tries?: true} = job) do
    case Map.get(job.before, item.example.id) do
      %{state: state} = before when state in [:pass, :fail] ->
        before.example_key == item.example_key and before.checks_key == item.checks_key

      _none ->
        false
    end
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

  defp over(:gone, job), do: {:ended, reload(job.run)}

  defp over({:later, progress}, job) do
    case flushed(progress) do
      :gone -> {:ended, reload(job.run)}
      _kept -> {:later, reload(job.run)}
    end
  end

  defp over({:stop, sentence, progress}, job) do
    case flushed(progress) do
      :gone -> {:ended, reload(job.run)}
      _kept -> {:ended, job.run |> reload() |> ended(job.suite, :fail, sentence)}
    end
  end

  defp over({:capped, left, progress}, job), do: done(progress, job, left)
  defp over(progress, job), do: done(progress, job, 0)

  defp done(progress, job, left) do
    case flushed(progress) do
      :gone ->
        {:ended, reload(job.run)}

      %{done: 0} when left > 0 ->
        sentence = said(gettext_noop("One case alone may cost more than this run may."))
        {:ended, ended(job.run, job.suite, :fail, sentence)}

      %{done: done} ->
        {:ended, finished(job.run, job.suite, done, left)}
    end
  end

  # One example tried again: its result is kept, and nothing is said of the suite.
  defp finished(%{why: "case"} = run, suite, done, left) do
    results = light(run)
    counts = counts(results)

    kept =
      counts
      |> Map.merge(%{
        done: done,
        left_out: left,
        passed: counts.passing == counts.cases and counts.cases > 0
      })
      |> Map.merge(took(results, run))

    run |> moved(:finish_apart, kept) |> settled(suite)
  end

  defp finished(run, suite, done, left) do
    results = light(run)
    counts = counts(results)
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
      |> Map.merge(took(results, run))

    run |> moved(:finish, kept) |> settled(suite)
  end

  defp took(results, run),
    do: %{
      cost: Enum.reduce(results, nil, &sum(&1.cost, &2)),
      ms: DateTime.diff(DateTime.utc_now(), run.started_at, :millisecond)
    }

  defp light(run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.deselect([:tries])
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp counts(results) do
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

    run
    |> moved(action, %{failure: failure, gates: Gates.decide(ended, suite.subject)})
    |> settled(suite)
  end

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
    Gates.settle(run, suite.subject)
    FullRuns.next(run.full_run_id, run.site_id)
    run
  end

  defp settled(run, _suite), do: run

  defp reload(run), do: Ash.get!(EvalRun, run.id, tenant: run.site_id, authorize?: false)

  ## Small things

  defp since(started), do: System.monotonic_time(:millisecond) - started

  defp sum(nil, total), do: total
  defp sum(cost, nil), do: cost
  defp sum(cost, total), do: Decimal.add(cost, total)

  defp broke(module), do: said(gettext_noop("{$module} failed."), module: inspect(module))

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
