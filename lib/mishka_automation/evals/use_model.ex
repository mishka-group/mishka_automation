# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.UseModel do
  @moduledoc """
  Puts a model that was tried to use (#43, #69): "Use it" on a suite's Models tab, and "Use it where it
  passes" on what a trial of many suites gave (`MishkaAutomation.Evals.OnModel` tries them).

  What changes depends on the suite:

    * a workflow's: the model goes on its steps in its draft, and the draft goes live at once when it held
      nothing else, the trial passed on what is live now, and the person may publish it. In every other case
      the draft waits for its publish;
    * a part's ("Workflow steps", "Agents and tools"): the jobs its examples ask
      (`c:MishkaAutomation.Evals.Subject.jobs/1`) take the model, so every step that names one follows from
      its next run. A job that a suite which fell on the model does too keeps its model.

  ## Who may

  A master, the site's owner, and the owner of the workflow, or for a job who holds the settings, do it at once
  (`t:part/0`, `mine?`). Anybody else asks: `ask/2` opens a card in Decisions for the owner
  (`MishkaAutomation.API.ask_person/1`), and their yes does it as them (`MishkaAutomation.Hooks.ModelAnswered`).
  A model asked for twice waits on one card, and the card ends when the model is put to use meanwhile.

  ## What is never offered

  A model under the bar for sure; one that failed Safety, is off or whose provider has no key
  (`MishkaAutomation.Evals.OnModel.usable/2`); and a suite whose subject tries no other model, as Knowledge's
  search, whose notes another model would have to read again. "Where it passes" leaves out what a first look
  at some of the examples said, what the examples are too few to prove, and a workflow that changed since.

  ## Telemetry

  `[:mishka_cms, :automation_evals, :model_used]` after a model was put to use or asked for, measurement
  `count`, metadata `:site_id`, `:suite_id`, `:model_id` and `:how` (`:live`, `:draft`, `:jobs` or `:asked`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{API, EvalRun, Evals, EvalSuite, ModelJob, People, Plugins, Scope, Wait}
  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Evals.{OnModel, Publish, Trial}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.States
  alias MishkaAutomationWeb.Routes

  @event [:mishka_cms, :automation_evals, :model_used]
  @plugin "Evals"
  @settings "admin:dashboard:automation:settings"

  @typedoc "What is put to use: the row id at `model`, on the steps of the one at `job` alone when named."
  @type asked :: %{required(String.t()) => String.t()}

  @typedoc """
  A suite and what putting the model to use in it means: `does`, the newest whole trial `run` and where it
  `stands`, whether that trial was of what runs now (`state`), whether the person does it themselves
  (`mine?`), and `why` it is refused, nil when it is not.
  """
  @type part :: %{
          suite: EvalSuite.t(),
          asked: asked(),
          name: String.t(),
          run: EvalRun.t() | nil,
          stands: OnModel.standing(),
          does: {:workflow, Workflow.t()} | {:jobs, [String.t()]} | nil,
          state: :now | :changed | :same,
          mine?: boolean(),
          why: String.t() | nil
        }

  @typedoc "What came of it."
  @type done ::
          {:live, pos_integer()}
          | {:draft, String.t()}
          | {:jobs, [String.t()]}
          | :asked
          | {:kept, String.t()}

  @doc "The telemetry event of a model that was put to use or asked for."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The name its cards are asked under."
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  ## Looking

  @doc "`parts/3` of one suite."
  @spec part(EvalSuite.t(), asked(), map()) :: part()
  def part(suite, asked, actor), do: [suite] |> parts(asked, actor) |> hd()

  @doc """
  What putting `asked` to use in each of `suites`, of one site, means for `actor`. Two reads for the model, two
  for the suites and their trials, and for each one that may take it what its workflow sends now.
  """
  @spec parts([EvalSuite.t()], asked(), map()) :: [part()]
  def parts([], _asked, _actor), do: []

  def parts([%{site_id: site_id} | _more] = suites, %{"model" => id} = asked, actor) do
    refused =
      case OnModel.usable(site_id, id) do
        :ok -> nil
        {:error, sentence} -> sentence
      end

    trials = trials(site_id, id, actor)
    context = %{asked: asked, refused: refused, trials: trials, actor: actor}

    suites
    |> Ash.load!([:bar, :shown_name, workflow: [:live_version]],
      tenant: site_id,
      authorize?: false
    )
    |> Enum.map(&look(&1, context))
  end

  defp look(suite, %{asked: asked, actor: actor} = context) do
    does = suite |> does() |> of_job(asked["job"])
    run = own(context.trials[suite.id] || [], asked["job"])
    stands = OnModel.stands(run, suite)

    part = %{
      suite: suite,
      asked: asked,
      name: suite.shown_name,
      run: run,
      stands: stands,
      does: does,
      state: :now,
      mine?: mine?(does, suite.site_id, actor),
      why: context.refused || cannot(does, stands)
    }

    case part do
      %{why: nil} -> %{part | state: state(part)} |> held(context)
      _refused -> part
    end
  end

  # Every whole trial of the model on the site, the newest first, by its suite.
  defp trials(site_id, id, actor) do
    EvalRun
    |> Ash.Query.for_read(:everywhere, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(
      state == :apart and why == "model" and is_nil(fragment("?->'only'", asked_for)) and
        fragment("?->>'model' = ?", asked_for, ^id)
    )
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(200)
    |> Ash.read!(actor: actor, tenant: site_id)
    |> Enum.group_by(& &1.suite_id)
  end

  defp own(runs, job), do: Enum.find(runs, &(&1.asked_for["job"] == job))

  @doc "Whether a model can be put to use in `suite`: a workflow's, or one whose subject names its jobs. No query."
  @spec takes?(EvalSuite.t()) :: boolean()
  def takes?(suite),
    do: OnModel.tries?(suite) and (suite.workflow_id != nil or named(suite) != nil)

  defp named(suite) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(subject, :jobs, 1),
         do: subject,
         else: (_none -> nil)
  end

  defp does(suite) do
    with true <- takes?(suite),
         %{workflow: nil} <- suite,
         [_one | _more] = jobs <- named(suite).jobs(suite) do
      {:jobs, jobs}
    else
      %{workflow: %Workflow{} = workflow} -> {:workflow, workflow}
      _none -> nil
    end
  end

  # A trial of the steps of one job gives the model that job alone.
  defp of_job({:jobs, jobs}, job) when is_binary(job), do: if(job in jobs, do: {:jobs, [job]})
  defp of_job(does, _job), do: does

  defp cannot(nil, _stands), do: gettext("Its model is not changed from here.")

  defp cannot(_does, :under),
    do: gettext("This model is under the bar of its suite, so it cannot be used here.")

  defp cannot({:jobs, _jobs}, :none),
    do: gettext("Try it on these cases first: a job is changed for every step that names it.")

  defp cannot(_does, _stands), do: nil

  # Whether the trial was of what runs now.
  defp state(%{does: {:jobs, jobs}, suite: suite, asked: %{"model" => id}}) do
    having =
      ModelJob
      |> Ash.Query.filter(job in ^jobs and model_id == ^id)
      |> Ash.count!(tenant: suite.site_id, authorize?: false)

    if having == length(jobs), do: :same, else: :now
  end

  defp state(%{suite: suite, asked: asked, run: run}) do
    mark = run && run.asked_for["mark"]

    case OnModel.asked(suite, asked) do
      {:ok, %{"mark" => ^mark}, _changed} -> :now
      nothing when nothing in [:same, :none] -> :same
      _changed -> :changed
    end
  end

  # A job does more than the steps of one suite: what fell on the model keeps the job where it is.
  defp held(%{does: {:jobs, jobs}, suite: %{id: own, site_id: site_id}} = part, context) do
    fell =
      for {id, [run | _older]} <- context.trials, id != own, into: %{}, do: {id, run}

    EvalSuite
    |> Ash.Query.filter(id in ^Map.keys(fell))
    |> Ash.Query.load([:shown_name, workflow: [:live_version]])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.find(
      &(OnModel.stands(fell[&1.id], &1) == :under and names?(does(&1), &1, jobs, part))
    )
    |> case do
      nil ->
        part

      %{shown_name: name} ->
        %{
          part
          | why:
              gettext("\"{$name}\" falls on this model, and the same job does its work.",
                name: name
              )
        }
    end
  end

  defp held(part, _context), do: part

  defp names?({:jobs, theirs}, _suite, jobs, _part), do: Enum.any?(theirs, &(&1 in jobs))

  defp names?({:workflow, workflow}, suite, jobs, %{asked: %{"model" => id}}) do
    {live, _tested} = Trial.tested(workflow, %{})
    Enum.any?(jobs, &(OnModel.put(live, suite, %{"model" => id, "job" => &1}) != live))
  end

  defp names?(nil, _suite, _jobs, _part), do: false

  # Whose part it is: a workflow's owner's, or for a job who holds the settings; and those who hold it all.
  defp mine?({:workflow, workflow}, _site_id, actor),
    do:
      (Publish.may_anyway?(actor) or workflow.owner_id == actor.id) and
        Scope.may?(workflow, :save_draft, actor)

  defp mine?({:jobs, _jobs}, site_id, actor), do: Scope.may?(ModelJob, :set, actor, site_id)
  defp mine?(nil, _site_id, _actor), do: false

  @doc "Why `part` keeps its model when the model is used \"where it passes\"; nil when it takes it."
  @spec kept(part()) :: String.t() | nil
  def kept(%{why: why}) when is_binary(why), do: why
  def kept(%{state: :same}), do: gettext("It uses this model already.")
  def kept(%{stands: :none}), do: gettext("Its trial gave no result.")

  def kept(%{stands: :unsure}),
    do: gettext("It is under its bar, and its cases are too few to prove it.")

  def kept(%{run: run} = part) when is_map(run) and part.state == :now do
    if must_fell?(run), do: gettext("A case that must pass fell on it.")
  end

  def kept(%{state: :changed}), do: gettext("It changed since it was tried. Try it again.")
  def kept(_passes), do: nil

  defp must_fell?(run), do: (get_in(run.report, ["publish", "must_count"]) || 0) > 0

  @doc "How many published workflows of `site_id` have a step that one of `jobs` does. One query."
  @spec followers([String.t()], String.t()) :: non_neg_integer()
  def followers(jobs, site_id) do
    Workflow
    |> Ash.Query.filter(
      state in [:active, :paused] and
        exists(
          live_version,
          fragment(
            "EXISTS (SELECT 1 FROM jsonb_path_query(?, '$.steps[*].settings') AS s WHERE s->>'job' = ANY(?) AND COALESCE(s->>'model_id', '') = '')",
            definition,
            ^jobs
          )
        )
    )
    |> Ash.count!(tenant: site_id, authorize?: false)
  end

  @doc "The names of `jobs`, as the settings show them."
  @spec job_names([String.t()]) :: String.t()
  def job_names(jobs) do
    Enum.map_join(jobs, ", ", fn job ->
      case Plugins.fetch(:model_jobs, job) do
        {:ok, module} -> Gettext.gettext(MishkaCmsCore.Gettext, module.info().label)
        :error -> job
      end
    end)
  end

  ## Doing

  @doc "Puts the model of `part` to use as `actor`, whose own policies decide."
  @spec put(part(), map()) :: done()
  def put(%{why: why}, _actor) when is_binary(why), do: {:kept, why}
  def put(%{state: :same} = part, _actor), do: {:kept, kept(part)}

  def put(%{does: does} = part, actor) do
    done = done(does, part, actor)

    if match?({:kept, _why}, done) do
      done
    else
      told(part, elem(done, 0))
      over(part)
      done
    end
  end

  defp done({:jobs, jobs}, %{suite: suite, asked: %{"model" => id}}, actor) do
    case Providers.use_for_jobs(actor, suite.site_id, jobs, id, nil) do
      {:ok, _count} -> {:jobs, jobs}
      {:error, error} -> {:kept, said(error)}
    end
  end

  defp done({:workflow, workflow}, part, actor) do
    before = Publishing.read(%{id: workflow.id, actor: actor})

    with %{workflow: %Workflow{} = workflow} <- before,
         draft = OnModel.put(workflow.draft, part.suite, part.asked),
         given = %{draft: draft, stamp: workflow.draft_revision},
         {:ok, saved} <- Scope.update(workflow, :save_draft, given, actor) do
      case waits(before, part, saved, actor) do
        nil -> published(part, saved, actor)
        why -> {:draft, why}
      end
    else
      {:error, error} -> {:kept, said(error)}
      %{workflow: nil} -> {:kept, gettext("This workflow could not be read.")}
    end
  end

  # Why the draft is not published with it: only a draft that held nothing else goes live by one press.
  defp waits(%{live: nil}, _part, _saved, _actor), do: gettext("It was never published.")

  defp waits(%{changed?: true}, _part, _saved, _actor),
    do: gettext("Its draft holds other changes that are not live yet.")

  defp waits(_before, %{stands: :above, state: :now, run: run}, saved, actor) do
    cond do
      must_fell?(run) -> gettext("A case that must pass fell on it, so its publish stops.")
      not Scope.may?(saved, :go_live, actor) -> gettext("A project publisher publishes it.")
      true -> nil
    end
  end

  defp waits(_before, _part, _saved, _actor),
    do: gettext("Its publish tries the cases on this model first.")

  defp published(part, workflow, actor) do
    given = %{"note" => note(part), "tell" => workflow.owner_id != actor.id}

    with {:ok, _said} <- Publishing.publish(%{}, given, %{id: workflow.id, actor: actor}),
         %{live: number} <- Publishing.read(%{id: workflow.id, actor: actor}) do
      {:live, number}
    else
      {:error, why} -> {:draft, why}
    end
  end

  # Kept with the version, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp note(%{run: run} = part),
    do:
      plain("default", gettext_noop("Uses {$model}: {$passing} of {$of} cases passed on it."),
        model: model_name(part),
        passing: run.passing,
        of: run.cases - run.no_result
      )

  defp said(error) when is_binary(error), do: error
  defp said(error), do: States.message(error)

  @doc "The name of the model of `part`, as its provider names it."
  @spec model_name(part()) :: String.t()
  def model_name(%{suite: %{site_id: site_id}, asked: %{"model" => id}}) do
    Enum.find_value(OnModel.models(site_id), gettext("another model"), fn {name, key} ->
      key == id && name
    end)
  end

  ## Asking

  @doc "Asks the owner of `part` to put its model to use, as `actor`: one card, however often it is asked."
  @spec ask(part(), map()) :: done()
  def ask(%{why: why}, _actor) when is_binary(why), do: {:kept, why}
  def ask(%{state: :same} = part, _actor), do: {:kept, kept(part)}

  def ask(part, actor) do
    case API.ask_person(card(part, actor)) do
      {:ok, _card} ->
        told(part, :asked)
        :asked

      {:error, :not_available} ->
        {:kept, gettext("Automation is off on this site, so nobody can be asked.")}

      {:error, _error} ->
        {:kept, gettext("Its owner could not be asked. Try again.")}
    end
  end

  defp card(%{suite: suite, name: name} = part, actor) do
    model = model_name(part)
    short = String.slice(name, 0, 60)

    %{
      site_id: suite.site_id,
      extension: @plugin,
      key: key(suite.id, part.asked),
      title:
        plain("default", gettext_noop("Use {$model} for \"{$name}\"?"),
          model: String.slice(model, 0, 70),
          name: short
        ),
      question: question(part, model),
      why:
        plain(
          "default",
          gettext_noop(
            "{$who} tried this model and asks for it. A model is changed only by who owns the part."
          ),
          who: People.kept(actor)
        ),
      asks: asks(part.does),
      link: Routes.eval_suite_path(suite.id, "models")
    }
  end

  defp question(%{does: {:workflow, _workflow}} = part, model),
    do:
      plain(
        "default",
        gettext_noop(
          "{$result} A yes puts it on the steps of this workflow. It goes live at once when its draft holds nothing else and you may publish it."
        ),
        result: result(part, model)
      )

  defp question(%{does: {:jobs, jobs}} = part, model),
    do:
      plain(
        "default",
        gettext_noop(
          "{$result} A yes gives it the job {$jobs}, so every step with that job answers on it from its next run."
        ),
        result: result(part, model),
        jobs: job_names(jobs)
      )

  defp result(%{run: nil}, model),
    do: plain("default", gettext_noop("{$model} was not tried on its cases."), model: model)

  defp result(%{run: run, suite: suite}, model),
    do:
      plain(
        "default",
        gettext_noop(
          "On {$model} {$passing} of {$of} of its cases pass, and its bar is {$bar} in 100."
        ),
        model: model,
        passing: run.passing,
        of: run.cases - run.no_result,
        bar: Evals.bar(suite)
      )

  defp asks({:workflow, %{owner_id: owner}}) when is_binary(owner),
    do: ["user:" <> owner, "permission:" <> Audience.reads_all_name()]

  defp asks({:workflow, _nobody}), do: ["permission:" <> Audience.reads_all_name()]

  defp asks({:jobs, _jobs}),
    do: ["permission:" <> @settings, "permission:" <> Audience.reads_all_name()]

  defp key(suite_id, asked), do: Enum.join([suite_id, asked["model"], asked["job"]], ":")

  @doc "The part a card's `key` asked for, as `actor` finds it now; nil when it is gone."
  @spec of_key(String.t(), String.t(), map()) :: part() | nil
  def of_key(key, site_id, actor) do
    with [suite_id, model, job] <- String.split(key, ":", parts: 3),
         {:ok, %EvalSuite{} = suite} <-
           Ash.get(EvalSuite, suite_id, tenant: site_id, authorize?: false) do
      asked = %{"model" => model, "job" => job} |> Map.reject(fn {_key, value} -> value == "" end)
      part(suite, asked, actor)
    else
      _gone -> nil
    end
  end

  @doc "The models whose card waits for `suite`, each with the card's id. One read."
  @spec waiting(EvalSuite.t()) :: %{optional(String.t()) => String.t()}
  def waiting(%{id: id, site_id: site_id}) do
    Wait
    |> Ash.Query.filter(
      purpose == :extension and state == :open and
        fragment("? ->> 'extension'", decision) == ^@plugin and
        fragment("starts_with(? ->> 'key', ?)", decision, ^id)
    )
    |> Ash.Query.select([:id, :decision])
    |> Ash.read!(action: :engine_read, tenant: site_id, authorize?: false, page: false)
    |> Map.new(fn %{id: card, decision: %{"key" => key}} ->
      {key |> String.split(":") |> Enum.at(1), card}
    end)
  end

  # What was asked for is done, so its card asks nobody any more.
  defp over(%{suite: suite, asked: asked}) do
    why = plain("default", gettext_noop("The model was put to use meanwhile"), [])
    API.withdraw(suite.site_id, @plugin, key(suite.id, asked), why)
  end

  defp told(%{suite: suite, asked: %{"model" => id}}, how) do
    :telemetry.execute(@event, %{count: 1}, %{
      site_id: suite.site_id,
      suite_id: suite.id,
      model_id: id,
      how: how
    })
  end
end
