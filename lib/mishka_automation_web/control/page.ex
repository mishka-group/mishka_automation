# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Page do
  @moduledoc """
  What the Control room (board "Control room: the live map and the trace explorer") reads. Every
  read is the person's own, through the reads the pages it links to use, so each number is the one
  its page shows: a site admin reads their site, a master the site picked, or every site on All
  sites.

  ## Queries

  `read/2`, the vital signs and the map, reads in ten queries whatever the number of workflows
  and runs:

    * the runs (`MishkaAutomation.Run.List.run_counts/3`, the Runs page's tiles): one aggregate.
    * the runs of the last two minutes (`pulse/2`): one aggregate read, the runs started and the
      runs in flight in each of twelve spans of ten seconds, those started in the last minute, and
      the runs going now and held for a free place.
    * the cards (`cards/2`): the reader's deck as the Overview counts it
      (`MishkaAutomation.Run.List.cards/3`), and one aggregate read of the site's cards: those
      waiting, asked, answered and expired today, and those asked in each span of ten seconds.
    * the workflows (`workflows/1`): every one that is not archived, its name, level, state, how
      it starts, its project and its owner, two queries.
    * the connections (`connections/1`): one aggregate read of their health; nil when the reader
      may not read them.
    * the requests to go up a level: one count, as Trust and budgets lists them.
    * the step types the site may use (`MishkaAutomation.StepType.usable/1`): one query.
    * the people of the projects: one count.

  `log/3` reads one page of the log, newest first, in one query (the lines and what each names of
  its run and workflow, `MishkaAutomation.Resources.Fragments.RunEventLog`), `log_counts/3` every
  count of its controls in one aggregate, and `bars/3` the last two minutes' lines in one query.
  `trace/2` reads one run as One run's page does (`MishkaAutomationWeb.Run.Page.read/2`), its
  waits and the calls of its connections, two more.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ConnectionCall, ProjectMember, Run, RunEvent, Scope, Wait, Workflow}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Run.Log
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Runtime.States.SiteState

  @spans 12
  @span 10
  @bars 60
  @bar 2
  @page 40

  @doc "How many lines a page of the log reads, and \"Show 40 more\" adds."
  @spec page_size() :: pos_integer()
  def page_size, do: @page

  @doc """
  The vital signs and the map for `user` at `now`: `%{runs:, pulse:, cards:, workflows:,
  connections:, asks:, step_types:, people:}`. See the moduledoc for its queries.
  """
  @spec read(map(), DateTime.t()) :: map()
  def read(user, now \\ DateTime.utc_now()) do
    %{
      runs: RunList.run_counts(user, "today"),
      pulse: pulse(user, now),
      cards: cards(user, now),
      workflows: workflows(user),
      connections: connections(user),
      asks: asks(user),
      step_types: length(MishkaAutomation.StepType.usable(user.site_id)),
      people: people(user)
    }
  end

  ## The runs of the last two minutes

  @doc """
  The runs `user` reads around `now`: `:started` and `:flight`, twelve counts each (the runs that
  started in each span of ten seconds of the last two minutes, the oldest first, and the runs in
  flight at the end of each span), `:last_minute` (started in the last 60 seconds), `:busy` (queued
  or running, sandbox runs aside, as the site's runs-at-once limit counts them), `:held` (waiting
  for a free place), and `:at_once`, the site's limit (nil on All sites). One aggregate read.
  """
  @spec pulse(map(), DateTime.t()) :: map()
  def pulse(user, now \\ DateTime.utc_now()) do
    from = DateTime.add(now, -@spans * @span, :second)
    ends = for index <- 1..@spans, do: DateTime.add(from, index * @span, :second)

    started =
      for {to, index} <- Enum.with_index(ends) do
        start = DateTime.add(to, -@span, :second)

        {:"started_#{index}", :count,
         query: Ash.Query.filter(Run, inserted_at >= ^start and inserted_at < ^to)}
      end

    flight =
      for {to, index} <- Enum.with_index(ends) do
        {:"flight_#{index}", :count,
         query:
           Ash.Query.filter(
             Run,
             inserted_at < ^to and state != :held and
               (is_nil(finished_at) or finished_at > ^to) and
               (state in [:queued, :running, :waiting] or not is_nil(finished_at))
           )}
      end

    minute = DateTime.add(now, -60, :second)

    aggregates =
      started ++
        flight ++
        [
          {:last_minute, :count, query: Ash.Query.filter(Run, inserted_at >= ^minute)},
          {:busy, :count,
           query: Ash.Query.filter(Run, sandbox == false and state in [:queued, :running])},
          {:held, :count, query: Ash.Query.filter(Run, state == :held)}
        ]

    counts =
      Run
      |> Ash.Query.for_read(RunList.read(user, :list), %{}, reader(user))
      |> Ash.Query.unset([:sort, :load])
      |> Ash.aggregate(aggregates, reader(user))
      |> counted()

    %{
      started: for(index <- 0..(@spans - 1), do: Map.get(counts, :"started_#{index}") || 0),
      flight: for(index <- 0..(@spans - 1), do: Map.get(counts, :"flight_#{index}") || 0),
      last_minute: Map.get(counts, :last_minute) || 0,
      busy: Map.get(counts, :busy) || 0,
      held: Map.get(counts, :held) || 0,
      at_once: at_once(user.site_id)
    }
  end

  defp at_once(site_id) when is_binary(site_id),
    do: MishkaAutomation.Settings.Defaults.at_once(site_id)

  defp at_once(_every_site), do: nil

  ## The cards

  @doc """
  The cards `user` reads at `now`: `:deck` (the reader's deck: how many wait for them and the
  soonest end, `MishkaAutomation.Run.List.cards/3` as the Overview reads it), and of every card of
  the site: `:waiting`, `:asked`, `:answered` and `:expired` today, and `:asks`, the cards asked
  in each span of ten seconds of the last two minutes. Two aggregate reads.
  """
  @spec cards(map(), DateTime.t()) :: map()
  def cards(user, now \\ DateTime.utc_now()) do
    deck = RunList.cards(user, nil, :deck_waiting)
    today = RunList.since("today", now, RunList.zone(user.site_id))
    from = DateTime.add(now, -@spans * @span, :second)
    decision = Ash.Query.filter(Wait, kind == :decision)

    asks =
      for index <- 0..(@spans - 1) do
        start = DateTime.add(from, index * @span, :second)
        to = DateTime.add(start, @span, :second)

        {:"asks_#{index}", :count,
         query: Ash.Query.filter(decision, inserted_at >= ^start and inserted_at < ^to)}
      end

    aggregates =
      asks ++
        [
          {:waiting, :count, query: Ash.Query.filter(decision, state == :open)},
          {:asked, :count, query: Ash.Query.filter(decision, inserted_at >= ^today)},
          {:answered, :count,
           query: Ash.Query.filter(decision, state == :answered and answered_at >= ^today)},
          {:expired, :count,
           query: Ash.Query.filter(decision, state == :expired and until >= ^today)}
        ]

    counts =
      Wait
      |> Ash.Query.for_read(:cards, %{}, reader(user))
      |> Ash.Query.unset([:sort])
      |> Ash.aggregate(aggregates, reader(user))
      |> counted()

    %{
      deck: deck,
      waiting: Map.get(counts, :waiting) || 0,
      asked: Map.get(counts, :asked) || 0,
      answered: Map.get(counts, :answered) || 0,
      expired: Map.get(counts, :expired) || 0,
      asks: for(index <- 0..(@spans - 1), do: Map.get(counts, :"asks_#{index}") || 0)
    }
  end

  ## The workflows

  @doc """
  Every workflow `user` reads that is not archived, in the Workflows list's order (failing,
  waiting, running, then the newest), each as `%{id:, name:, level:, state:, trigger:,
  project_id:, project:, owner_id:, site_id:, runs_today:, well_share:}`. Two queries.
  """
  @spec workflows(map()) :: [map()]
  def workflows(user) do
    opts = reader(user)

    Workflow
    |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, opts)
    |> Ash.Query.unset([:load, :sort])
    |> Ash.Query.filter(state != :archived)
    |> Ash.Query.select([:id, :name, :level, :project_id, :owner_id, :site_id, :state])
    |> Ash.Query.load([:shown_state, :trigger_kind, :runs_today, :well_share, project: [:name]])
    |> Ash.Query.sort(urgency: :asc, inserted_at: :desc, id: :asc)
    |> Ash.read(opts ++ [page: false])
    |> case do
      {:ok, workflows} -> Enum.map(workflows, &workflow/1)
      {:error, _error} -> []
    end
  end

  defp workflow(workflow) do
    %{
      id: workflow.id,
      name: workflow.name,
      level: workflow.level,
      state: workflow.shown_state,
      trigger: trigger(workflow.trigger_kind),
      project_id: workflow.project_id,
      project: (workflow.project && workflow.project.name) || gettext("No project"),
      owner_id: workflow.owner_id,
      site_id: workflow.site_id,
      runs_today: workflow.runs_today,
      well_share: workflow.well_share
    }
  end

  defp trigger(kind) do
    Enum.find(MishkaAutomationWeb.Design.trigger_kinds(), :manual, &(to_string(&1) == kind))
  end

  ## The connections, the requests and the people

  @doc """
  The health of the connections `user` reads: `%{total:, ok:, look:, paused:}` (`look` the ones
  that need a look, as Settings says it), or nil when they may not read them. One aggregate.
  """
  @spec connections(map()) :: map() | nil
  def connections(user) do
    look = MishkaAutomationWeb.Settings.ConnectionCells.look()

    aggregates = [
      {:total, :count},
      {:ok, :count, query: Ash.Query.filter(MishkaAutomation.Connection, health == :ok)},
      {:look, :count, query: Ash.Query.filter(MishkaAutomation.Connection, health in ^look)},
      {:paused, :count, query: Ash.Query.filter(MishkaAutomation.Connection, health == :paused)}
    ]

    MishkaAutomation.Connection
    |> Ash.Query.for_read(Scope.action(user, :read), %{}, reader(user))
    |> Ash.Query.unset([:sort, :load])
    |> Ash.aggregate(aggregates, reader(user))
    |> case do
      {:ok, counts} -> Map.new(aggregates, &{elem(&1, 0), Map.get(counts, elem(&1, 0)) || 0})
      {:error, _forbidden} -> nil
    end
  end

  defp asks(user) do
    Wait
    |> Ash.Query.for_read(Scope.action(user, :level_requests), %{}, reader(user))
    |> Ash.Query.unset([:sort])
    |> Ash.count(reader(user))
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  defp people(user) do
    ProjectMember
    |> Ash.Query.for_read(Scope.action(user, :read), %{}, reader(user))
    |> Ash.aggregate([{:people, :count, field: :user_id, uniq?: true}], reader(user))
    |> case do
      {:ok, %{people: count}} -> count || 0
      {:error, _error} -> 0
    end
  end

  ## The log

  @doc """
  One page of the log for `user`, newest first: the lines `args` keeps
  (`MishkaAutomation.Run.Log.filter/2`), after the line `after` (a keyset) when given, `limit` of
  them (a page, 40, when not given), each with `log_loads/0` and `loads`. Answers
  `{lines, more?, keyset}`. One query.
  """
  @spec log(map(), map(), String.t() | nil, pos_integer(), list()) ::
          {[struct()], boolean(), String.t() | nil}
  def log(user, args, after_keyset \\ nil, limit \\ @page, loads \\ []) do
    page = Enum.reject([limit: limit, after: after_keyset], &is_nil(elem(&1, 1)))

    user
    |> log_query(args)
    |> Ash.Query.load(log_loads() ++ loads)
    |> Ash.read(reader(user) ++ [page: page])
    |> case do
      {:ok, %{results: lines, more?: more?}} -> {lines, more?, keyset(List.last(lines))}
      {:error, _error} -> {[], false, nil}
    end
  end

  @doc "The lines newer than `seq` that `args` keeps, newest first: what arrived live. One query."
  @spec newer(map(), map(), non_neg_integer()) :: [struct()]
  def newer(user, args, seq) do
    user
    |> log_query(args)
    |> Ash.Query.filter(seq > ^seq)
    |> Ash.Query.load(log_loads())
    |> Ash.Query.limit(@page)
    |> Ash.read(reader(user))
    |> case do
      {:ok, lines} -> lines
      {:error, _error} -> []
    end
  end

  @doc """
  The sites a master on All sites picks the log's lines of, by name: `{name, id}`, read from the
  core's cache of active sites (no query). The log's `site` filter
  (`MishkaAutomation.Resources.Fragments.RunEventLog`).
  """
  @spec site_options() :: [{String.t(), String.t()}]
  def site_options do
    SiteState.get_active_sites()
    |> Enum.map(&{&1.name, &1.id})
    |> Enum.sort_by(&elem(&1, 0))
  end

  @doc "What a row of the log loads beside the line itself."
  @spec log_loads() :: [atom()]
  def log_loads,
    do: [
      :level,
      :source,
      :by_person,
      :run_number,
      :workflow_id,
      :workflow_name,
      :started_by_kind,
      :step_id
    ]

  defp keyset(%{__metadata__: %{keyset: keyset}}), do: keyset
  defp keyset(_line), do: nil

  defp log_query(user, args) do
    action = if Scope.master?(user), do: :master_log, else: :log
    RunEvent |> Ash.Query.for_read(action, args, reader(user))
  end

  @doc """
  Every count the log's controls show for `user` and `args`, in one aggregate read: `:total` (the
  lines of the window, before every filter), `:levels` (for each level, the lines of it and up
  that the other filters keep, the segment's counts) and `:sources` (for each source, its lines
  that the other filters and the level keep, the chips' counts).
  """
  @spec log_counts(map(), map()) :: %{
          total: non_neg_integer(),
          levels: %{atom() => non_neg_integer()},
          sources: %{atom() => non_neg_integer()}
        }
  def log_counts(user, args) do
    window = Map.take(args, [:since, :site_id])
    base = Ash.Query.new(RunEvent)
    others = Map.drop(args, [:since, :level, :source])

    levels =
      for level <- Log.levels() do
        query = Log.filter(base, Map.merge(others, %{level: level, source: args[:source]}))
        {:"level_#{level}", :count, query: query}
      end

    sources =
      for source <- Log.sources() do
        query = Log.filter(base, Map.merge(others, %{level: args[:level], source: source}))
        {:"source_#{source}", :count, query: query}
      end

    counts =
      user
      |> log_query(window)
      |> Ash.Query.unset([:sort])
      |> Ash.aggregate([{:total, :count} | levels ++ sources], reader(user))
      |> counted()

    %{
      total: Map.get(counts, :total) || 0,
      levels: Map.new(Log.levels(), &{&1, Map.get(counts, :"level_#{&1}") || 0}),
      sources: Map.new(Log.sources(), &{&1, Map.get(counts, :"source_#{&1}") || 0})
    }
  end

  @doc """
  The bars over the log at `now`: the lines `args` keeps in each span of two seconds of the last
  two minutes, the oldest first, each `%{at:, info:, warn:, error:}` (debug lines count as info).
  One query of the lines' times and levels.
  """
  @spec bars(map(), map(), DateTime.t()) :: [map()]
  def bars(user, args, now \\ DateTime.utc_now()) do
    from = DateTime.add(now, -@bars * @bar, :second)

    lines =
      user
      |> log_query(Map.put(args, :since, from))
      |> Ash.Query.select([:seq, :at, :kind])
      |> Ash.Query.load([:level])
      |> Ash.Query.limit(5000)
      |> Ash.read(reader(user))
      |> case do
        {:ok, lines} -> lines
        {:error, _error} -> []
      end

    counts =
      Enum.frequencies_by(lines, fn line ->
        index = div(DateTime.diff(line.at, from, :millisecond), @bar * 1000)
        {min(max(index, 0), @bars - 1), bar_level(line.level)}
      end)

    for index <- 0..(@bars - 1) do
      %{
        at: DateTime.add(from, (index + 1) * @bar, :second),
        info: Map.get(counts, {index, :info}, 0),
        warn: Map.get(counts, {index, :warn}, 0),
        error: Map.get(counts, {index, :error}, 0)
      }
    end
  end

  defp bar_level(:debug), do: :info
  defp bar_level(level), do: level

  ## One run as a trace

  @doc """
  One run as a trace for `user`: `{:ok, %{run:, lane:, waits:, calls:}}`, the run as One run's
  page reads it, its lane (`MishkaAutomationWeb.Run.Page.lane/1`), every wait it opened (a card
  or a timer, open or ended) and the calls of its connections the reader may see; or
  `{:error, :not_found}`.
  """
  @spec trace(map(), String.t()) :: {:ok, map()} | {:error, :not_found}
  def trace(user, run_id) do
    with {:ok, run} <- RunPage.read(run_id, user) do
      opts = [actor: user, tenant: run.site_id]

      waits =
        Wait
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.Query.sort(inserted_at: :asc)
        |> Ash.read(opts)
        |> ok_list()

      calls =
        ConnectionCall
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.Query.sort(at: :asc)
        |> Ash.Query.limit(200)
        |> Ash.read(opts)
        |> ok_list()

      run = with_workflow_numbers(run, opts)

      {:ok, %{run: run, lane: RunPage.lane(run), waits: waits, calls: calls}}
    end
  end

  # The trace's "of about" and Project chips: the workflow's last 20 runs in numbers and its
  # project's name, two queries.
  defp with_workflow_numbers(run, opts) do
    case Ash.load(run, [workflow: [:recent, project: [:name]]], [lazy?: true] ++ opts) do
      {:ok, loaded} -> loaded
      {:error, _error} -> run
    end
  end

  defp ok_list({:ok, rows}), do: rows
  defp ok_list({:error, _error}), do: []

  defp counted({:ok, counts}), do: counts
  defp counted({:error, _error}), do: %{}

  defp reader(user), do: [actor: user, tenant: user.site_id]
end
