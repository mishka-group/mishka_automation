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

  `read/2`, the vital signs and the map, reads in at most sixteen queries whatever the number of workflows
  and runs:

    * the runs (`MishkaAutomation.Run.List.run_counts/3`, the Runs page's tiles): one aggregate.
    * the runs of the last two minutes (`pulse/2`): one aggregate read, the runs started and the
      runs in flight in each of twelve spans of ten seconds, those started in the last minute, and
      the runs going now and held for a free place.
    * the cards (`cards/2`): the reader's deck as the Overview counts it
      (`MishkaAutomation.Run.List.cards/3`), and one aggregate read of the site's cards: those
      waiting, asked, answered and expired today, and those asked in each span of ten seconds.
    * the workflows (`work/1`): their counts in one aggregate read, and the five projects the map
      draws, with their counts, the five most urgent workflows of each and their numbers, three
      queries; never one row per workflow, so a site of a thousand reads as fast as one of six.
    * the connections (`connections/1`): one aggregate read of their health; nil when the reader
      may not read them.
    * the requests to go up a level: one count, as Trust and budgets lists them.
    * the step types the site may use (`MishkaAutomation.StepType.usable/1`): one query.
    * the people of the projects: one count.
    * the alerts on the log (`alerts/2`): their read with who made them (and, on All sites,
      their sites), and one aggregate of the lines each matches now; none when no alert is made.

  `log/3` reads one page of the log, newest first, in one query (the lines and what each names of
  its run and workflow, `MishkaAutomation.Resources.Fragments.RunEventLog`), `log_counts/3` every
  count of its controls in one aggregate, and `bars/3` the last two minutes' lines in one query.
  `trace/2` reads one run as One run's page does (`MishkaAutomationWeb.Run.Page.read/2`), its
  waits and the calls of its connections, two more.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Alert, ConnectionCall, ProjectMember, Run, RunEvent, Scope, Wait}
  alias MishkaAutomation.Alert.Watch
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Runtime.States.SiteState

  @spans 12
  @span 10
  @bars 60
  @bar 2
  @page 40
  @projects 5
  @per_project 5
  @states [:healthy, :running, :waiting, :failing, :paused, :draft]
  @alerts 20
  @run_states [:running, :waiting, :failing]

  @doc "How many lines a page of the log reads, and \"Show 40 more\" adds."
  @spec page_size() :: pos_integer()
  def page_size, do: @page

  @doc """
  The vital signs and the map for `user` at `now`: `%{runs:, pulse:, cards:, work:,
  connections:, asks:, step_types:, people:}`. See the moduledoc for its queries.
  """
  @spec read(map(), DateTime.t()) :: map()
  def read(user, now \\ DateTime.utc_now()) do
    %{
      runs: RunList.run_counts(user, "today"),
      pulse: pulse(user, now),
      cards: cards(user, now),
      work: work(user),
      connections: connections(user),
      asks: asks(user),
      step_types: length(MishkaAutomation.StepType.usable(user.site_id)),
      people: people(user),
      alerts: alerts(user, now)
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

    minute = DateTime.add(now, -60, :second)

    aggregates =
      started(ends) ++
        flight(ends) ++
        [
          {:last_minute, :count, query: Ash.Query.filter(Run, inserted_at >= ^minute)},
          {:busy, :count,
           query: Ash.Query.filter(Run, sandbox == false and state in [:queued, :running])},
          {:held, :count, query: Ash.Query.filter(Run, state == :held)}
        ]

    counts =
      Run
      |> Ash.Query.for_read(RunList.read(user, :list), %{}, Reads.reader(user))
      |> Ash.Query.unset([:sort, :load])
      |> since(from)
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    %{
      started: spans(counts, :started),
      flight: spans(counts, :flight),
      last_minute: got(counts, :last_minute),
      busy: got(counts, :busy),
      held: got(counts, :held),
      at_once: at_once(user.site_id)
    }
  end

  defp got(counts, name), do: Map.get(counts, name) || 0

  defp spans(counts, name),
    do: for(index <- 0..(@spans - 1), do: got(counts, Reads.key(name, index)))

  defp started(ends) do
    for {to, index} <- Enum.with_index(ends) do
      start = DateTime.add(to, -@span, :second)

      {Reads.key(:started, index), :count,
       query: Ash.Query.filter(Run, inserted_at >= ^start and inserted_at < ^to)}
    end
  end

  defp flight(ends) do
    for {to, index} <- Enum.with_index(ends) do
      {Reads.key(:flight, index), :count,
       query:
         Ash.Query.filter(
           Run,
           inserted_at < ^to and state != :held and
             (is_nil(finished_at) or finished_at > ^to) and
             (state in [:queued, :running, :waiting] or not is_nil(finished_at))
         )}
    end
  end

  # Only the runs of the two minutes and those still going or held, never the whole history:
  # the runs' (site_id, inserted_at), (site_id, finished_at) and (site_id, state) indexes.
  defp since(query, from) do
    Ash.Query.filter(
      query,
      inserted_at >= ^from or finished_at > ^from or state in [:queued, :running, :waiting, :held]
    )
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
    deck = RunList.cards(user, :deck_waiting)
    today = RunList.since("today", now, RunList.zone(user.site_id))
    from = DateTime.add(now, -@spans * @span, :second)
    decision = Ash.Query.filter(Wait, kind == :decision)

    asks =
      for index <- 0..(@spans - 1) do
        start = DateTime.add(from, index * @span, :second)
        to = DateTime.add(start, @span, :second)

        {Reads.key(:asks, index), :count,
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
      |> Ash.Query.for_read(:cards, %{}, Reads.reader(user))
      |> Ash.Query.unset([:sort])
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    %{
      deck: deck,
      waiting: got(counts, :waiting),
      asked: got(counts, :asked),
      answered: got(counts, :answered),
      expired: got(counts, :expired),
      asks: spans(counts, :asks)
    }
  end

  ## The workflows

  @doc """
  The workflows `user` reads that are not archived, counted, and the few the map draws, whatever
  their number (four queries):

    * `:total`, `:states` (how many in each shown state), `:triggers` (for each way to start,
      `%{total:, running:, failing:, waiting:}`), `:levels` (how many at each level), `:owners`
      (the people who own one) and `:projects` (the projects that hold one): one aggregate read.
    * `:shown`, the `projects/0` projects with the most urgent workflows first, then the biggest,
      each `%{id:, name:, total:, states:, workflows:}` with the counts of all its workflows and
      only its `per_project/0` most urgent ones (`workflow/2`, the Workflows list's order): one
      read of the projects and their counts, one of their workflows and one of those workflows'
      numbers (how each starts, its runs today and its share that finished well).
  """
  @spec work(map()) :: map()
  def work(user) do
    counts = work_counts(user)
    Map.put(counts, :shown, shown_projects(user))
  end

  @doc "How many projects the map draws at most."
  @spec projects() :: pos_integer()
  def projects, do: @projects

  @doc "How many workflows of one project the map reads at most."
  @spec per_project() :: pos_integer()
  def per_project, do: @per_project

  defp work_counts(user) do
    opts = Reads.reader(user)
    kinds = Design.trigger_kinds()
    named = Enum.map(kinds -- [:manual], &to_string/1)

    by_state =
      for state <- @states -- [:healthy],
          do: {Reads.key(:state, state), :count, query: state_query(state)}

    by_trigger =
      for kind <- kinds, state <- [nil, :running, :failing, :waiting] do
        query = kind_query(kind, named)
        query = if state, do: shown(query, state), else: query
        {Reads.key(Reads.key(:trigger, kind), state || :total), :count, query: query}
      end

    by_level =
      for level <- Design.levels(),
          do:
            {Reads.key(:level, level), :count, query: Ash.Query.filter(Workflow, level == ^level)}

    aggregates =
      [
        {:total, :count},
        {:owners, :count, field: :owner_id, uniq?: true},
        {:projects, :count, field: :project_id, uniq?: true}
      ] ++ by_state ++ by_trigger ++ by_level

    counts =
      Workflow
      |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, opts)
      |> Ash.Query.unset([:load, :sort])
      |> Ash.Query.filter(state != :archived)
      |> Ash.aggregate(aggregates, opts)
      |> Reads.counted()

    count = &(Map.get(counts, &1) || 0)

    %{
      total: count.(:total),
      owners: count.(:owners),
      projects: count.(:projects),
      states: with_healthy(count.(:total), &count.(Reads.key(:state, &1))),
      triggers:
        Map.new(kinds, fn kind ->
          {kind,
           Map.new(
             [:total, :running, :failing, :waiting],
             &{&1, count.(Reads.key(Reads.key(:trigger, kind), &1))}
           )}
        end),
      levels: Map.new(Design.levels(), &{&1, count.(Reads.key(:level, &1))})
    }
  end

  # Running, waiting and failing come of its newest run (`shown_state`); a paused workflow or a
  # draft is read off its own column, and healthy is what is left: three of the costly ones, not
  # six.
  defp state_query(state) when state in @run_states, do: shown(Workflow, state)
  defp state_query(state), do: Ash.Query.filter(Workflow, state == ^state)

  # `shown_state == :failing` written out, an active workflow whose newest run failed or that
  # skips its runs while a connection is refused (ADR 0020), so the
  # database never asks of it whether a run waits for a person (`asks_now`, a subquery): half the
  # time of the read at a thousand workflows.
  defp shown(query, :failing),
    do:
      Ash.Query.filter(
        query,
        state == :active and
          (latest_run_state == :failed or not is_nil(skipping_connection_id))
      )

  defp shown(query, state), do: Ash.Query.filter(query, shown_state == ^state)

  defp with_healthy(total, count) do
    counts = Map.new(@states -- [:healthy], &{&1, count.(&1)})
    Map.put(counts, :healthy, max(total - Enum.sum(Map.values(counts)), 0))
  end

  # A workflow whose trigger names no kind starts by hand, as the Workflows list shows it.
  defp kind_query(:manual, named),
    do: Ash.Query.filter(Workflow, is_nil(trigger_kind) or trigger_kind not in ^named)

  defp kind_query(kind, _named),
    do: Ash.Query.filter(Workflow, trigger_kind == ^to_string(kind))

  defp shown_projects(user) do
    opts = Reads.reader(user)

    workflows =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, opts)
      |> Ash.Query.filter(state != :archived)
      |> Ash.Query.select([:id, :name, :level, :project_id, :owner_id, :site_id, :state])
      |> Ash.Query.load([:shown_state])
      |> Ash.Query.sort(urgency: :asc, inserted_at: :desc, id: :asc)
      |> Ash.Query.limit(@per_project)

    by_state =
      Enum.reduce(@states -- [:healthy], MishkaAutomation.Project, fn state, query ->
        counted =
          state
          |> state_query()
          |> Ash.Query.set_context(%{shared: %{private: %{multitenancy: :bypass_all}}})
          |> Ash.Query.filter(state != :archived)

        Ash.Query.aggregate(query, state, :count, :workflows, query: counted, authorize?: false)
      end)

    by_state
    |> Ash.Query.for_read(if(Scope.master?(user), do: :read_any, else: :read), %{}, opts)
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.load(:open_workflow_count)
    |> Ash.Query.filter(open_workflow_count > 0)
    |> Ash.Query.sort(urgent_workflow_count: :desc, open_workflow_count: :desc, name: :asc)
    |> Ash.Query.limit(@projects)
    |> Ash.Query.load(workflows: workflows)
    |> Ash.read(opts)
    |> case do
      {:ok, projects} -> with_numbers(projects, user)
      {:error, _error} -> []
    end
  end

  # How each drawn workflow starts, its runs today and its share that finished well, read for
  # those few alone: in the projects' read they would be worked out for every workflow before the
  # few are kept. One query.
  defp with_numbers(projects, user) do
    ids = Enum.flat_map(projects, fn project -> Enum.map(project.workflows, & &1.id) end)

    numbers =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, Reads.reader(user))
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([:id])
      |> Ash.Query.load([:trigger_kind, :runs_today, :well_share])
      |> Ash.read(Reads.reader(user))
      |> case do
        {:ok, rows} ->
          Map.new(rows, &{&1.id, Map.take(&1, [:trigger_kind, :runs_today, :well_share])})

        {:error, _error} ->
          %{}
      end

    Enum.map(projects, &project(&1, numbers))
  end

  defp project(project, numbers) do
    counts = project.aggregates

    %{
      id: project.id,
      name: project.name,
      total: project.open_workflow_count,
      states: with_healthy(project.open_workflow_count, &(Map.get(counts, &1) || 0)),
      workflows:
        Enum.map(project.workflows, fn workflow ->
          workflow
          |> Map.merge(Map.get(numbers, workflow.id, %{}))
          |> workflow(project.name)
        end)
    }
  end

  @doc """
  A workflow as the map draws it: `%{id:, name:, level:, state:, trigger:, project_id:, project:,
  owner_id:, site_id:, runs_today:, well_share:}`.
  """
  @spec workflow(struct(), String.t()) :: map()
  def workflow(workflow, project) do
    %{
      id: workflow.id,
      name: workflow.name,
      level: workflow.level,
      state: workflow.shown_state,
      trigger: trigger(workflow.trigger_kind),
      project_id: workflow.project_id,
      project: project,
      owner_id: workflow.owner_id,
      site_id: workflow.site_id,
      runs_today: number(workflow.runs_today),
      well_share: number(workflow.well_share)
    }
  end

  defp number(%Ash.NotLoaded{}), do: nil
  defp number(value), do: value

  defp trigger(%Ash.NotLoaded{}), do: :manual

  defp trigger(kind) do
    Enum.find(Design.trigger_kinds(), :manual, &(to_string(&1) == kind))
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
    |> Ash.Query.for_read(Scope.action(user, :read), %{}, Reads.reader(user))
    |> Ash.Query.unset([:sort, :load])
    |> Ash.aggregate(aggregates, Reads.reader(user))
    |> case do
      {:ok, counts} -> Map.new(aggregates, &{elem(&1, 0), Map.get(counts, elem(&1, 0)) || 0})
      {:error, _forbidden} -> nil
    end
  end

  defp asks(user) do
    Wait
    |> Ash.Query.for_read(Scope.action(user, :level_requests), %{}, Reads.reader(user))
    |> Ash.Query.unset([:sort])
    |> Ash.count(Reads.reader(user))
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  defp people(user) do
    ProjectMember
    |> Ash.Query.for_read(Scope.action(user, :read), %{}, Reads.reader(user))
    |> Ash.aggregate([{:people, :count, field: :user_id, uniq?: true}], Reads.reader(user))
    |> case do
      {:ok, %{people: count}} -> count || 0
      {:error, _error} -> 0
    end
  end

  ## The alerts

  @doc """
  The alerts on the log `user` reads at `now`, by name, at most 20: each `%{alert:, count:,
  hot?:}`, `count` the lines it matches in its window now (`MishkaAutomation.Alert.Watch`) and
  `hot?` whether that is over its line. Their read (with who made them, and on All sites their
  sites) and one aggregate of every count; none when there is no alert.
  """
  @spec alerts(map(), DateTime.t()) :: [map()]
  def alerts(user, now \\ DateTime.utc_now()) do
    Alert
    |> Ash.Query.for_read(Scope.action(user, :list), %{}, Reads.reader(user))
    |> Ash.Query.load(alert_loads(user))
    |> Ash.Query.limit(@alerts)
    |> Ash.read(Reads.reader(user))
    |> ok_list()
    |> with_counts(user, now)
  end

  defp alert_loads(user) do
    if Scope.master?(user),
      do: [user: [:name, :email], site: [:name]],
      else: [user: [:name, :email]]
  end

  defp with_counts([], _user, _now), do: []

  defp with_counts(alerts, user, now) do
    numbered = Enum.with_index(alerts)
    longest = alerts |> Enum.map(& &1.within) |> Enum.max()
    since = DateTime.add(now, -longest * 60, :second)

    aggregates =
      for {alert, index} <- numbered,
          do: {Reads.key(:alert, index), :count, query: Watch.matching(alert, now)}

    counts =
      user
      |> log_query(%{since: since})
      |> Ash.Query.unset([:sort])
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    for {alert, index} <- numbered do
      count = Map.get(counts, Reads.key(:alert, index)) || 0
      %{alert: alert, count: count, hot?: count > alert.more_than}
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
    |> Ash.read(Reads.reader(user) ++ [page: page])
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
    |> Ash.read(Reads.reader(user))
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
    RunEvent |> Ash.Query.for_read(action, args, Reads.reader(user))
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
        {Reads.key(:level, level), :count, query: query}
      end

    sources =
      for source <- Log.sources() do
        query = Log.filter(base, Map.merge(others, %{level: args[:level], source: source}))
        {Reads.key(:source, source), :count, query: query}
      end

    counts =
      user
      |> log_query(window)
      |> Ash.Query.unset([:sort])
      |> Ash.aggregate([{:total, :count} | levels ++ sources], Reads.reader(user))
      |> Reads.counted()

    %{
      total: Map.get(counts, :total) || 0,
      levels: Map.new(Log.levels(), &{&1, Map.get(counts, Reads.key(:level, &1)) || 0}),
      sources: Map.new(Log.sources(), &{&1, Map.get(counts, Reads.key(:source, &1)) || 0})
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
      |> Ash.read(Reads.reader(user))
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
end
