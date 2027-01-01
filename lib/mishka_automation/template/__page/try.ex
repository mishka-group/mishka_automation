# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.Try do
  @moduledoc """
  "Try it", step 4 of the Templates page's setup (#34): one sandbox run of what the template
  makes, then the workflow.

  A sandbox run needs its workflow, so `start/4` makes the draft first as a try
  (`:create_from_template` with `try: true`, or `:master_create_from_template` on the site of
  `opts`' tenant for a master on All sites), or saves the new answers into the try it made
  before, and starts one sandbox run of it with the template's sample input for those answers
  (`MishkaAutomation.Engine.Sandbox`: reads are real, outside actions are only written down, a
  person's step is answered by the sandbox). `create/2` keeps the try ("Create the workflow"),
  `drop/2` removes one the person left for another template.

  `steps/3` reads what the run did, one query for its step runs, as the words of the panel: each
  of the template's steps is `:waits`, `:running`, `:done`, `:written` (an outside action written
  down, not done), `:answered` (a person's step answered by the sandbox), `:not_well` (it ran
  and went the way its type counts as not well, as a check that answers `unhealthy`; `outcome` says
  which), `:failed` (with its error) or `:skipped` (the run ended without it). Its `detail` says what the step found or would
  have done, from what the run kept: a check's status and how long it took, the text of a card
  and who it would ask, the method and address of a call written down.

  `start/4` takes `:name` and `:project_id` in the answers' meta; changed answers after a try
  never keep the old try (the panel drops it, `drop/2`). A try lives as long as the page that made
  it: a small process beside the page drops it, with its runs, when the page ends and nobody created
  the workflow (`watch/2`). One a stopped node left behind is removed by `MishkaAutomation.Workflow`'s
  AshOban sweep after a day.

  ## Telemetry

    * `[:mishka_cms, :automation_template, :tried]` when a try starts, with the metadata
      `:template`, `:workflow_id` and `:run_id`;
    * `[:mishka_cms, :automation_template, :created]` when a try is kept, with `:template` and
      `:workflow_id`;
    * `[:mishka_cms, :automation_template, :dropped]` when one is dropped, with the same.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.People, as: CardPeople
  alias MishkaAutomation.{People, Run, Scope, SiteClock, StepRun, Workflow}
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Page.Entry

  @tried [:mishka_cms, :automation_template, :tried]
  @created [:mishka_cms, :automation_template, :created]
  @dropped [:mishka_cms, :automation_template, :dropped]

  @doc "The task supervisor of the processes that wait beside a page for its end, see `watch/2`."
  @spec tasks() :: module()
  def tasks, do: MishkaAutomation.Template.Page.Tries

  @doc "The telemetry events of a try started, created and dropped, see the moduledoc."
  @spec events() :: %{tried: [atom()], created: [atom()], dropped: [atom()]}
  def events, do: %{tried: @tried, created: @created, dropped: @dropped}

  @doc """
  Starts one sandbox run of `entry` with `answers` (as a form posts them), as `opts`' actor on its
  tenant, the new try named and placed as `opts`' `:meta` says (`%{name:, project_id:, instead:}`, each
  optional). `workflow` is the try made before, or nil; its draft is saved again with the answers. A
  run that cannot start (a draft that does not build yet) still leaves the try, so the person
  can create the draft and fix it in the builder: `{:error, workflow, error}`.
  """
  @spec start(Entry.t(), map(), Workflow.t() | nil, keyword()) ::
          {:ok, Workflow.t(), Run.t()} | {:error, Workflow.t() | nil, term()}
  def start(entry, answers, workflow, opts) do
    {meta, opts} = Keyword.pop(opts, :meta, %{})

    case tried(entry, answers, workflow, meta, opts) do
      {:ok, workflow} -> run(entry, workflow, opts)
      {:error, error} -> {:error, workflow, error}
    end
  end

  @doc """
  Starts one more sandbox run of the try `workflow` with `extra` run arguments (such as
  `stand_ins`, so a step answers what the person wants to see), with the same sample input.
  """
  @spec again(Entry.t(), Workflow.t(), map(), keyword()) ::
          {:ok, Workflow.t(), Run.t()} | {:error, Workflow.t(), term()}
  def again(entry, workflow, extra, opts), do: run(entry, workflow, opts, extra)

  defp run(entry, workflow, opts, extra \\ %{}) do
    params =
      Map.merge(
        %{workflow_id: workflow.id, sandbox: true, input: Template.sample_of(workflow.draft)},
        extra
      )

    case Scope.create(Run, :start, params, opts[:actor], workflow.site_id) do
      {:ok, run} ->
        :telemetry.execute(@tried, %{}, %{
          template: entry.key,
          workflow_id: workflow.id,
          run_id: run.id
        })

        {:ok, workflow, run}

      {:error, error} ->
        {:error, workflow, error}
    end
  end

  defp tried(entry, answers, nil, meta, opts) do
    input =
      meta
      |> Map.take([:name, :project_id, :instead])
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()
      |> Map.merge(%{answers: answers, try: true})

    entry.key |> make(input, opts) |> watch(opts)
  end

  defp tried(entry, answers, %Workflow{} = workflow, meta, opts) do
    with {:ok, built} <- Template.answers(entry, answers) do
      draft =
        entry
        |> Template.draft(built)
        |> Template.instead(entry, meta[:instead])
        |> Map.put("meta", workflow.draft["meta"])
        |> Template.put_sample(entry, built)

      metadata = Map.merge(workflow.draft["metadata"] || %{}, draft["metadata"] || %{})

      Scope.update(
        workflow,
        :save_draft,
        %{draft: workflow.draft |> Map.merge(draft) |> Map.put("metadata", metadata)},
        opts[:actor]
      )
    end
  end

  defp make(key, input, opts) do
    case Keyword.fetch!(opts, :actor) do
      %{site_id: nil} = actor ->
        site_input = Map.put(input, :site_id, Keyword.fetch!(opts, :tenant))
        MishkaAutomation.master_create_from_template(key, site_input, actor: actor)

      _site_person ->
        MishkaAutomation.create_from_template(key, input, opts)
    end
  end

  @doc """
  Drops the try just `made`, with its runs, once the calling process, the page that made it, ends:
  the tab was closed or the person opened another page. It is read again then, so a workflow the
  person created in the meantime stays. Hands `made` back; one that was refused is watched by nobody.
  """
  @spec watch({:ok, Workflow.t()} | {:error, term()}, keyword()) ::
          {:ok, Workflow.t()} | {:error, term()}
  def watch({:ok, workflow} = made, opts) do
    page = self()

    {:ok, _beside} =
      Task.Supervisor.start_child(tasks(), fn ->
        ref = Process.monitor(page)

        receive do
          {:DOWN, ^ref, :process, _page, _reason} -> workflow |> still_try() |> drop(opts)
        end
      end)

    made
  end

  def watch(refused, _opts), do: refused

  defp still_try(%{id: id, site_id: site_id}) do
    Workflow
    |> Ash.Query.filter(id == ^id and template_try == true and state == :draft)
    |> Ash.read_one!(authorize?: false, tenant: site_id)
  end

  @doc "Keeps the try `workflow`: the workflow is created."
  @spec create(Workflow.t(), keyword()) :: {:ok, Workflow.t()} | {:error, term()}
  def create(workflow, opts) do
    with {:ok, kept} <- Scope.update(workflow, :keep_template, opts[:actor]) do
      :telemetry.execute(@created, %{}, %{template: kept.template_key, workflow_id: kept.id})
      {:ok, kept}
    end
  end

  @doc "Drops the try `workflow` and its runs; one already kept, or none, stays."
  @spec drop(Workflow.t() | nil, keyword()) :: :ok
  def drop(%Workflow{template_try: true} = workflow, opts) do
    with :ok <- Scope.destroy(workflow, :drop_template_try, opts[:actor]) do
      :telemetry.execute(@dropped, %{}, %{
        template: workflow.template_key,
        workflow_id: workflow.id
      })
    end

    :ok
  end

  def drop(_workflow, _opts), do: :ok

  @doc """
  What each of `entry`'s steps did in the run `run` (`%{state:, ...}`): `%{id:, name:, kind:,
  status:, outcome:, error:, detail:}` in the template's order. One query, and one more for the names
  of the people its cards ask.
  """
  @spec steps(Entry.t(), Run.t() | nil, keyword()) :: [map()]
  def steps(entry, nil, _opts),
    do: Enum.map(entry.steps, &Map.merge(&1, %{status: :waits, error: nil}))

  def steps(entry, run, opts) do
    runs = step_runs(run, opts)
    ended? = ended?(run)
    settings = Map.new((run.definition || %{})["steps"] || [], &{&1["id"], &1["settings"] || %{}})

    named = settings |> Map.values() |> named(opts[:actor])

    Enum.map(entry.steps, fn step ->
      latest = runs |> Map.get(step.id, []) |> telling()

      step
      |> Map.merge(found(latest, Map.get(settings, step.id, %{}), ended?, named))
      |> Map.put(:outcome, latest && latest.outcome)
    end)
  end

  # The step run its row tells of: its last one, but of a step that ran for several items the first
  # that did not go well.
  defp telling(runs) do
    case List.last(runs) do
      %{state: :failed} = failed -> failed
      last -> Enum.find(runs, last, &(status(&1, true).status == :not_well))
    end
  end

  @doc """
  The people the cards of these steps' `settings` ask by name (`user:<id>`), by id, as `actor` may
  read them (`MishkaAutomation.People.by_id/2`), for `found/4`. One query, none when they name nobody.
  """
  @spec named([map()], map() | nil) :: %{String.t() => %{id: String.t(), name: String.t()}}
  def named(settings, actor) do
    settings
    |> Enum.flat_map(&CardPeople.named_ids(%{asked: &1["answered_by"]}))
    |> People.by_id(actor)
  end

  @doc """
  The step runs of `run`, in the order they began, by step id: one query, read with `opts`
  (`actor`, `tenant`).
  """
  @spec step_runs(Run.t(), keyword()) :: %{String.t() => [StepRun.t()]}
  def step_runs(run, opts) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.select([:step_id, :state, :recorded, :outcome, :output, :error, :type])
    |> Ash.read!(opts)
    |> Enum.group_by(& &1.step_id)
  end

  @doc "Whether `run` has ended, however it ended."
  @spec ended?(Run.t()) :: boolean()
  def ended?(run), do: run.state in [:succeeded, :failed, :cancelled, :skipped]

  @doc """
  What one step did in a try, from its latest step run (nil when it has none yet), its settings
  in the run's definition, whether the run has ended and the people its card asks (`named/2`):
  `%{status:, error:, detail:}`, the words of the panel (see the moduledoc).
  """
  @spec found(StepRun.t() | nil, map(), boolean(), %{
          String.t() => %{id: String.t(), name: String.t()}
        }) :: %{
          status: atom(),
          error: String.t() | nil,
          detail: String.t() | nil
        }
  def found(step_run, settings, ended?, named) do
    found = status(step_run, ended?)
    Map.put(found, :detail, detail(found.status, step_run, settings, named))
  end

  defp detail(_status, %{output: %{"stand_in" => true}, outcome: outcome}, _settings, _named),
    do: gettext("Answered by its stand-in: {$outcome}.", outcome: outcome)

  defp detail(:answered, _step_run, %{"prompt" => prompt} = settings, named) do
    gettext("The card: \"{$prompt}\" It would ask: {$who}.",
      prompt: prompt,
      who: CardPeople.who(settings["answered_by"] || [], named)
    )
  end

  defp detail(
         :written,
         %{output: %{"would" => %{"method" => method, "url" => url}}},
         _settings,
         _named
       ),
       do: gettext("It would send {$method} {$url}.", method: method, url: url)

  defp detail(_status, %{output: %{"latency_ms" => ms} = output}, _settings, _named)
       when is_integer(ms) do
    case output do
      %{"status" => code, "reason" => reason} when is_binary(reason) and reason != "" ->
        gettext("Status {$code} in {$ms} ms: {$reason}",
          code: code || "none",
          ms: ms,
          reason: reason
        )

      %{"status" => code} when is_integer(code) ->
        gettext("Status {$code} in {$ms} ms.", code: code, ms: ms)

      %{"reason" => reason} when is_binary(reason) and reason != "" ->
        gettext("No answer after {$ms} ms: {$reason}", ms: ms, reason: reason)

      _no_status ->
        gettext("No answer after {$ms} ms.", ms: ms)
    end
  end

  defp detail(_status, _step_run, _settings, _named), do: nil

  @doc """
  When the try's draft starts next on its own: the next time of its schedule trigger in its time
  zone, as `{DateTime, zone}`, or nil when it starts by hand or another way.
  """
  @spec next_start(Workflow.t() | nil, DateTime.t()) :: {DateTime.t(), String.t()} | nil
  def next_start(workflow, now \\ DateTime.utc_now())

  def next_start(%Workflow{draft: %{"triggers" => triggers}} = workflow, now)
      when is_list(triggers) do
    with %{"settings" => %{"cron" => cron} = settings} <-
           Enum.find(triggers, &(&1["type"] == "schedule")),
         zone = SiteClock.schedule_zone(settings, workflow.site_id),
         {:ok, expression} <- Crontab.CronExpression.Parser.parse(cron),
         {:ok, local} <- DateTime.shift_zone(now, zone),
         {:ok, naive} <-
           Crontab.Scheduler.get_next_run_date(expression, DateTime.to_naive(local)),
         {:ok, next} <- DateTime.from_naive(naive, zone) do
      {next, zone}
    else
      _none -> nil
    end
  end

  def next_start(_workflow, _now), do: nil

  defp status(nil, true), do: %{status: :skipped, error: nil}
  defp status(nil, false), do: %{status: :waits, error: nil}

  defp status(%{state: state}, _ended) when state in [:running, :waiting],
    do: %{status: :running, error: nil}

  defp status(%{state: :failed, error: error}, _ended),
    do: %{status: :failed, error: error || gettext("The step failed.")}

  defp status(%{output: %{"stand_in" => true}}, _ended), do: %{status: :done, error: nil}

  defp status(%{output: %{"answered_by" => "sandbox"}}, _ended),
    do: %{status: :answered, error: nil}

  defp status(%{recorded: true}, _ended), do: %{status: :written, error: nil}
  defp status(%{state: :skipped}, _ended), do: %{status: :skipped, error: nil}

  defp status(%{type: type, outcome: outcome}, _ended) do
    case outcome in failures(type) do
      true -> %{status: :not_well, error: nil}
      false -> %{status: :done, error: nil}
    end
  end

  @doc """
  The stand-ins that send the try `workflow` down its not-well path ("Try the not-well path"):
  its first step whose type has a failure outcome answers that outcome (a check is unhealthy, an
  approval is rejected), and what comes after runs as it would. Empty when no step can fail.
  """
  @spec not_well(Workflow.t() | nil) :: map()
  def not_well(%Workflow{draft: %{"steps" => steps}}) when is_list(steps),
    do: Enum.find_value(steps, %{}, &failure/1)

  def not_well(_workflow), do: %{}

  defp failure(%{"id" => id, "type" => type}) do
    case failures(type) do
      [outcome | _rest] -> %{id => %{"outcome" => outcome, "output" => %{}}}
      [] -> nil
    end
  end

  defp failure(_step), do: nil

  # The outcomes the step type `type` counts as not well, none for one that is gone.
  defp failures(type) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info().failures
      _gone -> []
    end
  end

  @doc "Whether `run` has ended, and how: `:none` (not started), `:running`, `:ok`, `:warned` (with a warning) or `:failed`."
  @spec outcome(Run.t() | nil) :: :none | :running | :ok | :warned | :failed
  def outcome(nil), do: :none
  def outcome(%{state: :succeeded, warned: true}), do: :warned
  def outcome(%{state: :succeeded}), do: :ok
  def outcome(%{state: state}) when state in [:failed, :cancelled], do: :failed
  def outcome(_run), do: :running
end
