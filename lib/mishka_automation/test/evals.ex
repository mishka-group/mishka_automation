# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Evals do
  @moduledoc """
  Eval suites in a test (#328), of Automation or of an extension that adds a part of its own
  (`MishkaAutomation.Evals`, `docs/evals-plugins.md`): a suite of any subject (`suite!/3`), its
  examples (`example!/3`), a run asked and run at once through the real job (`run!/2`), what
  it gave (`results/1`, `assert_example/3`), and a run of every suite of a site (`full_run!/2`).

      use MishkaAutomation.Test.Case, async: false

      import MishkaAutomation.Test.Evals

      setup :automation_site

      test "the shop finds red shoes that are in stock", ctx do
        :ok = plug_in(:eval_subjects, MyShop.Evals.Hooks.Subjects)
        :ok = plug_in(:checks, MyShop.Evals.Hooks.Checks)

        suite = suite!(ctx.site, "my_shop.search")

        example!(suite, "red shoes",
          input: %{"words" => "red shoes"},
          expect: [{"my_shop.in_stock", %{least: 1}}]
        )

        run = run!(suite)
        assert run.passing == 1
        assert_example(run, "red shoes", state: :pass)
      end

  A check has a contract of its own, held by one `use` line (`MishkaAutomation.Test.CheckCase`);
  a source's, a report's and a gate's is `assert_part/2`, and shipped examples are proven by
  `assert_baselines/2`.
  """

  import ExUnit.Assertions

  require Ash.Query

  alias MishkaAutomation.{
    EvalCase,
    EvalFullRun,
    EvalResult,
    EvalRun,
    Evals,
    EvalSuite,
    Plugins,
    PromptShadow,
    Scope
  }

  alias MishkaAutomation.Evals.{Baseline, Example, Gates, Kept, Provide, Trial, Verdict}

  @doc """
  The suite of `subject` on `site`, made when it has none; `opts` change its settings (`bar:`,
  `stops:`, `runs_on:`, `after_changes:`), as the system, and `reader:` whom it reads as.
  """
  @spec suite!(map(), String.t(), keyword()) :: EvalSuite.t()
  def suite!(site, subject, opts \\ []) do
    {reader, settings} = Keyword.pop(opts, :reader)
    {:ok, suite} = Evals.suite(subject, site.id)

    suite
    |> Ash.Changeset.for_update(:configure, Map.new(settings), tenant: site.id, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:reader_id, (reader && reader.id) || suite.reader_id)
    |> Ash.update!()
    |> Ash.load!(:cases_count, tenant: site.id, authorize?: false)
  end

  @doc """
  Takes the examples the core ships for its own parts (`automation.shipped`) out of the calling test, so a
  new site's suites hold only what the test puts there. The event is the node's: `async: false`.
  """
  @spec without_shipped!() :: :ok
  def without_shipped! do
    hook = Module.concat(MishkaAutomation, "AI.Hooks.EvalSources")
    {:ok, _stopped} = MishkaInstaller.Event.Event.stop(:name, hook, false)
    ExUnit.Callbacks.on_exit(fn -> MishkaInstaller.Event.Event.enable(hook, false) end)
    :ok
  end

  @doc """
  An example of `suite` written by hand (`MishkaAutomation.EvalCase :add`), as the system: its
  `input:`, what it `expect:`s, and `held:`. Each expected one is a check's key, `{key, options}` or
  `{key, options, must: true}`.
  """
  @spec example!(EvalSuite.t(), String.t(), keyword()) :: EvalCase.t()
  def example!(suite, name, opts) do
    EvalCase
    |> Ash.Changeset.for_create(
      :add,
      %{
        suite_id: suite.id,
        name: name,
        input: Keyword.get(opts, :input, %{}),
        expect: opts |> Keyword.fetch!(:expect) |> Enum.map(&expected/1),
        held: Keyword.get(opts, :held, false)
      },
      tenant: suite.site_id,
      authorize?: false
    )
    |> Ash.create!()
  end

  @doc "The examples of `suite`, those people wrote and those a source ships, by name."
  @spec examples(EvalSuite.t()) :: [EvalCase.t()]
  def examples(suite) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  defp expected(check) when is_binary(check), do: expected({check, %{}, []})
  defp expected({check, options}), do: expected({check, options, []})

  defp expected({check, options, opts}),
    do: %{"check" => check, "options" => options, "must" => Keyword.get(opts, :must, false)}

  @doc """
  Asks a run of `suite` (`why:`, `"hand"` unless named; `for:` what to try in place of what is
  live) and runs its job now. Answers the run it made, its results loaded.
  """
  @spec run!(EvalSuite.t(), keyword()) :: EvalRun.t()
  def run!(suite, opts \\ []) do
    :ok = Evals.ask(suite.subject, suite.site_id, Keyword.get(opts, :why, "hand"), opts[:for])
    drain!()
    last_run(suite)
  end

  @doc """
  The suite of `workflow` (`workflow.steps`, #330), made when it has none, which acts as `reader`;
  `opts` change its settings, as `suite!/3` does. The examples the workflow's template brought are
  removed, so a test runs its own only; `template_examples: true` keeps them.
  """
  @spec workflow_suite!(map(), map(), keyword()) :: EvalSuite.t()
  def workflow_suite!(workflow, reader, opts \\ []) do
    {brought?, opts} = Keyword.pop(opts, :template_examples, false)
    Provide.missing(workflow.site_id)

    suite =
      EvalSuite
      |> Ash.Query.filter(workflow_id == ^workflow.id)
      |> Ash.read_one!(tenant: workflow.site_id, authorize?: false, not_found_error?: true)
      |> Ash.Changeset.for_update(:configure, Map.new(opts), authorize?: false)
      |> Ash.Changeset.force_change_attribute(:reader_id, reader.id)
      |> Ash.update!()

    if !brought?, do: suite |> examples() |> Enum.each(&unshipped!/1)
    suite
  end

  defp unshipped!(%{source: "workflow.template"} = example),
    do: Ash.destroy!(example, action: :remove, authorize?: false)

  defp unshipped!(_own), do: :ok

  @doc """
  Asks a run of a workflow's suite as `actor` ("Run it now") and runs it to its end: its job waits
  for each trial (`MishkaAutomation.Evals.Trial`), so it runs in a task while the test runs the
  engine's queues each time a trial starts. Answers the run, its results loaded.
  """
  @spec try!(EvalSuite.t(), map()) :: EvalRun.t()
  def try!(suite, actor) do
    {:ok, _asked} = Scope.update(suite, :ask, %{}, actor)
    tried!(suite)
  end

  @doc "Runs a run of a workflow's `suite` that was asked already, a press on its page, as `try!/2` does."
  @spec tried!(EvalSuite.t()) :: EvalRun.t()
  def tried!(suite) do
    :ok = with_trials(&drain!/0)
    last_run(suite)
  end

  @doc """
  One look of a prompt that runs in `shadow` (`MishkaAutomation.PromptShadow`), as its job does each minute,
  run to its end. Answers it with its counts.
  """
  @spec shadowed!(PromptShadow.t()) :: PromptShadow.t()
  def shadowed!(shadow) do
    AshOban.run_trigger(shadow, :look)
    :ok = with_trials(&drain!/0)

    Ash.get!(PromptShadow, shadow.id,
      load: [:asked, :compared, :draft_passed, :live_passed, :worse, :better, :cost],
      tenant: shadow.site_id,
      authorize?: false
    )
  end

  defp with_trials(work) do
    [event] = events = [Trial.event()]
    ref = :telemetry_test.attach_event_handlers(self(), events)
    task = Task.async(work)
    :ok = engine_runs(event, ref, Process.monitor(task.pid))
    Task.await(task)
    :telemetry.detach(ref)
  end

  defp engine_runs(event, ref, ended) do
    receive do
      {^event, ^ref, _count, _trial} ->
        MishkaAutomation.Test.Engine.drain(except: [:knowledge_eval])
        engine_runs(event, ref, ended)

      {:DOWN, ^ended, :process, _pid, _why} ->
        :ok
    end
  end

  @doc """
  Runs every suite of `site` as `actor` ("Run every suite", `MishkaAutomation.EvalFullRun`) through
  the real jobs, one suite after the other, to its end. Answers it with its sums loaded.
  """
  @spec full_run!(map(), map()) :: EvalFullRun.t()
  def full_run!(site, actor) do
    {:ok, full} = Scope.create(EvalFullRun, :start, %{}, actor, site.id)
    ended!(full, length(full.suite_ids) + 1)
  end

  defp ended!(full, turns) do
    Oban.drain_queue(queue: :automation, with_safety: false)
    drain!()

    case summed(full) do
      %{state: :running} when turns > 0 -> ended!(full, turns - 1)
      ended -> ended
    end
  end

  defp summed(full) do
    Ash.get!(EvalFullRun, full.id,
      tenant: full.site_id,
      authorize?: false,
      load: [:ran, :ended, :could_not, :cases, :passing, :no_result, :reused, :worse, :cost, :ms]
    )
  end

  @doc "Runs every eval job that waits, its scheduled ones too."
  @spec drain!() :: map()
  def drain! do
    Oban.drain_queue(
      queue: :knowledge_eval,
      with_safety: false,
      with_scheduled: true,
      with_recursion: true
    )
  end

  @doc "The newest run of `suite`, however it ended, with its results; nil when it never ran."
  @spec last_run(EvalSuite.t()) :: EvalRun.t() | nil
  def last_run(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.load(:results)
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  @doc "The results of `run`, by the example's name."
  @spec results(EvalRun.t()) :: %{String.t() => EvalResult.t()}
  def results(run) do
    run
    |> Ash.load!(:results, tenant: run.site_id, authorize?: false)
    |> Map.fetch!(:results)
    |> Map.new(&{&1.name, &1})
  end

  @doc "The verdict that decided `result`."
  @spec verdict(EvalResult.t()) :: Verdict.t() | nil
  def verdict(result), do: Verdict.deciding(result.verdicts)

  @doc """
  Asserts the example `name` of `run` gave what `expected` says, and answers its result: a field of
  the result (`state:`, `change:`, `passed:`), or of the verdict that decided it (`check:`,
  `status:`, `reason:`, `measure:`, `evidence:`, which holds at least what is named).
  """
  @spec assert_example(EvalRun.t(), String.t(), keyword()) :: EvalResult.t()
  def assert_example(run, name, expected) do
    result = Map.get(results(run), name)
    assert result, "the run has no result for #{inspect(name)}"
    for {key, value} <- expected, do: said!(name, key, value, result, verdict(result))
    result
  end

  @doc """
  The contract of a source, a report or a gate, `part`, on a `run` its suite made with it plugged
  in; a check's is `MishkaAutomation.Test.CheckCase`. It holds that:

    * every example a source offers is kept under its name, so none was refused or already taken;
    * what a report keeps can be kept, a run with no result is no error for it, and what it says
      are sentences;
    * a gate never opens on a run that was stopped or could not run, whatever its counts are.
  """
  @spec assert_part(EvalRun.t(), module()) :: :ok
  def assert_part(run, part) do
    suite = Ash.get!(EvalSuite, run.suite_id, tenant: run.site_id, authorize?: false)
    run = Ash.load!(run, :results, tenant: run.site_id, authorize?: false)

    [offer: 1, measure: 2, decide: 1]
    |> Enum.find(fn {name, arity} -> function_exported?(part, name, arity) end)
    |> case do
      {:offer, 1} -> source!(part, suite)
      {:measure, 2} -> report!(part, run, suite)
      {:decide, 1} -> gate!(part, run, suite)
      nil -> flunk("#{inspect(part)} is no source, report or gate")
    end
  end

  @doc """
  That each of `examples`, as a source offers them, tells good work from none
  (`MishkaAutomation.Evals.Baseline`): its `reference` passes every check, and doing nothing does not,
  unless it is `quiet`. `context` is what the checks read besides, such as a `site_id`.
  """
  @spec assert_baselines([map()], map()) :: :ok
  def assert_baselines(examples, context \\ %{}) do
    assert examples != [], "there is no example to prove"

    for shape <- examples do
      assert {:ok, example} = Example.builder(shape), "an example does not build"
      assert Baseline.broken([example], context) == nil
    end

    :ok
  end

  defp source!(source, suite) do
    assert {:ok, offered} = source.offer(suite)
    key = Plugins.key(source)
    kept = for %{source: ^key, name: name} <- examples(suite), do: name

    assert Enum.sort(kept) == offered |> Enum.map(&offered_name/1) |> Enum.sort(),
           "the examples #{inspect(source)} offers are not the ones the suite keeps"

    :ok
  end

  defp offered_name(shape) do
    assert {:ok, example} = Example.builder(shape), "an example it offers does not build"
    example.name
  end

  defp report!(report, run, suite) do
    context = %{run: run, suite: suite}

    for results <- [run.results, []] do
      kept = results |> report.measure(context) |> Kept.plain()
      assert kept |> JSON.encode!() |> JSON.decode!() == kept

      if function_exported?(report, :say, 2) and kept != %{} do
        said = report.say(kept, context)
        assert is_list(said) and Enum.all?(said, &is_binary/1)
      end
    end

    :ok
  end

  defp gate!(gate, run, suite) do
    key = Plugins.key(gate)

    for state <- [:stopped, :failed] do
      ended = struct(run, state: state, done: 0, passing: run.cases, no_result: 0)
      said = ended |> Gates.decide(suite.subject) |> Map.get(key)

      assert Map.get(said || %{}, "said", "not_checked") == "not_checked",
             "#{inspect(gate)} answered #{inspect(said)} of a run that did not finish"
    end

    :ok
  end

  defp said!(name, :evidence, %{} = value, _result, verdict) do
    for {key, value} <- value,
        do: same!(name, key, value, verdict && verdict.evidence[to_string(key)])
  end

  defp said!(name, key, value, _result, verdict)
       when key in [:check, :status, :reason, :measure],
       do: same!(name, key, value, verdict && Map.fetch!(verdict, key))

  defp said!(name, key, value, result, _verdict),
    do: same!(name, key, value, Map.fetch!(result, key))

  defp same!(name, key, value, found) do
    assert found == value,
           "#{inspect(name)}: #{key} is #{inspect(found)}, not #{inspect(value)}"
  end
end
