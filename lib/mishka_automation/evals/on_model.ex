# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.OnModel do
  @moduledoc """
  The same examples on another model, before anyone switches to it (#334): "Try it now" on a suite's
  Models tab, "Try a model" on Evals and "Try it first" on a job of the settings.

    * `asking/3` is what a suite is asked for (`MishkaAutomation.EvalSuite :ask` with `model`): its
      workflow as it runs now with that model on its steps, each example beside its answer of now
      (`MishkaAutomation.Evals.Runner`). It changes nothing.
    * `fallback/1` is the same of the models its jobs fall back to, which a night that asked and a trial of
      a model try too, at most once a week while nothing changed; `fallen_back/2` is what it said.
    * `table/2` is the Models tab: the model in use and each one tried, with the share that passes, its
      counts, what a run costs and takes.
    * `standing/2` reads one of them against the suite's bar. A model that is under it for sure
      (`:under`) cannot be used; one under it that so few examples cannot prove (`:unsure`), and one not
      tried, asks first.
    * `MishkaAutomation.Evals.UseModel` puts one to use.

  Only a suite whose subject says how is tried on another model: a workflow's with
  `c:MishkaAutomation.Evals.Subject.with_tried/3`, one with no workflow with its `tries_models`. A search asks none. A model
  that does its steps already is not tried again: the suite's own run says how it does.

  A suite is tried only on a model that passed "Safety" (`MishkaAutomation.Evals.Safety`), which is itself
  tried on any, always whole: some of its examples say nothing of a model.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalRun, Evals, EvalSuite, ModelJob, Plugins, Workflow}
  alias MishkaAutomation.Evals.{Comparison, Night, Numbers, Publish, Safety, SafetyWord, Trial}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @fifth 5
  @rows 10
  @columns 4
  @safety Safety.subject()

  @typedoc "Where a run stands at the bar of its suite."
  @type standing :: :above | :unsure | :under | :none

  @typedoc "A model on the Models tab: `run` is its newest whole trial, or the suite's last run for the one in use."
  @type row :: %{
          id: String.t(),
          name: String.t(),
          note: String.t() | nil,
          in_use?: boolean(),
          run: EvalRun.t() | nil,
          standing: standing(),
          pale?: boolean(),
          old?: boolean(),
          held: SafetyWord.t() | nil,
          safety: :passed | {:failed | :older, String.t()} | nil
        }

  @doc "Whether the examples of `suite` can be tried on another model."
  @spec tries?(EvalSuite.t()) :: boolean()
  def tries?(%{kind: :workflow} = suite), do: subject(suite) != nil

  def tries?(suite) do
    case Plugins.fetch(:eval_subjects, suite.subject) do
      {:ok, subject} -> Plugins.values(subject).tries_models
      :error -> false
    end
  end

  defp subject(suite) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- Code.ensure_loaded?(subject) and function_exported?(subject, :with_tried, 3) do
      subject
    else
      _none -> nil
    end
  end

  @doc """
  The models of `site_id` that can be tried (on, of a provider that is on, and past their first test) as
  `{label, row id}`; one that failed Safety is among them, so Safety can be tried on it again. Two reads.
  """
  @spec models(String.t() | nil) :: [{String.t(), String.t()}]
  def models(site_id), do: site_id |> Providers.connected() |> Providers.job_models(unsafe: true)

  @doc "Those of `models/1` that passed Safety, on which one case may be tried. At most six reads."
  @spec safe_models(String.t()) :: [{String.t(), String.t()}]
  def safe_models(site_id) do
    connected = Providers.connected(site_id)
    rows = for(%{models: models} <- connected, %{row: row} <- models, do: row)
    words = SafetyWord.of(rows, site_id)

    for {_name, id} = model <- Providers.job_models(connected),
        match?(%{said: :passed}, words[id]),
        do: model
  end

  @doc """
  Those of `safe_models/1` that are another model for `suite`: one that does all of its steps already is
  left out. Only one that the suite asks now is looked at closer.
  """
  @spec other_models(EvalSuite.t()) :: [{String.t(), String.t()}]
  def other_models(%{kind: :workflow} = suite) do
    used = in_use(suite)

    asked =
      for provider <- Providers.connected(suite.site_id),
          model <- provider.models,
          model.id in used,
          do: model.key

    suite.site_id
    |> safe_models()
    |> Enum.reject(fn {_name, id} ->
      id in asked and match?({:error, _why}, asking(suite, id))
    end)
  end

  def other_models(suite) do
    suite.site_id
    |> safe_models()
    |> Enum.reject(fn {_name, id} -> does_it?(suite, id) end)
  end

  @doc "Whether one case of `suite` can be tried alone on another model: Safety is only ever tried whole."
  @spec tries_case?(EvalSuite.t()) :: boolean()
  def tries_case?(%{subject: @safety}), do: false
  def tries_case?(suite), do: tries?(suite)

  ## Asking

  @doc """
  What `suite` is asked for to try the model `id`, or the sentence of why there is nothing to try. Of one
  `job` of the settings when `opts` names it; with `share: :fifth`, on one example in five, and with
  `case_id:` on that one alone.
  """
  @spec asking(EvalSuite.t(), String.t(), keyword()) :: {:ok, map()} | {:error, String.t()}
  def asking(suite, id, opts \\ [])

  def asking(%{kind: kind} = suite, id, opts) when kind != :workflow do
    with true <- tries?(suite), :ok <- known(suite, id), false <- does_it?(suite, id) do
      {:ok, only(%{"model" => id}, suite, opts[:case_id] || opts[:share])}
    else
      true -> {:error, nothing(nil)}
      false -> {:error, gettext("Only the suite of a workflow is tried this way.")}
      {:error, sentence} -> {:error, sentence}
    end
  end

  def asking(suite, id, opts) do
    tried = %{"model" => id} |> with_job(opts[:job])

    with :ok <- known(suite, id),
         {:ok, asked, _changed} <- asked(suite, tried) do
      {:ok, only(asked, suite, opts[:case_id] || opts[:share])}
    else
      :same -> {:error, nothing(nil)}
      :none -> {:error, nothing(opts[:job])}
      {:error, sentence} -> {:error, sentence}
    end
  end

  @doc """
  What `suite` is asked for to try the models its jobs fall back to; `:none` when no step has one, when they
  cannot be used, or when they answered the same work less than a week ago
  (`MishkaAutomation.Evals.Night.stale_days/0`).
  """
  @spec fallback(EvalSuite.t()) :: {:ok, map()} | :none
  def fallback(suite) do
    with true <- tries?(suite),
         {:ok, asked, _changed} <- asked(suite, %{"fallbacks" => true}),
         false <- lately?(suite, asked["mark"]) do
      {:ok, asked}
    else
      _nothing -> :none
    end
  end

  defp lately?(suite, mark) do
    since = DateTime.add(DateTime.utc_now(), 1 - Night.stale_days(), :day)

    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id and why in ["model", "fallback"])
    |> Ash.Query.filter(inserted_at > ^since and fragment("?->>'mark' = ?", asked_for, ^mark))
    |> Ash.exists?(tenant: suite.site_id, authorize?: false)
  end

  @doc "The newest run of `suite` on the models its jobs fall back to, as `actor` may read it; nil before the first. One read."
  @spec fallen_back(EvalSuite.t(), map()) :: EvalRun.t() | nil
  def fallen_back(suite, actor) do
    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, actor: actor, tenant: suite.site_id)
    |> Ash.Query.filter(suite_id == ^suite.id and why == "fallback" and state == :apart)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(actor: actor, tenant: suite.site_id)
  end

  defp nothing(nil), do: gettext("The steps use this model already.")
  defp nothing(_job), do: gettext("None of its steps does this job.")

  defp with_job(tried, nil), do: tried
  defp with_job(tried, job), do: Map.put(tried, "job", job)

  # A suite with no workflow asks jobs: when each of them has the model, its own run is that trial.
  defp does_it?(suite, id) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(subject, :jobs, 1),
         [_one | _more] = jobs <- subject.jobs(suite) do
      have?(jobs, id, suite.site_id)
    else
      _no_jobs -> false
    end
  end

  @doc "Whether each of `jobs` of `site_id` has the model `id` now. One query."
  @spec have?([String.t()], String.t(), String.t()) :: boolean()
  def have?(jobs, id, site_id) do
    having =
      ModelJob
      |> Ash.Query.filter(job in ^jobs and model_id == ^id)
      |> Ash.count!(tenant: site_id, authorize?: false)

    having == length(jobs)
  end

  # Tried on it, `suite` wants Safety's word first; Safety itself does not.
  defp known(%{site_id: site_id, subject: subject}, id) do
    tried = if(subject == Safety.subject(), do: nil, else: &SafetyWord.of(&1).why)
    known(site_id, id, tried)
  end

  @doc """
  Whether the model `id` of `site_id` may be put to use: on, of a provider that is on and has its key, past
  its first check, and not failed by Safety. Two reads, and up to two more to say why not.
  """
  @spec usable(String.t(), String.t()) :: :ok | {:error, String.t()}
  def usable(site_id, id), do: known(site_id, id, &Safety.failed/1)

  defp known(site_id, id, held) do
    found =
      for provider <- Providers.connected(site_id),
          %{key: ^id, off?: false, conformed?: true} = model <- provider.models,
          do: model

    case {found, held} do
      {[], _held} -> {:error, unusable(site_id, id)}
      {_found, nil} -> :ok
      {[%{row: row}], held} -> if(sentence = held.(row), do: {:error, sentence}, else: :ok)
    end
  end

  # A provider that lost its key is no connected one, so its models are looked for once more.
  defp unusable(site_id, id) do
    found =
      Enum.find_value(Providers.list(site_id), fn provider ->
        if(Enum.any?(provider.models, &(&1.key == id)), do: provider)
      end)

    case found do
      %{on?: false, needs: :address, name: name} ->
        gettext("{$provider} has no address now.", provider: name)

      %{on?: false, name: name} ->
        gettext("{$provider} has no key now.", provider: name)

      _off_or_gone ->
        gettext("This model is off, or did not pass its first check.")
    end
  end

  @doc """
  What `suite` is asked for to try `tried` (`c:MishkaAutomation.Evals.Subject.with_tried/3`) in its
  workflow as it runs now, beside that, and the steps it changes; `:same` when the models would be sent
  nothing else, `:none` when no step takes it.
  """
  @spec asked(EvalSuite.t(), map()) ::
          {:ok, map(), [%{id: String.t(), name: String.t()}]}
          | :same
          | :none
          | {:error, String.t()}
  def asked(suite, tried) do
    with %{} = workflow <- workflow(suite),
         {draft, _tested} = Trial.tested(workflow, %{}),
         changed when changed != draft <- put(draft, suite, tried),
         {:ok, now} <- definition(draft, workflow),
         {:ok, other} <- definition(changed, workflow),
         {:ok, marks} <- Publish.fingerprints(suite, now, workflow),
         {:ok, others} when others != marks <- Publish.fingerprints(suite, other, workflow) do
      {now, other} = {Definition.dump(now), Definition.dump(other)}

      changed = Publish.changed(other, now)
      beside = others |> Comparison.key() |> Publish.beside(changed, now, marks)

      {:ok, Map.merge(tried, beside), changed}
    else
      {:ok, _same} -> :same
      %{} -> :none
      nil -> {:error, gettext("Only the suite of a workflow is tried this way.")}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _errors} -> {:error, gettext("The workflow is not ready to run.")}
    end
  end

  defp workflow(%{kind: kind}) when kind != :workflow, do: nil

  defp workflow(suite) do
    if tries?(suite),
      do:
        Ash.get!(Workflow, suite.workflow_id,
          tenant: suite.site_id,
          load: [:live_version],
          authorize?: false
        )
  end

  defp definition(draft, workflow),
    do: Draft.definition(draft, workflow.site_id, step_retries: workflow.step_retries)

  @doc "`draft`, of a workflow with the suite `suite`, with what `tried` tries. One read a job."
  @spec put(map(), EvalSuite.t(), map()) :: map()
  def put(draft, suite, tried), do: subject(suite).with_tried(draft, tried, suite.site_id)

  # The first look: one example in five, spread over all of them, never fewer than one.
  defp only(asked, %{subject: @safety}, _whole), do: asked

  defp only(asked, suite, :fifth) do
    ids =
      MishkaAutomation.EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id and is_nil(wrong_at))
      |> Ash.Query.sort(name: :asc)
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: suite.site_id, authorize?: false)
      |> Enum.take_every(@fifth)
      |> Enum.map(& &1.id)

    Map.put(asked, "only", ids)
  end

  defp only(asked, _suite, id) when is_binary(id), do: Map.put(asked, "only", [id])
  defp only(asked, _suite, _every), do: asked

  ## Reading

  @doc """
  The rows of the Models tab of `suite`, read with its `last_run`: the models in use, the ones tried,
  the newest first, then the rest by name. Four reads, and up to four of what Safety said.
  """
  @spec table(EvalSuite.t(), map()) :: [row()]
  def table(suite, actor) do
    trials = trials([suite.id], actor, suite.site_id)
    now = {in_use(suite), now(suite, trials)}
    connected = Providers.connected(suite.site_id)
    words = for(%{models: models} <- connected, %{row: row} <- models, do: row)
    words = SafetyWord.of(words, suite.site_id)

    rows =
      for provider <- connected,
          model <- provider.models,
          row = row(model, provider, trials[{suite.id, model.key}], suite, now),
          row = Map.merge(row, by_safety(words[model.key], suite)),
          row.in_use? or row.run != nil or (model.conformed? and not model.off?),
          do: row

    Enum.sort_by(rows, &{not &1.in_use?, is_nil(&1.run), -tried_at(&1.run), &1.name})
  end

  @doc """
  What the trials of `suite`, which never ran by itself, say of the models in use; nil without a trial:

    * `{:in_use, run}`: each model in use was tried, `run` the trial that did worst.
    * `{:some, run}`: one of them was tried, another was not; `run` as above.
    * `{:other, run}`: none of them was; `run` the newest trial, of another model.

  One read, and one of the jobs its models are of.
  """
  @spec tried(EvalSuite.t(), map()) :: {:in_use | :some | :other, EvalRun.t()} | nil
  def tried(suite, actor) do
    trials =
      [suite.id] |> trials(actor, suite.site_id) |> Map.delete({suite.id, :now}) |> Map.values()

    if trials != [], do: of_use(trials, in_use(suite))
  end

  defp of_use(trials, in_use) do
    case Enum.filter(trials, &(&1.model in in_use)) do
      [] ->
        {:other, Enum.max_by(trials, &tried_at/1)}

      tried ->
        every? = Enum.all?(in_use, fn model -> Enum.any?(tried, &(&1.model == model)) end)
        {if(every?, do: :in_use, else: :some), Enum.min_by(tried, &share/1)}
    end
  end

  defp share(%{passing: passing, cases: cases, no_result: none}),
    do: passing / max(cases - none, 1)

  defp tried_at(nil), do: 0
  defp tried_at(run), do: DateTime.to_unix(run.finished_at || run.started_at, :second)

  # The models its workflow would ask now, which may be others than those of its last run.
  defp in_use(suite) do
    with true <- tries?(suite),
         {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         {:ok, %{models: models}} <- subject.rehearsed(suite, %{}) do
      models
    else
      _cannot_run -> used(suite.last_run)
    end
  end

  # The newest whole run of what runs now: the suite's own, or the one a trial was put beside.
  defp now(suite, trials) do
    [suite.last_run, trials[{suite.id, :now}]]
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(&tried_at/1, fn -> nil end)
  end

  defp row(model, provider, trial, suite, {used, now}) do
    in_use? = model.id in used
    run = if(in_use? and model.id in used(now), do: own(now, trial, suite.last_run), else: trial)

    %{
      id: model.key,
      name: model.name || model.id,
      note: model.good || provider.name,
      in_use?: in_use?,
      run: run,
      standing: stands(run, suite),
      pale?: pale?(run, Evals.bar(suite)),
      old?: not in_use? and old?(run, suite.last_run)
    }
  end

  # What is said of a model in use: the newest run of what runs now, unless the model alone answered the
  # same work later, or beside other models there.
  defp own(now, nil, _last), do: now

  defp own(now, trial, last) do
    alone? = match?([_only], used(now))

    if not old?(trial, last) and (tried_at(trial) > tried_at(now) or not alone?),
      do: trial,
      else: now
  end

  @doc "Where `run` stands at the bar of its `suite`; where every case must pass, one that does not is proof enough."
  @spec stands(map() | nil, EvalSuite.t()) :: standing()
  def stands(run, suite) do
    case {standing(run, Evals.bar(suite)), Evals.every_case?(suite.subject)} do
      {:unsure, true} -> :under
      {standing, _every?} -> standing
    end
  end

  # Safety's own rows say its word in place of the bar, since one example that fails is enough there; every
  # other suite waits for a word that counts.
  defp by_safety(%{said: :passed}, %{subject: @safety}), do: %{held: nil, safety: :passed}

  defp by_safety(%{said: said, why: why}, %{subject: @safety}) when said in [:failed, :older],
    do: %{held: nil, safety: {said, why}}

  defp by_safety(_no_word, %{subject: @safety}), do: %{held: nil, safety: nil}
  defp by_safety(%{said: :passed}, _suite), do: %{held: nil, safety: nil}
  defp by_safety(word, _suite), do: %{held: word, safety: nil}

  # The provider's ids of the models that answered a run.
  defp used(%EvalRun{about: %{"models" => models}}) when is_list(models), do: models
  defp used(_never_run), do: []

  defp of_suites(query, nil), do: Ash.Query.filter(query, not suite.rests?)
  defp of_suites(query, suite_ids), do: Ash.Query.filter(query, suite_id in ^suite_ids)

  # The newest whole trial of each model on each suite, or on any suite of every site for nil, and under
  # `:now` the newest whole run of what a trial was put beside.
  defp trials(suite_ids, actor, site_id) do
    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, actor: actor, tenant: site_id)
    |> of_suites(suite_ids)
    |> Ash.Query.filter(
      state == :apart and
        ((why == "model" and is_nil(fragment("?->>'job'", asked_for)) and
            is_nil(fragment("?->'only'", asked_for))) or
           (why == "baseline" and cases >= suite.cases_count))
    )
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(200)
    |> Ash.read!(actor: actor, tenant: site_id)
    |> Enum.reduce(%{}, &Map.put_new(&2, {&1.suite_id, tried_model(&1)}, &1))
  end

  defp tried_model(%{why: "model", asked_for: asked}), do: asked["model"]
  defp tried_model(_baseline), do: :now

  # What the workflow sends changed since the trial, so its share is of other work.
  defp old?(%{asked_for: %{"live" => %{} = then}}, %{about: %{"steps" => now}}), do: then != now
  defp old?(_run, _last), do: false

  @doc """
  Where `run` stands at `bar`, a percent.

      iex> run = &%{passing: &1, cases: &2, no_result: 0, left_out: 0}
      iex> for {p, of} <- [{58, 60}, {11, 12}, {8, 20}],
      ...>   do: MishkaAutomation.Evals.OnModel.standing(run.(p, of), 95)
      [:above, :unsure, :under]
  """
  @spec standing(map() | nil, pos_integer()) :: standing()
  def standing(nil, _bar), do: :none
  def standing(%{cases: cases, no_result: cases}, _bar), do: :none

  def standing(run, bar) do
    of = run.cases - run.no_result
    {_low, high} = Numbers.range(run.passing, of)

    cond do
      run.passing * 100 >= bar * of -> :above
      high * 100 < bar -> :under
      true -> :unsure
    end
  end

  # Drawn pale while the examples are too few to say on which side of the bar it is.
  defp pale?(nil, _bar), do: true

  defp pale?(run, bar) do
    {low, high} = Numbers.range(run.passing, run.cases - run.no_result)
    low * 100 < bar and high * 100 >= bar
  end

  ## Evals

  @typedoc "A row of \"Try a model before you switch\": a suite and its cell on each of `models`."
  @type matrix :: %{
          models: [%{id: String.t(), name: String.t() | nil}],
          rows: [%{suite: EvalSuite.t(), cells: %{optional(String.t()) => map()}}]
        }

  @doc """
  The suites of the person's site that can be tried on another model, each with its share on up to
  `columns` models: those in use and those tried last. The suites tried last come first, `limit` of them.
  Four reads.

  For a master on All sites they are the suites tried last of every site, each with its site. A model is a
  row of its site's own provider, so a column there is the models of one name, and its `id` is that name.
  Five reads, however many sites there are.
  """
  @spec matrix(map(), keyword()) :: matrix()
  def matrix(user, opts \\ [])

  def matrix(%{site_id: nil} = user, opts) do
    trials = trials(nil, user, nil)

    suites =
      trials
      |> Enum.sort_by(fn {_of, run} -> -tried_at(run) end)
      |> Enum.map(fn {{suite_id, _model}, _run} -> suite_id end)
      |> Enum.uniq()
      |> Enum.take(opts[:limit] || @rows)
      |> tried_suites(user)

    site_ids = suites |> Enum.map(& &1.site_id) |> Enum.uniq()

    names =
      user
      |> Providers.connected_on(site_ids)
      |> Map.new(fn {site_id, providers} ->
        {site_id,
         for(
           {name, id} <- Providers.job_models(providers, unsafe: true),
           into: %{},
           do: {id, name}
         )}
      end)

    rows =
      for suite <- suites do
        by_name = names[suite.site_id] || %{}

        cells =
          suite |> cells(trials, by_name) |> Map.new(fn {id, cell} -> {by_name[id], cell} end)

        %{suite: suite, cells: cells}
      end

    models = columns(rows, &Function.identity/1, opts[:columns] || @columns)
    %{models: models, rows: Enum.sort_by(rows, &{-newest(&1), &1.suite.shown_name})}
  end

  def matrix(%{site_id: site_id} = user, opts) do
    suites = suites(user)
    trials = suites |> Enum.map(& &1.id) |> trials(user, site_id)
    by_name = for {name, id} <- models(site_id), into: %{}, do: {id, name}

    rows = Enum.map(suites, &%{suite: &1, cells: cells(&1, trials, by_name)})
    models = columns(rows, &by_name[&1], opts[:columns] || @columns)

    %{
      models: models,
      rows:
        rows
        |> Enum.sort_by(&{&1.cells == %{}, -newest(&1), &1.suite.shown_name})
        |> Enum.take(opts[:limit] || @rows)
    }
  end

  # The suites `ids` of every site, as a master on All sites may read them, each with its site.
  defp tried_suites([], _user), do: []

  defp tried_suites(ids, user) do
    EvalSuite
    |> Ash.Query.for_read(:everywhere, %{}, actor: user)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load([:site, :shown_name, :cases_count, :last_run])
    |> Ash.read!(actor: user)
  end

  @doc "The suites of the person's site that can be tried on another model, by name. One read."
  @spec suites(map()) :: [EvalSuite.t()]
  def suites(user) do
    subjects =
      for subject <- Plugins.all(:eval_subjects),
          function_exported?(subject, :with_tried, 3) or Plugins.values(subject).tries_models,
          do: Plugins.key(subject)

    EvalSuite
    |> Ash.Query.for_read(:to_run, %{subjects: subjects}, actor: user, tenant: user.site_id)
    |> Ash.Query.ensure_selected([:bar, :kind, :workflow_id, :subject])
    |> Ash.Query.load([:shown_name, :cases_count, :last_run])
    |> Ash.read!(actor: user, tenant: user.site_id)
    |> Enum.sort_by(& &1.shown_name)
  end

  defp cells(suite, trials, by_name) do
    now = now(suite, trials)
    used = used(now)

    in_use =
      for {id, name} <- by_name,
          Enum.any?(used, &names?(name, &1)),
          into: %{},
          do: {id, cell(own(now, trials[{suite.id, id}], suite.last_run), suite, true)}

    tried =
      for {{suite_id, model}, run} <- trials,
          suite_id == suite.id and is_map_key(by_name, model),
          into: %{},
          do: {model, cell(run, suite, false)}

    Map.merge(tried, in_use)
  end

  # A name is the provider's id of the model, with the provider behind it when two offer the same.
  defp names?(name, model), do: name == model or String.starts_with?(name, model <> " · ")

  defp cell(run, suite, in_use?),
    do: %{
      run: run,
      in_use?: in_use?,
      standing: stands(run, suite),
      pale?: pale?(run, Evals.bar(suite)),
      old?: not in_use? and old?(run, suite.last_run)
    }

  defp newest(%{cells: cells}),
    do: cells |> Map.values() |> Enum.map(&tried_at(&1.run)) |> Enum.max(fn -> 0 end)

  defp columns(rows, name, most) do
    rows
    |> Enum.flat_map(& &1.cells)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(fn {_id, cells} ->
      {not Enum.any?(cells, & &1.in_use?), -Enum.max(Enum.map(cells, &tried_at(&1.run)))}
    end)
    |> Enum.take(most)
    |> Enum.map(fn {id, _cells} -> %{id: id, name: name.(id)} end)
  end
end
