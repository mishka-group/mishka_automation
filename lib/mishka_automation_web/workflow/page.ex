# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Page do
  @moduledoc """
  What One workflow (#56) reads and says about its workflow, apart from how it draws it
  (`MishkaAutomationWeb.Workflow.Parts`): the one read of the page (the workflow, its newest run,
  that run's step records and the card it waits on), the lane of its steps with each step's state
  in that run, the banner of its state, the words of its version chip, and the evidence for its
  next level (`evidence/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.{Budget, ConnectionCall, Plugins, Run, StepRun, Version, Wait, Workflow}
  alias MishkaAutomation.Builder.{Publishing, WhatChanged}
  alias MishkaAutomation.Decisions.People, as: Named
  alias MishkaAutomation.Engine.Errors
  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Resources.Changes.AskLevel
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Workflow.{Answerers, Definition, Readable, RunsOn, Trust, Unreadable}
  alias MishkaAutomation.Workflow.Draft, as: WorkflowDraft
  alias MishkaAutomationWeb.{Design, Needs, Routes}
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaAutomationWeb.Run.Parts, as: RunParts
  alias MishkaAutomationWeb.Run.{StepWords, Words}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.When
  alias MishkaAutomationWeb.Workflow.{Proof, StepChecks, Uses}
  alias MishkaCmsCore.Localized

  @doc """
  The workflow `id` as `actor` reads it, with everything the head, the banner and the lane draw,
  in two: the row (of any site the person may read, so a master on All sites opens it too), then
  everything else in its site: its newest run, that run's step records and the card it waits on.
  """
  @spec read(String.t(), map()) :: {:ok, Workflow.t()} | {:error, term()}
  def read(id, actor) do
    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         {:ok, loaded} <- Ash.load(workflow, loads(), actor: actor, tenant: workflow.site_id) do
      {:ok,
       loaded
       |> Unreadable.seen()
       |> failing_call(actor)
       |> skipping_connection(actor)
       |> budgeted(actor)
       |> needed(actor)}
    end
  end

  # Why its starts or a run of it wait, for its own banner (`needs/1`): no query while nothing it
  # needs is missing.
  defp needed(workflow, actor) do
    case Needs.of_workflow(workflow, actor) do
      [] ->
        workflow

      said ->
        workflow
        |> Ash.Resource.put_metadata(:needs_said, said)
        |> Ash.Resource.put_metadata(:last_failure, last_failure(workflow, actor))
    end
  end

  # What waits is newer than the run that failed, whose own banner is gone then: one query, only for
  # a workflow that waits, and none when that banner is there.
  defp last_failure(%{latest_run: %{state: :failed}}, _actor), do: nil

  defp last_failure(workflow, actor) do
    Run
    |> Ash.Query.filter(
      workflow_id == ^workflow.id and not sandbox and state in [:succeeded, :failed]
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.load(:number)
    |> Ash.read_one(actor: actor, tenant: workflow.site_id)
    |> case do
      {:ok, %{state: :failed} = run} -> run
      _went_well_or_none -> nil
    end
  end

  @doc "The last run of a `workflow` that waits, when it failed and nothing went well since; else nil."
  @spec last_failure(Workflow.t()) :: Run.t() | nil
  def last_failure(%{__metadata__: metadata}), do: metadata[:last_failure]

  @doc "What `workflow` waits for and why (`MishkaAutomationWeb.Needs`), `[]` for nothing."
  @spec needs(Workflow.t()) :: [MishkaAutomation.WaitReason.Said.t()]
  def needs(%{__metadata__: %{needs_said: said}}), do: said
  def needs(_workflow), do: []

  # Whether a draft with an AI step has a month's budget of its own, and its eval suite, for its list:
  # two more reads, only for such a draft. The budget is a yes or no, so it is read for everyone who
  # may open the draft.
  defp budgeted(%{shown_state: :draft} = workflow, actor) do
    case workflow |> lane() |> Uses.ai?() do
      true ->
        budget? =
          Budget
          |> Ash.Query.filter(
            scope == :workflow and scope_id == ^workflow.id and period == :month
          )
          |> Ash.exists?(tenant: workflow.site_id, authorize?: false)

        workflow
        |> Ash.Resource.put_metadata(:budget?, budget?)
        |> Ash.Resource.put_metadata(:evals, evals(workflow, actor))

      false ->
        workflow
    end
  end

  defp budgeted(workflow, _actor), do: workflow

  # The list of a draft leaves its eval suite out when it cannot be read; the tab that shows it says so.
  defp evals(workflow, actor) do
    case Proof.fetch_suite(workflow, actor) do
      {:ok, suite} ->
        suite

      {:error, _error} ->
        Logger.warning(
          "[mishka_automation] the eval suite of workflow #{workflow.id} could not be read, so its page leaves it out"
        )

        nil
    end
  end

  # The connection a workflow skips its runs for (ADR 0020), for the banner's link: one more
  # query, only while it skips, and only when the reader may read the connection.
  defp skipping_connection(%{skipping_connection_id: id} = workflow, actor) when is_binary(id) do
    case Ash.load(workflow, [skipping_connection: [:name, :slug, :site_id]],
           actor: actor,
           tenant: workflow.site_id
         ) do
      {:ok, loaded} -> loaded
      {:error, _error} -> workflow
    end
  end

  defp skipping_connection(workflow, _actor), do: workflow

  # A failing workflow's newest refused or failed connection call of its latest run, with its
  # connection, for the banner: one more query, only while it fails, and only what the reader may
  # read of the connection's calls (Settings).
  defp failing_call(%{shown_state: :failing, latest_run: %{id: run_id}} = workflow, actor) do
    query =
      ConnectionCall
      |> Ash.Query.filter(run_id == ^run_id and outcome in [:refused, :failed])
      |> Ash.Query.sort(at: :desc)
      |> Ash.Query.limit(1)
      |> Ash.Query.load(connection: [:name, :slug, :site_id])

    case Ash.load(workflow, [connection_calls: query], actor: actor, tenant: workflow.site_id) do
      {:ok, loaded} -> loaded
      {:error, _error} -> workflow
    end
  end

  defp failing_call(workflow, _actor), do: workflow

  @doc "What `read/2` loads."
  @spec loads() :: list()
  def loads do
    [
      :shown_state,
      :actor_role,
      :run_count,
      :live_run_count,
      :open_run_count,
      :going_count,
      :runs_today,
      :well_share,
      :to_do,
      :recent,
      :run_costs,
      :trigger,
      :start_count,
      :step_count,
      :owner_text,
      :paused_by_text,
      :archived_by_text,
      :evidence,
      :open_request_id,
      :needs_text,
      :needing_starts,
      :oldest_needing_at,
      :needing_runs,
      :live_needs,
      :last_number,
      site: [:name],
      project: [:name, :slug],
      owner: [:email, :name],
      paused_by: [:email, :name],
      archived_by: [:email, :name],
      live_version: [:number, :published_at, :definition],
      candidate_version: [:number, :definition],
      latest_run: run_loads(),
      open_runs: [:number, :shown_state, :current_step_name],
      asking_card: [run: [:number, :shown_state, :current_step_name]]
    ]
  end

  # What a run the lane shows loads: its step records and what it waits on, a card or a timer.
  defp run_loads do
    step_runs =
      StepRun
      |> Ash.Query.select([
        :step_id,
        :type,
        :state,
        :outcome,
        :error,
        :output,
        :inserted_at,
        :visit,
        :attempt,
        :branches_total,
        :branches_ok,
        :branches_failed,
        :held
      ])
      |> Ash.Query.load(:let_on?)
      |> Ash.Query.sort(inserted_at: :asc)

    waits = Wait |> Ash.Query.filter(state == :open) |> Ash.Query.sort(inserted_at: :desc)

    [
      :number,
      :shown_state,
      :ended_on,
      :current_step_name,
      :started_by_text,
      step_runs: step_runs,
      waits: waits
    ]
  end

  @doc """
  `workflow` with the run `run_id` in place of its newest run, so the lane, its steps and their
  drawers show that run; the newest run stays in the record's metadata as `:newest_run`. The run
  is read only when it is one of this workflow's and not already the newest; any other `run_id`
  (nil, unknown, another workflow's) leaves `workflow` as it is.
  """
  @spec pick_run(Workflow.t(), String.t() | nil, map()) :: Workflow.t()
  def pick_run(%{latest_run: %{id: id}} = workflow, id, _actor), do: workflow
  def pick_run(workflow, run_id, _actor) when not is_binary(run_id), do: workflow

  def pick_run(workflow, run_id, actor) do
    Run
    |> Ash.Query.filter(id == ^run_id and workflow_id == ^workflow.id)
    |> Ash.Query.load(run_loads())
    |> Ash.read_one(actor: actor, tenant: workflow.site_id)
    |> case do
      {:ok, %Run{} = run} ->
        workflow
        |> Ash.Resource.put_metadata(:newest_run, workflow.latest_run)
        |> Map.put(:latest_run, run)

      _none ->
        workflow
    end
  end

  @doc """
  The runs the lane can show, for the choice above it, tries in the sandbox aside: the newest run and
  every run that has not ended (the newest 5), each once and newest first, with the one shown marked, and `more`, how many
  other runs have not ended. There is nothing to choose when it holds one run.
  """
  @spec lane_runs(Workflow.t()) :: %{choices: [map()], more: non_neg_integer()}
  def lane_runs(workflow) do
    shown = workflow.latest_run
    newest = Map.get(workflow.__metadata__, :newest_run, shown)
    open = if is_list(workflow.open_runs), do: workflow.open_runs, else: []

    choices =
      [newest | open]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.number, :desc)
      |> Enum.map(fn run ->
        %{
          id: run.id,
          number: Words.number(run),
          state: run.shown_state,
          newest?: newest && run.id == newest.id,
          shown?: shown && run.id == shown.id
        }
      end)

    choices =
      if shown && not Enum.any?(choices, & &1.shown?) do
        [
          %{
            id: shown.id,
            number: Words.number(shown),
            state: shown.shown_state,
            newest?: false,
            shown?: true
          }
          | choices
        ]
      else
        choices
      end

    open_count = workflow.open_run_count || 0
    %{choices: choices, more: max(open_count - length(open), 0)}
  end

  @doc "Its runs on each of the last 14 days, failed apart (the Activity block), in one read."
  @spec activity(String.t(), String.t(), map()) :: {:ok, [map()]} | {:error, term()}
  def activity(id, site_id, actor) do
    with {:ok, workflow} <-
           Ash.get(Workflow, id,
             action: :read_any,
             actor: actor,
             tenant: site_id,
             load: [:runs_by_day]
           ) do
      {:ok, workflow.runs_by_day || []}
    end
  end

  @doc "Its newest `limit` runs, as the rows of Latest runs draw them."
  @spec latest_runs(String.t(), String.t(), map(), pos_integer()) ::
          {:ok, [Run.t()]} | {:error, term()}
  def latest_runs(id, site_id, actor, limit) do
    Run
    |> Ash.Query.filter(workflow_id == ^id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(limit)
    |> Ash.Query.load([:number, :shown_state, :started_by_text])
    |> Ash.read(actor: actor, tenant: site_id)
  end

  @doc ~s(The share of the last 20 runs that finished well, "95%", or "n/a" before one finished.)
  @spec share(map() | nil) :: String.t()
  def share(%{"finished" => finished, "well" => well}) when is_integer(finished) and finished > 0,
    do: Localized.number(well / finished, format: :percent, rounding_mode: :half_up)

  def share(_recent), do: gettext("n/a")

  @doc ~s(A time in milliseconds as the pages say it: "850 ms", "12s", "2m 5s", or "n/a".)
  @spec ms(number() | nil) :: String.t()
  def ms(nil), do: gettext("n/a")
  def ms(ms) when ms < 1000, do: "#{round(ms)} ms"

  def ms(ms),
    do:
      Words.duration(%{
        inserted_at: ~U[2000-01-01 00:00:00Z],
        finished_at: DateTime.add(~U[2000-01-01 00:00:00Z], round(ms), :millisecond)
      })

  @doc "The height of a bar of `count` runs, in percent of the busiest day of `days`."
  @spec bar(integer(), [map()]) :: number()
  def bar(count, days) do
    case days |> Enum.map(& &1["runs"]) |> Enum.max(fn -> 0 end) do
      0 -> 0
      busiest -> Float.round(count / busiest * 100, 1)
    end
  end

  @doc ~s(A day of the Activity axis, "Oct 30".)
  @spec day_label(map() | nil) :: String.t()
  def day_label(%{"day" => day}) when is_binary(day) do
    case Date.from_iso8601(String.slice(day, 0, 10)) do
      {:ok, date} -> Localized.date(date, :MMMd)
      _error -> ""
    end
  end

  def day_label(_day), do: ""

  @doc """
  The Version fact: when the live version was published and whether the draft differs from it, "v14 ·
  published 3 hr. ago · draft has changes", or "Draft · not published yet".
  """
  @spec version_fact(Workflow.t()) :: String.t()
  def version_fact(%{live_version: %{number: number, published_at: at}} = workflow) do
    published = WorkflowParts.ago(at)

    case WorkflowParts.unpublished?(workflow) do
      true -> gettext("v{$n} · published {$when} · draft has changes", n: number, when: published)
      false -> gettext("v{$n} · published {$when}", n: number, when: published)
    end
  end

  def version_fact(_workflow), do: gettext("Draft · not published yet")

  @doc "Who answers its cards, as the workflow names them, or \"Nobody named yet\"."
  @spec answers(Workflow.t()) :: String.t()
  def answers(%{draft: draft}) do
    case Answerers.of(draft || %{}) do
      [_ | _] = people ->
        gettext(
          ".input {$count :number}\n.match $count\none {{One person}}\n* {{{$count} people}}",
          count: length(people)
        )

      [] ->
        gettext("As each step names them")
    end
  end

  @doc """
  One step over its last 20 records (the step drawer), or nil when they cannot be read. `"well"` are
  the finished ones whose outcome did not fall short (`MishkaAutomation.StepType.fell_short?/2`), as
  the runs with no warning are in the workflow's own share.
  """
  @spec step_numbers(Workflow.t(), String.t(), map()) :: map() | nil
  def step_numbers(workflow, step_id, actor) do
    case Ash.load(workflow, [step_numbers: %{step_id: step_id}],
           actor: actor,
           tenant: workflow.site_id
         ) do
      {:ok, %{step_numbers: %{"ended" => ended} = numbers}} ->
        Map.put(
          numbers,
          "well",
          Enum.count(ended, &(not StepType.fell_short?(&1["type"], &1["outcome"])))
        )

      {:error, _error} ->
        nil
    end
  end

  @doc """
  One version for the version drawer (`"draft"` for the draft): the version with who published it,
  what it changed against the one before (the draft of a live workflow has none), and field by field what it differs in
  from the live one (`MishkaAutomation.Builder.WhatChanged`); nil when the person may not read it.
  """
  @spec version(Workflow.t(), String.t(), map()) :: map() | nil
  def version(workflow, "draft", actor) do
    %{
      version: nil,
      changes:
        if(is_nil(workflow.live_version), do: VersionChanges.diff(nil, Readable.of(workflow))),
      against_live: if(workflow.live_version, do: Publishing.changed_fields(workflow, actor))
    }
  end

  def version(workflow, id, actor) do
    opts = [actor: actor, tenant: workflow.site_id, load: [:changes, :published_by_text]]

    case MishkaAutomation.get_version(id, opts) do
      {:ok, %{workflow_id: workflow_id} = version} when workflow_id == workflow.id ->
        %{
          version: version,
          changes: version.changes,
          against_live: against_live(workflow, version, actor)
        }

      _other ->
        nil
    end
  end

  defp against_live(%{live_version_id: id}, %{id: id}, _actor), do: :live

  defp against_live(%{live_version: %{definition: live}} = workflow, version, actor),
    do:
      Definition.today(live)
      |> VersionChanges.apart(Definition.today(version.definition))
      |> WhatChanged.told(%{actor: actor, site_id: workflow.site_id})

  defp against_live(_workflow, _version, _actor), do: nil

  @doc "The steps the lane draws: the live version's, or the draft's before the first publish."
  @spec steps(Workflow.t()) :: [map()]
  def steps(%{live_version: %{definition: %{"steps" => steps}}}) when is_list(steps), do: steps
  def steps(%{draft: %{}} = workflow), do: workflow |> Readable.of() |> RunsOn.steps()
  def steps(_workflow), do: []

  @doc """
  The lane: each step with its state in the newest run, `:done`, `:warned` (it ended on an outcome
  that did not go well, said in `ended`: "Ended: no tools"; `:stopped` and "Rejected" after a
  person's no), `:kept` (from the run it was
  started again from), `:run`, `:wait`, `:fail`, `:stopped`, `:skipped` (a finished run left it out, with why:
  "Skipped, the list was empty"), or, when that run did not reach it, `:todo`. Every step of a draft is `:untried` and every step of a
  paused workflow `:paused`, whatever its newest run did.

  Where a step stands is asked where the run's page asks it (`MishkaAutomationWeb.Run.Page.at/3`,
  kept in `at`), so a step that waits, for a person, its time, a budget, its group's branches or
  its next try, says here what it says there. Each step also says how often it ran in
  that run: `round`, the newest pass of a loop over it (nil for the first), `try`, the newest try
  of its retry (nil for the first), and `branches`, a group's counts ("3 of 3 branches").
  """
  @spec lane(Workflow.t()) :: [map()]
  def lane(workflow) do
    {reached, left_out} =
      case workflow.shown_state in [:paused, :draft] do
        true -> {%{}, %{}}
        false -> {reached(workflow.latest_run), left_out(workflow)}
      end

    rest = %{
      state: rest(workflow.shown_state),
      at: nil,
      ended: nil,
      round: nil,
      try: nil,
      branches: nil
    }

    run = with_version(workflow)

    for {step, {_place, number}} <- workflow |> steps() |> WorkflowDraft.numbered() do
      stands =
        reach(reached[step["id"]], step, run) ||
          skipped(rest, left_out[step["id"]])

      Map.merge(stands, %{
        id: step["id"],
        number: number,
        name: step["name"] || step["id"],
        type: step["type"],
        kind: step_kind(step["type"]),
        tool: tool_of(step),
        ai: ai_of(step),
        agent: agent_of(step),
        skills: skills_of(step),
        note: step["note"],
        error: error_of(workflow.latest_run, step["id"], :error),
        output: error_of(workflow.latest_run, step["id"], :output)
      })
    end
  end

  @doc "How many steps of `lane` a person made; the check of a loop is drawn and has no number."
  @spec step_count([map()]) :: non_neg_integer()
  def step_count(lane), do: Enum.count(lane, & &1.number)

  # The Library tool a "Use a CMS tool" step calls (`MishkaAutomation.StepType.ToolCall`).
  defp tool_of(%{"type" => "cms.tool_call", "settings" => %{"tool" => tool}})
       when is_binary(tool),
       do: tool

  defp tool_of(_step), do: nil

  # The settings of a step that asks a model: its prompt, its skills and the model it names.
  defp ai_of(%{"type" => type, "settings" => %{} = settings}),
    do: if(step_kind(type) == :ai, do: settings)

  defp ai_of(_step), do: nil

  # The skills a step names, for its model or for its coding agent.
  defp skills_of(%{"settings" => %{"skills" => names}}) when is_list(names), do: names
  defp skills_of(_step), do: []

  # The coding agent a step gives its work to, by name.
  defp agent_of(%{"type" => "agent.session"} = step), do: agent_name(step["settings"]["agent"])

  defp agent_of(%{"settings" => %{"work" => work} = settings}) when work in ["mine", "server"],
    do: agent_name(settings["agent"])

  defp agent_of(_step), do: nil

  defp agent_name(key) do
    case Plugins.fetch(:coding_agents, key) do
      {:ok, agent} -> agent.info().label
      :error -> gettext("Any coding agent")
    end
  end

  # The step runs of the run by their step, oldest first.
  defp reached(%{step_runs: step_runs}) when is_list(step_runs),
    do: Enum.group_by(step_runs, & &1.step_id)

  defp reached(_run), do: %{}

  # Why its newest run left steps out, read from the version it ran.
  defp left_out(workflow) do
    case with_version(workflow) do
      %Run{version: %Version{}} = run -> RunPage.left_out(run)
      _no_run_or_another_version -> %{}
    end
  end

  # The run with the version it ran, when that is one the page has already.
  defp with_version(%{latest_run: %Run{version_id: id} = run} = workflow) do
    [workflow.live_version, workflow.candidate_version]
    |> Enum.find(&match?(%{id: ^id}, &1))
    |> case do
      nil -> run
      version -> %{run | version: version}
    end
  end

  defp with_version(%{latest_run: run}), do: run

  defp skipped(rest, nil), do: rest

  defp skipped(rest, why),
    do: %{rest | state: :skipped, ended: gettext("Skipped, {$why}", why: why)}

  defp reach(nil, _step, _run), do: nil

  defp reach(rows, step, run) do
    newest = List.last(rows)
    round = rows |> Enum.map(& &1.visit) |> Enum.max()
    at = RunPage.at(newest, step, run)
    {state, ended} = newest |> RunPage.answer() |> drawn(StepWords.state(at))

    %{
      at: at,
      state: state,
      ended: ended,
      round: if(round > 1, do: round),
      try: if(newest.attempt > 1, do: newest.attempt),
      branches: if(newest.branches_total > 0, do: RunPage.gate_counts(newest))
    }
  end

  # The state and the words of a step by how it ended: short of well, on a person's no, or neither.
  defp drawn(%{tone: :warn, label: label}, _state), do: {:warned, label}
  defp drawn(%{tone: :bad, label: label}, _state), do: {:stopped, label}
  defp drawn(%{tone: :info, label: label}, :done), do: {:stopped, label}
  defp drawn(_went_well, state), do: {state, nil}

  defp rest(:draft), do: :untried
  defp rest(:paused), do: :paused
  defp rest(_state), do: :todo

  defp error_of(%{step_runs: step_runs}, id, field) when is_list(step_runs) do
    step_runs
    |> Enum.filter(&(&1.step_id == id and &1.state == :failed))
    |> List.last()
    |> case do
      nil -> nil
      step_run -> Map.get(step_run, field)
    end
  end

  defp error_of(_run, _id, _field), do: nil

  @doc "The design's kind of a step type (`MishkaAutomationWeb.Design.step_kinds/0`), `:auto` when it is not installed."
  @spec step_kind(String.t() | nil) :: atom()
  def step_kind(type) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> MishkaAutomation.Plugins.values(module).kind
      :error -> :auto
    end
  end

  @doc """
  "Knowledge it reads" (#241): the memories the workflow's Search Knowledge steps, and its steps
  that add notes before they ask, read, for `actor`, each `%{label:, href:}` linking to Knowledge filtered to it: the ones the workflow names
  (`MishkaAutomation.Workflow.Definition.Knowledge`), else every one a run of it may read (the
  site's and its own project's, never a notebook, `MishkaAutomation.Knowledge.RunReaders`), the ones `actor` may read
  among them, at most twenty. `[]` with neither step, with no query.
  """
  @spec knowledge_reads(Workflow.t(), map()) :: [%{label: String.t(), href: String.t()}]
  def knowledge_reads(workflow, actor) do
    case Enum.any?(steps(workflow), &reads_knowledge?/1) do
      false ->
        []

      true ->
        workflow |> knowledge() |> Map.get("reads") |> List.wrap() |> memories(workflow, actor)
    end
  end

  defp reads_knowledge?(%{"type" => "knowledge.search"}), do: true
  defp reads_knowledge?(%{"settings" => %{"notes" => %{"on" => true}}}), do: true
  defp reads_knowledge?(_step), do: false

  @doc """
  The models the AI steps of `lane` (`lane/1`) ask on `site_id`, each once as `%{label:, href:}`
  linking to Models and providers: the model a step names, or its job's, and the job's own name while
  the site gave it no model. `[]` with no AI step, with no query; else at most two (the jobs, the
  models).
  """
  @spec ai_models([map()], String.t()) :: [%{label: String.t(), href: String.t()}]
  def ai_models(lane, site_id) do
    named =
      for %{ai: %{} = settings} <- lane,
          asked <- [settings | List.wrap(settings["candidates"])],
          not is_map_key(asked, "candidates"),
          do: named(asked)

    jobs = for({:job, job} <- named, uniq: true, do: job) |> job_models(site_id)
    ids = Enum.map(named, &row_id(&1, jobs))
    names = ids |> Enum.filter(&is_binary/1) |> Enum.uniq() |> model_names(site_id)

    named
    |> Enum.zip_with(ids, fn asked, id -> names[id] || fallback_name(asked) end)
    |> Enum.uniq()
    |> Enum.map(&%{label: &1, href: Routes.settings_path("models")})
  end

  defp named(%{"model_id" => id}) when is_binary(id) and id != "", do: {:model, id}
  defp named(%{"job" => job}) when is_binary(job) and job != "", do: {:job, job}
  defp named(_settings), do: {:job, "default"}

  defp row_id({:model, id}, _jobs), do: id
  defp row_id({:job, job}, jobs), do: jobs[job]

  defp job_models([], _site_id), do: %{}

  defp job_models(jobs, site_id) do
    MishkaAutomation.ModelJob
    |> Ash.Query.filter(job in ^jobs)
    |> Ash.Query.select([:job, :model_id])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Map.new(&{&1.job, &1.model_id})
  end

  defp model_names([], _site_id), do: %{}

  defp model_names(ids, site_id) do
    MishkaAutomation.Model
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :name])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Map.new(&{&1.id, &1.name})
  end

  defp fallback_name({:model, _gone}), do: gettext("a model that is gone")

  defp fallback_name({:job, job}) do
    case MishkaAutomation.Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> gettext("{$job} (no model yet)", job: module.info().label)
      :error -> job
    end
  end

  defp knowledge(%{live_version: %{definition: %{"knowledge" => %{} = knowledge}}}), do: knowledge
  defp knowledge(%{live_version: %{definition: %{}}}), do: %{}
  defp knowledge(%{draft: %{}} = workflow), do: Readable.of(workflow)["knowledge"] || %{}
  defp knowledge(_workflow), do: %{}

  defp memories(reads, %{site_id: site_id, project_id: project_id}, actor) do
    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.filter(kind != :personal and (is_nil(project_id) or project_id == ^project_id))
    |> then(fn query ->
      if reads == [], do: query, else: Ash.Query.filter(query, id in ^reads)
    end)
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(20)
    |> Ash.read(actor: actor, tenant: site_id, page: false)
    |> case do
      {:ok, rows} ->
        Enum.map(rows, &%{label: to_string(&1.name), href: Routes.knowledge_path(mem: &1.id)})

      {:error, _not_allowed} ->
        []
    end
  end

  @doc """
  The names of the people the draft names to answer its cards, for the whole workflow and in its steps
  (`MishkaAutomation.Workflow.Answerers.all/1`), at most five, for `actor`, each as `%{id:, name:}` with
  the name `MishkaAutomation.People` says; `[]` when it names nobody. One query, none when nobody
  is named.
  """
  @spec answerers(Workflow.t(), map()) :: [%{id: String.t(), name: String.t()}]
  def answerers(workflow, actor) do
    asked = workflow |> Readable.of() |> Answerers.all()
    %{asked: asked} |> Named.named_ids() |> Enum.take(5) |> names(actor)
  end

  # Each person once, in the order the steps name them; an account that is gone is left out.
  defp names(ids, actor) do
    people = MishkaAutomation.People.by_id(ids, actor)
    for id <- ids, person = people[id], do: person
  end

  @doc "What a step of `type` does, in its step type's own sentence."
  @spec step_summary(String.t() | nil) :: String.t()
  def step_summary(type) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info().summary
      :error -> gettext("This step type is not installed any more.")
    end
  end

  @doc """
  The words of a step of the lane (`lane/1`) where it stands (#56): how it ended when it did not go
  well, what it waits for (`MishkaAutomationWeb.Run.StepWords.long/1`), else its state's own.
  """
  @spec lane_word(map() | atom()) :: String.t()
  def lane_word(%{ended: ended}) when is_binary(ended), do: ended
  def lane_word(%{state: :wait, at: at}), do: StepWords.long(at) || lane_word(:run)
  def lane_word(%{state: state}), do: lane_word(state)
  def lane_word(:done), do: gettext("Done")
  def lane_word(:kept), do: gettext("Kept from before")
  def lane_word(:stopped), do: gettext("Stopped here")
  def lane_word(:run), do: gettext("Running now")
  def lane_word(:fail), do: gettext("Failed here")
  def lane_word(:skipped), do: gettext("Skipped")
  def lane_word(:untried), do: gettext("Not tried yet")
  def lane_word(:paused), do: gettext("Paused")
  def lane_word(_todo), do: gettext("Not reached")

  @doc ~s(The version chip: "v14 live", "v14" of an archived workflow, which starts nothing, or "never published".)
  @spec version_chip(Workflow.t()) :: String.t()
  def version_chip(%{state: :archived, live_version: %{number: number}}),
    do: gettext("v{$n}", n: number)

  def version_chip(%{live_version: %{number: number}}), do: gettext("v{$n} live", n: number)
  def version_chip(_workflow), do: gettext("never published")

  @doc ~s(The words of the publish button: "Publish version 1", or "Publish v15" after a live one.)
  @spec publish_label(Workflow.t()) :: String.t()
  def publish_label(%{live_version: %{number: _number}} = workflow),
    do: gettext("Publish v{$n}", n: next_version(workflow))

  def publish_label(_workflow), do: gettext("Publish version 1")

  @doc "The number the draft gets when it is published (`MishkaAutomation.Learning.Share.next/1`)."
  @spec next_version(Workflow.t()) :: pos_integer()
  def next_version(workflow), do: Share.next(workflow)

  @doc ~s(Where a version stands that was never live: "On 5% of runs", or "Never live" once it has no share.)
  @spec share_word(pos_integer() | nil) :: String.t()
  def share_word(nil), do: gettext("Never live")
  def share_word(share), do: gettext("On {$share}% of runs", share: share)

  @doc "The open card the newest run waits on, or nil."
  @spec card(%{:latest_run => map() | nil, optional(atom()) => term()}) :: Wait.t() | nil
  def card(%{latest_run: %{waits: [_one | _more] = waits}}),
    do: Enum.find(waits, &(&1.kind == :decision))

  def card(_workflow), do: nil

  @doc """
  The design's entry of the state of `workflow`, for its page's pill: a workflow whose runs all wait
  their turn (`going_count` is 0) says so, as nothing of it runs.
  """
  @spec look(Workflow.t()) :: Design.entry()
  def look(workflow), do: Needs.look(workflow) || state_look(workflow)

  defp state_look(%{shown_state: :running, going_count: 0, latest_run: %{state: :held}}),
    do: Design.run_state(:held)

  defp state_look(%{shown_state: :archived}), do: Design.workflow_state(:archived)
  defp state_look(workflow), do: WorkflowParts.state(workflow)

  defp refused_words(:skip, workflow),
    do:
      {gettext("Skipping runs: the connection \"{$name}\" is refused.",
         name: workflow.skipping_name
       ),
       gettext(
         "Test it or save a new secret. Until then each start of its triggers is kept as a skipped run, since {$when}.",
         when: Words.clock_of(workflow.skipping_since, workflow.site_id)
       )}

  defp refused_words(:wait, workflow),
    do:
      {gettext("New starts will wait: the connection \"{$name}\" is refused.",
         name: workflow.skipping_name
       ),
       gettext(
         "Test it or save a new secret. Until then the starts of its triggers wait and nothing of them runs, since {$when}.",
         when: Words.clock_of(workflow.skipping_since, workflow.site_id)
       )}

  @doc "What the banner of the workflow's state says (#56), as a map the page draws."
  @spec banner(Workflow.t(), map()) :: map()
  def banner(%{state: :active, unreadable_since: %DateTime{}} = workflow, _viewer),
    do: Map.put(Unreadable.said(workflow), :kind, :unreadable)

  # Once a start waits, the banner of what is missing tells the rest (`needs/1`).
  def banner(
        %{state: :active, skipping_connection_id: id, while_refused: does, waits_for: waits_for} =
          workflow,
        _viewer
      )
      when is_binary(id) and (does == :skip or waits_for == []) do
    {title, text} = refused_words(does, workflow)

    %{
      kind: :skipping,
      title: title,
      text: text,
      connection: loaded(workflow.skipping_connection)
    }
  end

  def banner(%{shown_state: :failing, latest_run: run} = workflow, _viewer) do
    failed = failed_step(lane(workflow), run)
    step = failed && failed.name
    call = failing_connection(workflow)

    %{
      kind: :failing,
      title:
        gettext("Failing: stopped at \"{$step}\" · {$when}",
          step: step || run.current_step_name || gettext("a step"),
          when: Words.clock_of(run.finished_at || run.updated_at, workflow.site_id)
        ),
      text: failing_text(call, workflow.site_id),
      error: error_line(step, Errors.readable(run.error)),
      detail: detail(failed),
      connection: call && call.connection,
      run: run
    }
  end

  def banner(%{shown_state: :waiting} = workflow, _viewer) do
    card = loaded(workflow.asking_card)
    run = if card, do: card.run, else: workflow.latest_run
    step = asking_step(card) || run.current_step_name || gettext("a step")

    %{
      kind: :waiting,
      title: gettext("A run waits for a person at \"{$step}\"", step: step),
      text: card_text(card, step),
      until: card && card.until,
      card: card,
      run: run
    }
  end

  # What its newest run waits for has a banner of its own (`needs/1`).
  def banner(%{shown_state: :running, latest_run: %{shown_state: :needs}}, _viewer),
    do: %{kind: :none}

  # Its newest run has not begun: it says what it waits for, not the step of a run that stands still.
  def banner(
        %{shown_state: :running, latest_run: %{shown_state: :held} = run} = workflow,
        _viewer
      ) do
    %{
      kind: :held,
      title: held_title(run),
      text: RunParts.held_text(%{run | workflow: workflow}),
      run: run
    }
  end

  def banner(%{shown_state: :running, latest_run: run}, _viewer) do
    total = max(run.steps_total, 1)
    at = min(run.steps_done + 1, total)

    %{
      kind: :running,
      title:
        gettext("Run {$number} is at step {$at} of {$total}: {$step}",
          number: Words.number(run),
          at: at,
          total: total,
          step: run.current_step_name || gettext("starting")
        ),
      percent: round((at - 1) / total * 100),
      run: run
    }
  end

  def banner(%{shown_state: :healthy, latest_run: run} = workflow, _viewer) do
    missing? = is_binary(workflow.needs_text)

    %{
      kind: healthy_kind(run, missing? or WorkflowParts.never_ran?(workflow)),
      title: healthy_title(run, missing? or WorkflowParts.never_ran?(workflow)),
      text: Enum.join(stopped_why(run) ++ [counted(workflow)], " ")
    }
  end

  def banner(%{shown_state: :paused} = workflow, viewer) do
    mine? = viewer && workflow.paused_by_id == viewer.id

    %{
      kind: :paused,
      title: WorkflowParts.latest_line(workflow, viewer),
      text:
        reason_said(workflow.paused_reason, mine?) <>
          " " <>
          gettext(
            "Nothing starts until it is turned on again. Its triggers and its version stay as they are."
          )
    }
  end

  def banner(%{shown_state: :archived} = workflow, viewer) do
    %{
      kind: :archived,
      title:
        gettext("Archived by {$who} {$when}",
          who: WorkflowParts.archived_by(workflow, viewer),
          when: WorkflowParts.ago(workflow.archived_at)
        ),
      text:
        Enum.join(
          [
            reason_said(workflow.archived_reason, false),
            WorkflowParts.latest_line(workflow, viewer)
          ] ++
            runs_kept(workflow),
          " "
        )
    }
  end

  def banner(%{shown_state: :draft} = workflow, _viewer) do
    kept = advice(workflow) ++ (workflow.to_do || [])
    done = Enum.count(kept, & &1.done)

    %{
      kind: :draft,
      title: gettext("A draft: nothing runs yet"),
      text:
        if(done == length(kept),
          do: gettext("Everything is ready. Publish it to make it live."),
          else: gettext("Finish the list, then publish it. A draft costs nothing.")
        ),
      count: gettext("{$done} of {$total} done", done: done, total: length(kept)),
      items: kept
    }
  end

  def banner(_workflow, _viewer), do: %{kind: :none}

  defp held_title(%{held_for: :guard} = run),
    do: gettext("Run {$number} waits at a limit on words from outside", number: Words.number(run))

  defp held_title(run), do: gettext("Run {$number} waits its turn", number: Words.number(run))

  @doc """
  The lines of a draft's list that never stop a publish: its eval cases, a check on each AI step and a
  monthly budget. None for a workflow with no AI step.
  """
  @spec advice(map()) :: [map()]
  def advice(workflow),
    do:
      Proof.to_do(workflow.__metadata__[:evals]) ++
        StepChecks.item(workflow) ++ budget_item(workflow)

  # A draft with an AI step is asked for a budget of its own. It never stops a publish: the site's
  # and the project's budgets count its calls too.
  defp budget_item(%{__metadata__: %{budget?: done?}} = workflow),
    do: [
      %{
        key: "budget",
        label: gettext("Give it a monthly budget"),
        done: done?,
        action: "go",
        href: Routes.workflow_path(workflow.id, "trust"),
        verb: gettext("Set it")
      }
    ]

  defp budget_item(_workflow), do: []

  defp loaded(%MishkaAutomation.Connection{} = connection), do: connection
  defp loaded(%Wait{} = card), do: card
  defp loaded(_not_loaded), do: nil

  @detail_lines 12

  # What the failed step wrote, for the dark box under the failing banner: its output as indented
  # JSON, else its own error, at most `@detail_lines` lines.
  # The step the run failed at, as the Workflows list names it: the run's own step, else the
  # first step of the lane that failed.
  defp failed_step(lane, %{current_step_id: id}) when is_binary(id),
    do: Enum.find(lane, &(&1.id == id)) || failed_step(lane, nil)

  defp failed_step(lane, _run), do: Enum.find(lane, &(&1.state == :fail))

  defp detail(%{output: output, error: error}) do
    case RunParts.json(output) || Errors.readable(error) do
      nil -> nil
      text -> text |> String.split("\n") |> Enum.take(@detail_lines) |> Enum.join("\n")
    end
  end

  defp detail(_none), do: nil

  defp failing_connection(%{connection_calls: [%{connection: %{name: _name}} = call | _rest]}),
    do: call

  defp failing_connection(_workflow), do: nil

  # The design's "The connection "Warehouse API" answers 401 since 12:45": the connection the
  # failed run's step could not use, else the plain sentence.
  defp failing_text(nil, _site_id),
    do: gettext("The latest run failed. Open it to see what the step read and what went wrong.")

  defp failing_text(%{connection: connection} = call, site_id) do
    name = to_string(connection.name)
    at = Words.clock_of(call.at, site_id)

    said =
      case call do
        %{outcome: :refused, status: status} ->
          gettext(
            "The connection \"{$name}\" was refused with {$status} at {$at}. Its key or token may have ended.",
            name: name,
            status: status,
            at: at
          )

        %{status: status} when is_integer(status) ->
          gettext("The connection \"{$name}\" answered {$status} at {$at}.",
            name: name,
            status: status,
            at: at
          )

        _unreached ->
          gettext("The connection \"{$name}\" could not be reached at {$at}.", name: name, at: at)
      end

    said <> " " <> gettext("Open the connection to check it, then run it again.")
  end

  defp error_line(nil, nil), do: nil
  defp error_line(nil, error), do: error
  defp error_line(step, nil), do: gettext("{$step}: The step reported an error", step: step)

  # A run's own error begins with the step it stopped at ("Fetch failed: no answer").
  defp error_line(step, error),
    do: if(String.starts_with?(error, step), do: error, else: "#{step}: #{error}")

  # The step a card asks for: inside a group the run itself stands at the group's end.
  defp asking_step(%{decision: %{"step_name" => name}}) when is_binary(name) and name != "",
    do: name

  defp asking_step(_card), do: nil

  defp card_text(%{decision: %{"level_gate" => true, "why" => why} = decision}, step)
       when is_binary(why) do
    case decision["handed"] do
      nil -> gate_text(decision)
      _its_own_words -> asked_text(decision, step)
    end
  end

  defp card_text(%{decision: %{"prompt" => prompt} = decision}, step) when is_binary(prompt),
    do: asked_text(decision, step)

  defp card_text(_card, _step), do: gettext("A card is open.")

  # A card the level opened asks nothing of its own: why it waits is all there is to say.
  defp gate_text(%{"why" => why} = decision) do
    [why, MishkaAutomationWeb.Decisions.Parts.risk(decision)]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  defp asked_text(%{"prompt" => prompt} = decision, step) do
    asked = sentence(prompt) <> " " <> asked_by(decision, step)

    case MishkaAutomationWeb.Decisions.Parts.risk(decision) || decision["why"] do
      context when is_binary(context) and context != "" -> asked <> " " <> context
      _none -> asked
    end
  end

  # Who asked: the person a card names (a level card is asked for by someone), else its step.
  defp asked_by(%{"asked_by" => who}, _step) when is_binary(who) and who != "",
    do: gettext("Asked by {$who}.", who: who)

  defp asked_by(decision, step),
    do: gettext("Asked by the step \"{$step}\".", step: decision["step_name"] || step)

  # A card's title as a sentence: its own end mark, or a full stop.
  defp sentence(text) do
    text = String.trim(text)
    if String.ends_with?(text, [".", "?", "!"]), do: text, else: text <> "."
  end

  # Its runs today, and the share of every live run that finished which finished well.
  defp counted(%{well_share: nil} = workflow),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} run today · none finished yet}}\n* {{{$count} runs today · none finished yet}}",
        count: workflow.runs_today || 0
      )

  defp counted(workflow),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} run today · {$share} of its finished runs went well}}\n* {{{$count} runs today · {$share} of its finished runs went well}}",
        share: WorkflowParts.well(workflow),
        count: workflow.runs_today || 0
      )

  # A run a person stopped, by saying no to its card or by pressing Stop, is neither well nor failed.
  # While something is missing, the banner over this one says what waits, so this one only tells of
  # the last run and never says "Healthy" under it; nor does it of a workflow that never ran.
  defp healthy_kind(%{shown_state: state}, _plain?) when state in [:warned, :stopped], do: state
  defp healthy_kind(_run, true), do: :last_run
  defp healthy_kind(_run, false), do: :healthy

  defp healthy_title(run, true), do: last_run_title(run)
  defp healthy_title(run, false), do: gettext("Healthy.") <> " " <> last_run_title(run)

  defp stopped_why(%{shown_state: :stopped, error: why}) when is_binary(why),
    do: [gettext("Why: {$reason}", reason: sentence(why))]

  defp stopped_why(_run), do: []

  defp last_run_title(%{shown_state: :stopped} = run),
    do:
      gettext("Run {$number} was stopped {$when}.",
        number: Words.number(run),
        when: WorkflowParts.ago(run.finished_at || run.updated_at)
      )

  defp last_run_title(nil), do: gettext("Published, it waits for its first run.")

  defp last_run_title(%{shown_state: :warned} = run),
    do:
      gettext("Run {$number} finished with a warning {$when}.",
        number: Words.number(run),
        when: WorkflowParts.ago(run.finished_at || run.updated_at)
      )

  defp last_run_title(run),
    do:
      gettext("Run {$number} finished {$when}.",
        number: Words.number(run),
        when: WorkflowParts.ago(run.finished_at || run.updated_at)
      )

  defp runs_kept(%{run_count: count}) when is_integer(count) and count > 0,
    do: [gettext("Its runs are kept.")]

  defp runs_kept(_never_ran), do: []

  defp reason_said(reason, true) when reason in [nil, ""], do: gettext("You paused it.")
  defp reason_said(reason, _mine?) when reason in [nil, ""], do: gettext("No reason was given.")
  defp reason_said(reason, _mine?), do: sentence(reason)

  ## The evidence for the next level

  @doc """
  The evidence for its next level (#56, the Trust tab), `%{text:, tone:, ask?:, checks:}`: what
  its runs at this level show against the rule (`MishkaAutomation.Workflow.Trust`), in `tone`
  `:ok`, `:mute`, `:warn` or `:bad`, and whether it may ask to go up now. When the rule is what
  holds it back, `text` is one short line and `checks` says each part of the rule, met or not,
  with what is missing (`checks/2`): a streak broken names the run that broke it. `workflow`
  carries `evidence`, `shown_state` and `open_request_id` (`read/2` loads them).
  """
  @spec evidence(map()) :: %{
          text: String.t(),
          tone: :ok | :mute | :warn | :bad,
          ask?: boolean(),
          checks: [%{met?: boolean(), text: String.t()}]
        }
  def evidence(workflow) do
    numbers = Trust.numbers(workflow.evidence)

    case Trust.may_ask(workflow) do
      :ok ->
        %{text: ready(workflow, numbers), tone: :ok, ask?: true, checks: []}

      {:error, why} when why in [:runs, :spread, :in_a_row, :failed, :failing] ->
        %{
          text: held(why, workflow),
          tone: tone(why),
          ask?: false,
          checks: checks(workflow, numbers)
        }

      {:error, why} ->
        %{text: not_ready(why, workflow, numbers), tone: tone(why), ask?: false, checks: []}
    end
  end

  @doc """
  Why it may not ask to go up, in one text: the evidence's line and each part of the rule still
  missing; `nil` when it may ask. The disabled "Ask to go up" shows it on hover, and its toast
  says it.
  """
  @spec why_not(map()) :: String.t() | nil
  def why_not(%{ask?: true}), do: nil

  def why_not(%{text: text, checks: checks}) do
    missing = for %{met?: false, text: line} <- checks, do: line
    Enum.join([text | missing], " ")
  end

  defp tone(why) when why in [:failing, :failed], do: :bad
  defp tone(why) when why in [:top, :asked], do: :ok
  defp tone(why) when why in [:runs, :spread, :in_a_row], do: :warn
  defp tone(_why), do: :mute

  defp held(:failing, %{open_request_id: id}) when is_binary(id),
    do:
      gettext(
        "Its latest run failed. Its request to go up stays open, but its rule is not met now: fix it, then run it again."
      )

  defp held(:failing, _workflow),
    do: gettext("It can't ask to go up while its latest run failed. Fix it, then run it again.")

  defp held(_why, workflow),
    do: gettext("It can't ask for level {$next} yet.", next: workflow.level + 1)

  @doc """
  Each part of the rule for the next level, `%{met?:, text:}`: the runs at this level, the days
  they spread over (when the site asks for more than one), the runs in a row that finished well,
  and no failed run in the last days; an unmet one says what is missing.
  """
  @spec checks(map(), map()) :: [%{met?: boolean(), text: String.t()}]
  def checks(workflow, numbers) do
    rule = Trust.rule_of(workflow)

    [runs_check(numbers, rule)] ++
      spread_check(numbers, rule) ++ [row_check(numbers, rule), failed_check(numbers, rule)]
  end

  defp spread_check(_numbers, %{spread_days: need}) when need <= 1, do: []

  defp spread_check(%{days: days}, %{spread_days: need}) when days >= need,
    do: [%{met?: true, text: gettext("Its runs spread over {$days} days.", days: days)}]

  defp spread_check(%{days: days}, %{spread_days: need}),
    do: [
      %{
        met?: false,
        text:
          gettext("Its runs spread over {$days} (needs {$need}): it needs runs on more days.",
            days:
              gettext(
                ".input {$count :number}\n.match $count\none {{1 day}}\n* {{{$count} days}}",
                count: days
              ),
            need: need
          )
      }
    ]

  defp runs_check(%{runs: runs}, %{runs: need}) when runs >= need,
    do: %{
      met?: true,
      text: gettext("{$runs} runs at this level (needs {$need}).", runs: runs, need: need)
    }

  defp runs_check(%{runs: runs}, %{runs: need}),
    do: %{
      met?: false,
      text:
        gettext(
          "{$runs} at this level (needs {$need}): {$left} more to go. Sandbox runs and runs still going do not count.",
          runs:
            gettext(".input {$count :number}\n.match $count\none {{1 run}}\n* {{{$count} runs}}",
              count: runs
            ),
          need: need,
          left: need - runs
        )
    }

  defp row_check(%{clean: clean}, %{in_a_row: need}) when clean >= need,
    do: %{
      met?: true,
      text: gettext("The last {$clean} runs in a row finished well.", clean: clean)
    }

  defp row_check(%{clean: clean} = numbers, %{in_a_row: need}) do
    %{
      met?: false,
      text:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 run in a row finished well (needs {$need}).}}\n* {{{$count} runs in a row finished well (needs {$need}).}}",
          need: need,
          count: clean
        ) <>
          " " <> broken(numbers)
    }
  end

  defp broken(%{bad_number: number, bad_state: state, bad_at: at}) when is_integer(number) do
    gettext("Run \#{$number} {$ended} {$ago}, so the count starts again after it.",
      number: Localized.number(number),
      ended: ended(state),
      ago: ago(at)
    )
  end

  defp broken(_numbers), do: gettext("More runs need to finish well.")

  defp ended("failed"), do: gettext("failed")
  defp ended("warned"), do: gettext("finished with a warning")
  defp ended(_cancelled), do: gettext("was stopped")

  defp ago(at) when is_binary(at) do
    case NaiveDateTime.from_iso8601(at) do
      {:ok, naive} -> WorkflowParts.ago(DateTime.from_naive!(naive, "Etc/UTC"))
      _not_a_time -> ""
    end
  end

  defp ago(_at), do: ""

  defp failed_check(%{failed_week: 0}, %{days: days}),
    do: %{
      met?: true,
      text: gettext("No run failed in the last {$days} days.", days: days)
    }

  defp failed_check(%{failed_week: failed}, %{days: days}),
    do: %{
      met?: false,
      text:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 run failed in the last {$days} days. It waits until {$days} days pass with none.}}\n* {{{$count} runs failed in the last {$days} days. It waits until {$days} days pass with none.}}",
          days: days,
          count: failed
        )
    }

  defp ready(%{level: level, site_id: site_id}, numbers),
    do:
      gettext(
        "Ready to ask for level {$next}: {$runs} runs at this level, the last {$clean} in a row good, and no run failed in the last {$days} days.",
        next: level + 1,
        runs: numbers.runs,
        clean: numbers.clean,
        days: Trust.rule(site_id).days
      )

  defp not_ready(:top, %{level_until: %DateTime{} = until, site_id: site_id}, _numbers),
    do:
      gettext(
        "It stands on the highest level. Its raise ends on {$day}, then it drops one level by itself.",
        day: When.text(until, site_id)
      )

  defp not_ready(:top, _workflow, _numbers),
    do: gettext("It stands on the highest level. It reports after each run.")

  defp not_ready(:asked, _workflow, _numbers),
    do:
      gettext("It asked to go up. The request waits for an answer of a person who may raise it.")

  defp not_ready(why, workflow, _numbers) when why in [:draft, :paused, :archived],
    do: AskLevel.refusal(why, workflow)
end
