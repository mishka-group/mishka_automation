# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Ask do
  @moduledoc """
  One question to a model (`MishkaAutomation.ask/1`, #45, #269), for an extension that needs one
  answer and not a workflow: a summary, a tag, a typed value from a text. The extension names no
  key, no model and no price.

      {:ok, %{answer: %{"title" => "Blue mugs are back"}}} =
        MishkaAutomation.ask(%{
          site_id: site.id,
          actor: user,
          job: "fast_cheap",
          name: "Title of a pasted text",
          prompt: "Give this text a title.\\n\\n<<<text\\n{{input.text}}\\ntext>>>",
          values: %{text: pasted},
          schema: [%{name: "title", help: "One line, no full stop."}]
        })

  ## A question

    * `site_id` and `prompt`, needed. The prompt reads the `values` as `{{input.<name>}}`; a text
      nobody on the site wrote belongs between `<<<name` and `name>>>` lines
      (`MishkaAutomation.AI.Fence`).
    * `schema`: nil for text; a list of fields (`name`, `kind`, `needed`, `help`, `most`) or the
      guarded_struct module of an extension, as `MishkaAutomation.AI.StepType.Extract` takes them.
    * `job`: what it is for, one of the site's jobs (`MishkaAutomation.ModelJob`). A job the site
      set no model for uses the one that stands in for it, then `default` (`MishkaAutomation.ModelJob.chain/1`).
    * `actor`: the person who asks, of the site or a master; the usage counts for them. Nil when
      no person asked. Only their site is checked, see "Who may ask".
    * `private`: true for a text that is one person's own, such as a note of their notebook: the
      question keeps no run, see "A private question". With `by_itself: true` nobody is there (a
      source read on its schedule), so only the keys for runs that start by themselves are used.
    * `model_id`: one of the site's models, in place of the job's.
    * `skills`: for a private question only, the skills its answer follows, each as an AI step reads
      one (`t:MishkaAutomation.Skills.live/0`), so a version that is not live yet can be tried
      (`MishkaAutomation.Skills.Trial`). Their files the model asked for are in `files_read`.
    * `instructions`, `max_tokens` (1024), `timeout_ms` (a minute, ten at most) and `name`, what
      its run is called.

  ## Who may ask

  The extension that calls must check that. A question asks no Automation permission, because the
  people who press an extension's button often have none, so an unchecked call lets anyone who
  reaches it spend the site's budget.

  ## What it is

  A run with one step, `ai.generate` or `ai.extract`, so the site's provider and keys, the budget
  gate, the usage row, the log and the tries are the ones of every AI step. The run belongs to a
  hidden draft (`MishkaAutomation.Workflow :create_ask`) in the site's oldest project, and its cost
  counts in that project's budget as well as the site's; both are gone a day later, and the usage row stays. It runs in the sandbox with
  its step "Run it for real": no level asks a person before it.

  The caller waits for the answer, up to `timeout_ms`. It follows the run's topic in a task of its
  own, so nothing is left in the caller's mailbox and nothing is polled. The engine's queue does the
  work, so a question asked inside a database transaction never gets an answer, and a LiveView asks
  in `start_async/3`.

  ## A private question

  Whoever may read the site's runs reads what a run was handed. So a question with `private: true`
  makes no draft and no run: the same step type is run at once, in a task of its own, and nothing
  of the text or the answer is kept. The provider and keys, the budget gate, the usage row, the
  fallback and the check of the answer are the same. Two things differ: its cost counts in the
  site's budget and the person's, never in a project's, and its `run_id` is nil. Its usage row names the
  job it was asked for, also when `default` or a model of its own answered. One that takes
  longer than `timeout_ms` goes on in its task, so what it cost is still counted.

  ## Its answers

    * `{:ok, %{answer:, model:, usage:, run_id:, files_read:}}`: the text, or the object of the schema with
      string keys;
    * `{:error, :not_available}`: Automation or its AI part is off on the site, the site turned the
      step type off, or no model is set for the job nor for `default`;
    * `{:error, :timeout}`: no answer in time; the run goes on and is paid for;
    * `{:error, sentence}`: a budget holds the call (the provider was not asked), the model refused,
      its answer did not fit the schema twice, the provider failed, the site has no project;
    * `{:error, errors}`: a list of maps, when the question itself is not right. Nothing was asked.

  ## Telemetry

    * `[:mishka_cms, :automation_ai, :asked]` once its run is started, with `:site_id`, `:job`,
      `:type`, `:actor_id` and `:run_id` (nil for a private one);
    * `[:mishka_cms, :automation_ai, :answered]`, `%{duration: native}`, with the same and
      `:outcome` (`:ok`, `:timeout` or `:error`). Never the prompt or the answer.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.AI.StepType.{Extract, Generate}
  alias MishkaAutomation.Engine.Steps
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{ModelJob, Plugins, Run, Scope, Shapes, StepType, Topics, Workflow}

  @asked [:mishka_cms, :automation_ai, :asked]
  @answered [:mishka_cms, :automation_ai, :answered]
  @step "answer"
  @ended [:succeeded, :failed, :cancelled]

  guardedstruct authorized_fields: true do
    field :site_id, String.t(), enforce: true, derives: "validate(string, uuid)"

    field :prompt, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=100000)",
      doc: "What it asks; {{input.<name>}} reads one of the values."

    field :values, map(), default: %{}, derives: "validate(map)"

    field :schema, term(), doc: "nil for text, a list of fields, or an extension's shape module."

    field :job, String.t(),
      default: "default",
      derives: "sanitize(trim) validate(string, not_empty, max_len=80)"

    field :actor, struct()

    field :private, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Keeps no run of it: its text is one person's own."

    field :by_itself, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Of a private question: nobody pressed anything for it, so it is asked as a source's."

    field :model_id, String.t(), derives: "validate(optional=[string, uuid])"

    field :skills, list(map()),
      default: [],
      derives: "validate(list, max_len=20)",
      doc: "Of a private question: the skills its answer follows, as an AI step reads them."

    field :instructions, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=20000])"

    field :max_tokens, integer(), default: 1024, derives: "validate(integer, min_len=1)"

    field :timeout_ms, integer(),
      default: 60_000,
      derives: "validate(integer, min_len=100, max_len=600000)"

    field :name, String.t(),
      derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=100])"
  end

  @typedoc "What a question answers, see the moduledoc."
  @type answer ::
          {:ok,
           %{
             answer: String.t() | map(),
             model: String.t(),
             usage: map(),
             run_id: String.t() | nil,
             files_read: [String.t()]
           }}
          | {:error, :not_available | :timeout | String.t() | [map()]}

  @doc "The telemetry events of a question, see the moduledoc."
  @spec events() :: %{asked: [atom()], answered: [atom()]}
  def events, do: %{asked: @asked, answered: @answered}

  @doc "Whether `site_id` has a model for `job` (or for `default`) and both step types on. Two queries."
  @spec available?(String.t(), String.t()) :: boolean()
  def available?(site_id, job),
    do: match?({:ok, _job}, job_of(site_id, job)) and on(site_id, [Generate, Extract]) == :ok

  @doc "Asks `request`, a map of the fields above, and waits for its answer."
  @spec ask(map()) :: answer()
  def ask(request) do
    with {:ok, ask} <- builder(request),
         :ok <- of_site(ask),
         :ok <- given_skills(ask),
         {:ok, type, settings} <- step(ask),
         :ok <- on(ask.site_id, [type]),
         {:ok, model} <- model(ask),
         {:ok, answer} <- answered(ask, type, Map.merge(settings, model)) do
      {:ok, answer}
    else
      {:error, %{errors: _errors} = error} -> {:error, sentence(error)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp answered(%{private: true} = ask, type, settings),
    do: told(ask, type, nil, fn -> alone(ask, type, settings) end)

  defp answered(ask, type, settings) do
    with {:ok, run} <- started(ask, type, settings),
         do: told(ask, type, run.id, fn -> awaited(run, ask) end)
  end

  defp of_site(%{actor: nil}), do: :ok
  defp of_site(%{actor: %{site_id: nil}}), do: :ok
  defp of_site(%{actor: %{site_id: site_id}, site_id: site_id}), do: :ok
  defp of_site(_ask), do: {:error, gettext("This person is not of this site.")}

  defp given_skills(%{skills: [_one | _more], private: false}),
    do: {:error, gettext("Only a private question brings its own skills.")}

  defp given_skills(_ask), do: :ok

  defp model(%{model_id: id}) when is_binary(id), do: {:ok, %{model_id: id}}

  defp model(ask) do
    with {:ok, job} <- job_of(ask.site_id, ask.job), do: {:ok, %{job: job}}
  end

  # The step type of the question with its settings, checked before anything is written.
  defp step(%{schema: nil} = ask) do
    with {:ok, settings} <- ask |> shared() |> Generate.Settings.builder(),
         do: {:ok, Generate, settings}
  end

  defp step(%{schema: schema} = ask) do
    with {:ok, shape} <- shape(schema),
         {:ok, settings} <- ask |> shared() |> Map.merge(shape) |> Extract.Settings.builder(),
         :ok <- Extract.check_settings(settings),
         do: {:ok, Extract, settings}
  end

  defp shape(fields) when is_list(fields), do: {:ok, %{fields: fields}}
  defp shape(module) when is_atom(module), do: {:ok, %{shape: inspect(module)}}

  defp shape(_other),
    do:
      {:error,
       [
         %{
           field: :schema,
           action: :schema,
           message: gettext("The schema is a list of fields or a guarded_struct module.")
         }
       ]}

  defp shared(ask) do
    ask
    |> Map.take([:prompt, :instructions, :max_tokens, :job])
    |> Map.reject(fn {_name, value} -> is_nil(value) end)
  end

  @doc "`:ok` when none of the step types `types` is off on `site_id`, else `{:error, :not_available}`."
  @spec on(String.t(), [module()]) :: :ok | {:error, :not_available}
  def on(site_id, types) do
    off = StepType.off_keys(site_id)

    case Enum.any?(types, &(&1.info().key in off)) do
      true -> {:error, :not_available}
      false -> :ok
    end
  end

  @doc "The first job of `MishkaAutomation.ModelJob.chain/1` of `job` that `site_id` set a model for: it, one that stands in for it, or `default`. One query."
  @spec job_of(String.t(), String.t()) :: {:ok, String.t()} | {:error, :not_available}
  def job_of(site_id, job) do
    chain = ModelJob.chain(job)

    set =
      ModelJob
      |> Ash.Query.filter(job in ^chain and not is_nil(model_id))
      |> Ash.Query.select([:job])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(& &1.job)

    case Enum.find(chain, &(&1 in set)) do
      nil -> {:error, :not_available}
      answers -> {:ok, answers}
    end
  end

  @doc "The name of the model `site_id` set for `job`, or nil. One query."
  @spec model_name(String.t(), String.t()) :: String.t() | nil
  def model_name(site_id, job) do
    ModelJob
    |> Ash.Query.filter(job == ^job)
    |> Ash.Query.select([:model_id])
    |> Ash.Query.load(model: [:name, :model_id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      %{model: %{name: name, model_id: id}} -> name || id
      _none -> nil
    end
  end

  defp started(ask, type, settings) do
    with {:ok, workflow} <- draft(ask, type, settings) do
      Run
      |> Ash.Changeset.for_create(
        Scope.action(ask.actor, :start),
        start_of(ask, workflow),
        [authorize?: false] ++ Scope.opts(ask.actor, ask.site_id)
      )
      |> Ash.create()
    end
  end

  defp start_of(ask, workflow) do
    input = %{workflow_id: workflow.id, sandbox: true, input: Shapes.to_data(ask.values)}
    if Scope.master?(ask.actor), do: Map.put(input, :site_id, ask.site_id), else: input
  end

  defp draft(ask, type, settings) do
    name = ask.name || gettext("A question to a model")

    step = %{
      "id" => @step,
      "group" => "main",
      "type" => type.info().key,
      "name" => name,
      "settings" => settings |> Shapes.to_data() |> Map.reject(fn {_key, v} -> is_nil(v) end),
      "retry" => %{"max_attempts" => 1},
      "sandbox" => %{"mode" => "run"}
    }

    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => name, "x" => 0, "y" => 0}],
      "steps" => [step]
    }

    Workflow
    |> Ash.Changeset.for_create(:create_ask, %{name: name, draft: draft},
      tenant: ask.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  defp told(ask, type, run_id, fun) do
    started = System.monotonic_time()

    about = %{
      site_id: ask.site_id,
      job: ask.job,
      type: type.info().key,
      actor_id: ask.actor && ask.actor.id,
      run_id: run_id
    }

    :telemetry.execute(@asked, %{count: 1}, about)
    answer = fun.()

    :telemetry.execute(
      @answered,
      %{duration: System.monotonic_time() - started},
      Map.put(about, :outcome, outcome(answer))
    )

    answer
  end

  defp outcome({:ok, _answer}), do: :ok
  defp outcome({:error, :timeout}), do: :timeout
  defp outcome({:error, _reason}), do: :error

  # The step runs in a task nobody is linked to, so one that is late still ends and its usage row
  # is kept; the task that waits for it takes a late answer away from the caller's mailbox.
  defp alone(ask, type, settings) do
    given = %{settings: settings, input: %{"input" => Shapes.to_data(ask.values)}}

    context = %{
      site_id: ask.site_id,
      actor: ask.actor,
      started_by_kind: if(ask.by_itself, do: :source, else: :person),
      sandbox: true,
      stand_in: %{"mode" => "run"},
      skills: if(ask.skills != [], do: ask.skills),
      asked_for: asked_for(ask.job)
    }

    fn ->
      Steps
      |> Task.Supervisor.async_nolink(fn -> type.run(given, context) end)
      |> Task.yield(ask.timeout_ms)
    end
    |> Task.async()
    |> Task.await(:infinity)
    |> case do
      {:ok, ended} -> alone(ended, ask.schema)
      {:exit, _reason} -> {:error, no_answer()}
      nil -> {:error, :timeout}
    end
  end

  # Its usage row names the job of the site it was asked for, whichever model answered.
  defp asked_for(job) when job != "default" do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, _module} -> job
      :error -> nil
    end
  end

  defp asked_for(_default), do: nil

  defp alone({:ok, %{outcome: outcome, output: output}}, schema),
    do: answer(%{"outcome" => outcome, "output" => output}, schema, nil, nil)

  defp alone({:ok, %{wait: _until}}, _schema),
    do: {:error, gettext("The model's provider asks to slow down. Try again in a moment.")}

  defp alone({:error, %{message: sentence}}, _schema), do: {:error, sentence}
  defp alone({:error, sentence}, _schema) when is_binary(sentence), do: {:error, sentence}
  defp alone({:error, _reason}, _schema), do: {:error, no_answer()}

  # The run's topic is followed before the run is read, so an end between the two is not missed.
  defp awaited(run, ask) do
    fn ->
      [topic | _others] = Topics.run(run.id)
      :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
      until = System.monotonic_time(:millisecond) + ask.timeout_ms
      run |> reread() |> ended(topic, until)
    end
    |> Task.async()
    |> Task.await(:infinity)
    |> case do
      %Run{} = run ->
        answer(get_in(run.data, ["steps", @step]), ask.schema, run.id, run.error)

      :timeout ->
        {:error, :timeout}
    end
  end

  defp ended(%{state: state} = run, _topic, _until) when state in @ended, do: run

  defp ended(run, topic, until) do
    receive do
      %Phoenix.Socket.Broadcast{topic: ^topic} -> run |> reread() |> ended(topic, until)
    after
      max(until - System.monotonic_time(:millisecond), 0) -> :timeout
    end
  end

  defp reread(run), do: Ash.get!(Run, run.id, tenant: run.site_id, authorize?: false)

  # What the question's step ended with, `failed` the sentence of a run that failed.
  defp answer(ended, schema, run_id, failed) do
    case ended do
      %{"outcome" => "ok", "output" => output} ->
        {:ok,
         %{
           answer: said(schema, output),
           model: output["model"],
           usage: output["usage"],
           run_id: run_id,
           files_read: output["files_read"] || []
         }}

      %{"outcome" => "invalid", "output" => %{"errors" => errors}} ->
        {:error, Enum.join(errors, " ")}

      %{"outcome" => "refused", "output" => %{"why" => why}} ->
        {:error, why}

      _no_answer ->
        {:error, failed || no_answer()}
    end
  end

  defp no_answer, do: gettext("The model gave no answer.")

  @about ~w(model fell_back usage card files_read)

  defp said(nil, %{"text" => text}), do: text
  defp said(_schema, output), do: Map.drop(output, @about)

  @doc "What the engine refused, in the words of its own messages."
  @spec sentence(map()) :: String.t()
  def sentence(%{errors: _errors} = error), do: Raised.refusal(error, "an AI question")
end
