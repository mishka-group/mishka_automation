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

  `read/2`, the vital signs and the map, reads in at most twenty-five queries whatever the number of
  workflows and runs:

    * the runs (`MishkaAutomation.Run.List.run_counts/3`, the Runs page's tiles): one aggregate.
    * the runs of the last two minutes (`pulse/2`): one aggregate read, the runs started and the
      runs in flight in each of twelve spans of ten seconds, those started in the last minute, and
      the runs going now and held for a free place.
    * the tool calls of the last two minutes (`tool_calls/2`): one aggregate read of the workflow
      steps' calls and one of the MCP hub's.
    * the spend (`MishkaAutomation.Spend.Page`, none for a reader who may not read usage): the
      model calls and the spend of the last two minutes, one aggregate read of the usage rows
      (`live/3`), and the month, one of its day lines and one of the site's month budget
      (`month/3`).
    * the servers behind the MCP hub (`hub_servers/1`): one read of the site's outside servers;
      the CMS's own sources of tools come from memory.
    * the model providers (`models/2`): the site's providers with their models, two queries, and
      their calls of today, one (none on All sites); the skills, one read.
    * Knowledge: the notes the site's runs read today, one count (none on All sites).
    * the cards (`cards/2`): the reader's deck as the Overview counts it
      (`MishkaAutomation.Run.List.cards/3`), and one aggregate read of the site's cards: those
      waiting, asked, answered and expired today, and those asked in each span of ten seconds.
    * the model calls that are out (`calls_out/2`, for who may read usage): one count of the steps
      that wait for a model, and one of the first job in line of their queue.
    * the workflows (`work/1`): their counts in one aggregate read, and the five projects the map
      draws, with their counts, the five most urgent workflows of each and their numbers, three
      queries; never one row per workflow, so a site of a thousand reads as fast as one of six.
    * the connections (`connections/1`): one aggregate read of their health; nil when the reader
      may not read them.
    * the requests to go up a level: one count, as Autonomy levels lists them.
    * the step types the site may use (`MishkaAutomation.StepType.usable/1`): one query.
    * the people of the projects: one count.
    * the coding agents' machines with what their tasks do now
      (`MishkaAutomationWeb.Control.Machines.read/2`): one query.
    * the evals, how many cases pass over the newest run of each suite: one query.
    * what the checks found and still stands (`MishkaAutomation.Evals.Findings.counts/2`): one query.
    * the alerts on the log (`alerts/2`): their read with who made them (and, on All sites,
      their sites), and one aggregate of the lines each matches now; none when no alert is made.

  `log/3` reads one page of the log, newest first, in one query (the lines and what each names of
  its run and workflow, `MishkaAutomation.Resources.Fragments.RunEventLog`), `log_counts/3` every
  count of its controls in one aggregate, and `bars/3` the last two minutes' lines in one query.
  `trace/2` reads one run as One run's page does (`MishkaAutomationWeb.Run.Page.read/2`), its
  waits and the calls of its connections, two more, and what it spent
  (`MishkaAutomation.Spend.Page.run/3`), one more for a reader of usage.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.{Alert, ConnectionCall, HubCall, HubServer, ModelProvider, People}
  alias MishkaAutomation.Alert.{OnReceipts, Watch}
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Engine.{Lane, Limits, QueueTime}
  alias MishkaAutomation.Evals.{Findings, Overview}
  alias MishkaAutomation.Helpers.Reads

  alias MishkaAutomation.{
    Plugins,
    ProjectMember,
    Receipt,
    Run,
    RunEvent,
    Scope,
    StepCheck,
    StepRun,
    Wait,
    Workflow
  }

  alias MishkaAutomation.Resources.Checks.ReceiptReader
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.Settings.{Defaults, Features, Providers}
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomationWeb.Control.Machines
  alias MishkaAutomationWeb.{Design, Helpers, SidebarMenu}
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.States.SiteState

  @servers 4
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
  The vital signs and the map for `user` at `now`: `%{runs:, pulse:, tool_calls:, model_calls:,
  calls_out:, spend:, hub_servers:, cards:, work:, connections:, asks:, step_types:, people:, knowledge:,
  models:, skills:, machines:, evals:, findings:}`,
  `model_calls`, `calls_out` and `spend` nil for a reader who may not read usage. See the moduledoc for its
  queries.
  """
  @spec read(map(), DateTime.t()) :: map()
  def read(user, now \\ DateTime.utc_now()) do
    %{
      runs: RunList.run_counts(user, "today"),
      pulse: pulse(user, now),
      tool_calls: tool_calls(user, now),
      model_calls: spend(user, &SpendPage.live/3, now),
      calls_out: spend(user, &calls_out/3, now),
      spend: spend(user, &SpendPage.month/3, now),
      hub_servers: hub_servers(user),
      cards: cards(user, now),
      work: work(user),
      connections: connections(user),
      asks: asks(user),
      step_types: length(MishkaAutomation.StepType.usable(user.site_id)),
      people: people(user),
      knowledge: knowledge(user),
      models: models(user, now),
      skills: MishkaAutomation.Skills.count(user.site_id),
      machines: Machines.read(user, now),
      evals: evals(user),
      findings: findings(user),
      alerts: alerts(user, now)
    }
  end

  defp spend(user, read, now) do
    case SpendPage.reads?(user) do
      true -> read.(user.site_id, user, now)
      false -> nil
    end
  end

  # How the eval suites the reader may open stand (`MishkaAutomation.Evals.Overview.sums/2`), one
  # read; `:off` while Evals is switched off, nil for a reader who may not open it.
  defp evals(user) do
    may_open? =
      AccessPermissions.match?(user, %{},
        permissions: SidebarMenu.permissions("automation.evals")
      )

    cond do
      not Features.on?(:evals) -> :off
      may_open? -> Overview.sums(user, :parts)
      true -> nil
    end
  end

  # What the checks found on runs and still stands, one read; `:off` while Checks and learning is
  # switched off, nil for a reader who may not open workflows.
  defp findings(%{site_id: site_id} = user) do
    cond do
      not Features.on?(:checks) -> :off
      SidebarMenu.opens?(user, "automation.workflows") -> Findings.counts(user, site_id)
      true -> nil
    end
  end

  # The notes the site's runs read today (`MishkaAutomation.Knowledge.Numbers.reads/2`), one count;
  # nil on All sites, where each site keeps its own.
  defp knowledge(%{site_id: site_id} = user) when is_binary(site_id),
    do: MishkaAutomation.Knowledge.Numbers.reads(user, site_id)

  defp knowledge(_user), do: nil

  @doc """
  The model providers of the site that are connected and on, as the map's Uses column draws them,
  the ones with the most calls today first: `%{id:, name:, sub:, kind:, models:, row_id:, calls:}`, `calls`
  nil for a reader who may not read usage. The
  providers' two queries (`MishkaAutomation.Settings.Providers.connected/1`) and one for their calls.

  On All sites one for each kind of provider that is connected anywhere, with `sites`, how many sites have
  it, and its calls on all of them: one query for the sites and one for the calls, however many sites.
  """
  @spec models(map(), DateTime.t()) :: [map()]
  def models(user, now \\ DateTime.utc_now())

  def models(%{site_id: nil} = master, now) do
    modules = Plugins.all(:model_providers)
    counts = sites_with(modules, master)
    shown = for module <- modules, (counts[Plugins.key(module)] || 0) > 0, do: module

    calls =
      spend(
        master,
        fn _every_site, master, now ->
          shown |> Enum.map(&Plugins.key/1) |> SpendPage.kind_calls(master, now)
        end,
        now
      )

    shown
    |> Enum.map(&kind(&1, counts, calls))
    |> Enum.sort_by(&{&1.calls || 0, &1.sites}, :desc)
  end

  def models(%{site_id: site_id} = user, now) do
    providers =
      for provider <- Providers.connected(site_id) do
        %{
          id: provider.id,
          name: provider.name,
          sub: Providers.sub(provider),
          kind: provider.kind,
          models: Enum.map(provider.models, & &1.id),
          row_id: provider.row.id
        }
      end

    own = Enum.map(providers, &%{id: &1.row_id, kind: &1.kind, models: &1.models})

    calls =
      spend(
        user,
        fn site_id, user, now -> SpendPage.provider_calls(site_id, own, user, now) end,
        now
      )

    providers
    |> Enum.map(&Map.put(&1, :calls, calls && Map.fetch!(calls, &1.row_id)))
    |> Enum.sort_by(&(&1.calls || 0), :desc)
  end

  defp kind(module, counts, calls) do
    key = Plugins.key(module)
    %{id: key, name: module.info().label, sites: counts[key], calls: calls && calls[key]}
  end

  # How many sites have a connected provider of each kind that is on, by the same rule as a provider's
  # state (`MishkaAutomation.Resources.Calculations.ModelProviderState`).
  defp sites_with(modules, master) do
    indexed = Enum.with_index(modules)

    counted =
      ModelProvider
      |> Ash.Query.for_read(:master_read, %{}, actor: master, authorize?: false)
      |> Ash.Query.unset([:sort, :load])
      |> Ash.aggregate(
        Enum.map(indexed, fn {module, index} ->
          {Reads.key(:kind, index), :count,
           field: :site_id, uniq?: true, query: connected(module)}
        end),
        actor: master,
        authorize?: false
      )
      |> Reads.counted()

    Map.new(indexed, fn {module, index} ->
      {Plugins.key(module), counted[Reads.key(:kind, index)] || 0}
    end)
  end

  defp connected(module) do
    %{needs: needs, base_url: base_url} = Plugins.values(module)
    key = Plugins.key(module)

    ModelProvider
    |> Ash.Query.filter(kind == ^key and is_nil(turned_off_at))
    |> with_key(needs in [:key, :both])
    |> with_address(needs in [:address, :both] and is_nil(base_url))
  end

  defp with_key(query, false), do: query
  defp with_key(query, true), do: Ash.Query.filter(query, key_count > 0)

  defp with_address(query, false), do: query
  defp with_address(query, true), do: Ash.Query.filter(query, not is_nil(base_url))

  ## The runs of the last two minutes

  @doc """
  The runs `user` reads around `now`: `:started` and `:flight`, twelve counts each (the runs that
  started in each span of ten seconds of the last two minutes, the oldest first, and the runs in
  flight at the end of each span), `:last_minute` (started in the last 60 seconds), `:busy` (queued
  or running, sandbox runs aside, as the site's runs-at-once limit counts them), `:held` (waiting
  for a free place), `:needing` (waiting, to start or at a step, for a tool that is off or another
  thing they can't run without), and `:at_once`, the site's limit, on All sites the limits of every active
  site together. One aggregate read.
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
          {:held, :count, query: Ash.Query.filter(Run, state == :held and held_for != :needs)},
          {:needing, :count,
           query:
             Ash.Query.filter(
               Run,
               (state == :held and held_for == :needs) or (state == :waiting and waits_for_need)
             )}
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
      needing: got(counts, :needing),
      at_once: places(user.site_id, &Defaults.at_once/1)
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

  # The limit `limit` answers for a site, or those of every active site together: from memory, no query.
  defp places(site_id, limit) when is_binary(site_id), do: limit.(site_id)

  defp places(_every_site, limit),
    do: %{active: true} |> SiteState.stream() |> Enum.sum_by(&limit.(&1.id))

  ## The model calls that are out

  # `:out` the steps that wait for a model now, of `:limit`, the site's "Model calls at once" (on All
  # sites every active site's together), and `:behind` how long the first one in line waits for a place on a server.
  defp calls_out(site_id, user, now) do
    opts = [actor: user, tenant: site_id, authorize?: false]
    {read, _hub} = call_reads(site_id)

    %{
      out: :call |> Limits.out(now) |> Ash.Query.for_read(read, %{}, opts) |> Ash.count!(opts),
      limit: places(site_id, &Defaults.calls_at_once/1),
      behind: QueueTime.behind(Lane.calls(), now)
    }
  end

  ## The tool calls of the last two minutes

  @doc """
  The tool calls `user` reads around `now`, counted as the Library counts them
  (`MishkaAutomation.Tools.Use`): the workflow steps' own ("Use a CMS tool", the last row of each
  step's visit) and the calls that passed the MCP hub's door, an agent's, a page's or a run's (an AI
  agent step's), less those a "Use a CMS tool" step made, which are that step's. `:count` are those of the last 60 seconds, `:bad` those of them refused or failed,
  and `:spans` twelve counts of ten seconds over the last two minutes, the oldest first. Two
  aggregate reads, one of each log; every site's on All sites.
  """
  @spec tool_calls(map(), DateTime.t()) :: %{
          count: non_neg_integer(),
          bad: non_neg_integer(),
          spans: [non_neg_integer()]
        }
  def tool_calls(user, now \\ DateTime.utc_now()) do
    from = DateTime.add(now, -@spans * @span, :second)
    minute = DateTime.add(now, -60, :second)
    opts = [actor: user, tenant: user.site_id, authorize?: false]
    {steps_read, hub_read} = call_reads(user.site_id)

    steps =
      StepRun
      |> Ash.Query.for_read(steps_read, %{}, opts)
      |> Ash.Query.filter(not is_nil(tool) and not superseded? and inserted_at >= ^from)
      |> Ash.aggregate(call_counts(StepRun, from, minute), opts)
      |> Reads.counted()

    hub =
      HubCall
      |> Ash.Query.for_read(hub_read, %{}, opts)
      |> Ash.Query.filter(counted? and inserted_at >= ^from)
      |> Ash.aggregate(call_counts(HubCall, from, minute), opts)
      |> Reads.counted()

    %{
      count: got(steps, :count) + got(hub, :count),
      bad: got(steps, :bad) + got(hub, :bad),
      spans: Enum.zip_with(spans(steps, :calls), spans(hub, :calls), &(&1 + &2))
    }
  end

  defp call_reads(nil), do: {:every_site, :engine_read}
  defp call_reads(_site_id), do: {:read, :read}

  defp call_counts(resource, from, minute) do
    last_minute = Ash.Query.filter(resource, inserted_at >= ^minute)

    [{:count, :count, query: last_minute}, {:bad, :count, query: bad_calls(last_minute)}] ++
      for index <- 0..(@spans - 1) do
        start = DateTime.add(from, index * @span, :second)
        to = DateTime.add(start, @span, :second)

        {Reads.key(:calls, index), :count,
         query: Ash.Query.filter(resource, inserted_at >= ^start and inserted_at < ^to)}
      end
  end

  defp bad_calls(%{resource: StepRun} = query),
    do: Ash.Query.filter(query, state in [:failed, :cancelled])

  defp bad_calls(query), do: Ash.Query.filter(query, outcome in [:refused, :failed])

  ## The servers behind the MCP hub

  @doc """
  The servers behind the MCP hub `user` reads, as the map's Uses column draws them, at most four:
  the site's outside servers (`MishkaAutomation.HubServer`, removed ones aside) first, each with
  its id, name, tools and `health`, then the CMS's own sources of tools as the hub page lists them
  (`MishkaAutomation.Hub.Page.Facts.servers/2`, `health` `:healthy`, `:some_off` or `:off`), the
  most tools first. One read; on All sites the outside servers are every site's, the ones that do not
  answer first, each with its site's name (`site`).
  """
  @spec hub_servers(map()) :: [map()]
  def hub_servers(user) do
    inside =
      for server <-
            MishkaAutomation.Hub.Page.Facts.servers(
              MishkaAutomation.Hub.Catalog.tools(),
              user.site_id
            ) do
        %{
          key: server.app || :other,
          id: nil,
          name: server.name,
          tools: server.tools,
          health: server.health
        }
      end

    user
    |> outside_servers()
    |> Kernel.++(inside)
    |> Enum.take(@servers)
  end

  defp outside_servers(user) do
    user
    |> servers_read()
    |> Ash.Query.select([:id, :name, :health, :tools])
    |> Ash.Query.limit(@servers)
    |> Ash.read()
    |> case do
      {:ok, servers} ->
        for server <- servers,
            do: %{
              key: server.id,
              id: server.id,
              site: Helpers.site_name(server),
              name: server.name,
              tools: length(server.tools || []),
              health: server.health
            }

      {:error, _error} ->
        []
    end
  end

  defp servers_read(%{site_id: nil} = master) do
    quiet_first = Ash.Sort.expr_sort(health == :unreachable, :boolean)

    HubServer
    |> Ash.Query.for_read(:master_hub_list, %{}, actor: master, authorize?: false)
    |> Ash.Query.unset([:sort, :load])
    |> Ash.Query.load(site: [:name])
    |> Ash.Query.sort([{quiet_first, :desc}, {:name, :asc}, {:id, :asc}])
  end

  defp servers_read(%{site_id: site_id}) do
    HubServer
    |> Ash.Query.for_read(:live, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.sort(name: :asc)
  end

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
          Reads.share(Wait, :waiting, Audience.open_cards()),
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
  # skips its runs while a connection is refused (ADR 0020; not once starts wait for it), so the
  # database never asks of it whether a run waits for a person (`asks_now`, a subquery): half the
  # time of the read at a thousand workflows.
  defp shown(query, :failing),
    do:
      Ash.Query.filter(
        query,
        state == :active and
          (latest_run_state == :failed or starts_refused)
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
  The health of the connections `user` reads: `%{total:, ok:, untested:, look:, paused:}` (`look` the ones
  that need a look, as Settings says it), or nil when they may not read them. One aggregate.
  """
  @spec connections(map()) :: map() | nil
  def connections(user) do
    look = MishkaAutomationWeb.Settings.ConnectionCells.look()

    aggregates = [
      {:total, :count},
      {:ok, :count, query: Ash.Query.filter(MishkaAutomation.Connection, health == :ok)},
      {:untested, :count,
       query: Ash.Query.filter(MishkaAutomation.Connection, health == :untested)},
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
  sites) and one aggregate of every count, and one more of the receipts' when an alert counts those
  (`MishkaAutomation.Alert.OnReceipts`), as `user` may read them; none when there is no alert. The
  `count` of an alert on receipts is nil for a `user` who may not read receipts.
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

  defp alert_loads(user),
    do: if(Scope.master?(user), do: [:made_by_text, site: [:name]], else: [:made_by_text])

  defp with_counts([], _user, _now), do: []

  defp with_counts(alerts, user, now) do
    numbered = Enum.with_index(alerts)
    {of_receipts, of_lines} = Enum.split_with(numbered, &OnReceipts.on?(elem(&1, 0)))

    lines = matches(of_lines, &log_query(user, &1), &Watch.matching/2, user, now)

    reads? = ReceiptReader.reads?(user)
    asked = if reads?, do: of_receipts, else: []
    receipts = matches(asked, &receipt_query(user, &1), &OnReceipts.matching/2, user, now)

    counts = Map.merge(lines, receipts)

    for {alert, index} <- numbered do
      case reads? or not OnReceipts.on?(alert) do
        true ->
          count = Map.get(counts, Reads.key(:alert, index)) || 0
          %{alert: alert, count: count, hot?: count > alert.more_than}

        false ->
          %{alert: alert, count: nil, hot?: false}
      end
    end
  end

  defp matches([], _query, _matching, _user, _now), do: %{}

  defp matches(numbered, query, matching, user, now) do
    longest = numbered |> Enum.map(&elem(&1, 0).within) |> Enum.max()

    aggregates =
      for {alert, index} <- numbered,
          do: {Reads.key(:alert, index), :count, query: matching.(alert, now)}

    %{since: DateTime.add(now, -longest * 60, :second)}
    |> query.()
    |> Ash.Query.unset([:sort])
    |> Ash.aggregate(aggregates, Reads.reader(user))
    |> Reads.counted()
  end

  defp receipt_query(user, args),
    do: Ash.Query.for_read(Receipt, Scope.action(user, :log), args, Reads.reader(user))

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
      {:ok, %{results: lines, more?: more?}} ->
        {People.named_lines(lines, user), more?, keyset(List.last(lines))}

      {:error, _error} ->
        {[], false, nil}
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
      {:ok, lines} -> People.named_lines(lines, user)
      {:error, _error} -> []
    end
  end

  @doc """
  What a master's empty site pick reads, "All N sites", N the active sites the core keeps in memory
  (no query): the log's `site` filter (`MishkaAutomation.Resources.Fragments.RunEventLog`) and the
  map's site pick (`MishkaAutomationWeb.Control.SitePick`).
  """
  @spec all_sites() :: String.t()
  def all_sites,
    do: gettext("All {$count} sites", count: length(SiteState.get_active_sites()))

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
  that the other filters and the level keep, the chips' counts; the receipts' is
  `MishkaAutomationWeb.Control.Receipts.counts/2`).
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
    names = Log.log_sources() -- [:receipt]

    levels =
      for level <- Log.levels() do
        query = Log.filter(base, Map.merge(others, %{level: level, source: args[:source]}))
        {Reads.key(:level, level), :count, query: query}
      end

    sources =
      for source <- names do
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
      sources: Map.new(names, &{&1, Map.get(counts, Reads.key(:source, &1)) || 0})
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
  One run as a trace for `user`: `{:ok, %{run:, lane:, waits:, calls:, lines:, checks:, spent:}}`, the run as One
  run's page reads it, its lane (`MishkaAutomationWeb.Run.Page.lane/1`), every wait it opened (a
  card or a timer, open or ended), the calls of its connections the reader may see, the lines its log has
  of a model, a tool or a coding agent, what its steps' checks said (the first 200 of each), and what it
  spent (`MishkaAutomation.Spend.Page.run/3`, nil for a reader who may not read usage); or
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

      lines =
        RunEvent
        |> Ash.Query.filter(
          run_id == ^run.id and
            (string_starts_with(kind, "model_") or string_starts_with(kind, "tool_") or
               string_starts_with(kind, "agent_"))
        )
        |> Ash.Query.select([:seq, :kind, :meta, :at])
        |> Ash.Query.load(:step_id)
        |> Ash.Query.sort(seq: :asc)
        |> Ash.Query.limit(200)
        |> Ash.read(opts)
        |> ok_list()

      checks =
        StepCheck
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.Query.sort(inserted_at: :asc, place: :asc)
        |> Ash.Query.limit(200)
        |> Ash.read(opts)
        |> ok_list()

      run = with_workflow_numbers(run, opts)

      spent =
        case SpendPage.reads?(user) do
          true -> SpendPage.run(run.site_id, run.id, user)
          false -> nil
        end

      {:ok,
       %{
         run: run,
         lane: RunPage.lane(run),
         waits: waits,
         calls: calls,
         lines: lines,
         checks: checks,
         spent: spent
       }}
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
