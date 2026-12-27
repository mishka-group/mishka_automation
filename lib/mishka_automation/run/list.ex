# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.List do
  @moduledoc """
  What the Runs page (#29) and the Runs tab of One workflow (#56) read of `MishkaAutomation.Run`
  beyond a run's own fields, for the `:list` and `:master_list` reads
  (`MishkaAutomation.Resources.Fragments.RunsAdmin`):

    * `filter/2`, the filters of the list, each from an argument of the read: the words of the
      search (`q`), the state (`state`, the words of #29's State select), the project
      (`project_id`), what started the run (`by`, its `started_by_kind`), how it ran (`mode`,
      `durable` or `memory`, a memory run kept as a sample, #142), the time range (`range`:
      today, the last 24 hours, the last 7 or 30 days, which a state that goes on now, such as
      `running` or `waiting`, does not ask)
      and the workflow (`workflow_id`). They add up. What another extension filters on is
      `extra`, handed to the `"automation:runs:filters"` event (see `extra/2`).
    * `loads/1`, what one row loads: its shown state, the person who started it (for
      `MishkaAutomation.Resources.Calculations.StartedByText.text/3`; in one site its
      `started_by_text`, which names a master too), the step it is at, its workflow with its
      project, and its site.
    * `tiles/2`, the five tiles above the list and the line under its heading, from one grouped
      read of runs, one of open decision cards and one count of workflows.

  The words of the address are fixed here, so the page, the export and a plugin say the same:
  `states/0`, `starters/0` and `ranges/0`.

  ## Search

  Every word must match the workflow's name, its project's name, the name of what started the run
  (`started_by_label`), the address of the person who started it or, when it is a number with or
  without its thousands comma or a leading `#` (`48214`, `48,214`, `#48,214`), the run's number.

  The address is matched through the `started_by` relationship, so with the reader's own rights on
  accounts: in one site (`:list`) only the site's own people are joined, the same addresses its
  Started by column shows; a master's address is never matched there, so a site's admin cannot
  find out a master's address by searching. A master on All sites (`:master_list`) matches every
  address.

  ## Telemetry

    * `[:mishka_cms, :automation_runs, :tiles]` once the tiles are read, with the measurements
      `:running`, `:waiting` and `:total`, and the metadata `:range` and `:site_id` (nil for every
      site).
  """

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.{Run, Wait, Workflow}
  alias MishkaAutomation.Run.Helpers
  alias MishkaAutomation.Settings.Features

  @states %{
    "running" => [:run, :timer, :budget],
    "waiting" => [:wait],
    "needs" => [:needs],
    "budget" => [:budget],
    "failed" => [:fail],
    "finished" => [:ok, :asked],
    "stopped" => [:stopped],
    "skipped" => [:skipped],
    # The Sandbox filter keeps every sandbox run, however it ended (`state/2`), not this shown state,
    # and it alone keeps one that ended (`@ended`).
    "sandbox" => [:sandbox],
    # Track C: One workflow's Runs tab keeps the two ways of finishing apart (#56).
    "well" => [:ok],
    "asked" => [:asked],
    "warned" => [:warned]
  }

  # How a run ended. A sandbox run that ended is kept by the Sandbox filter alone, so the rest say how
  # the runs outside the sandbox went.
  @ended ~w(failed finished stopped skipped well asked warned)

  # What goes on now: its runs are kept whatever the time range, since one begun yesterday goes on as well.
  @now ~w(running waiting needs budget)
  @going [:held, :queued, :running, :waiting]

  @state_order ~w(running waiting budget failed finished warned stopped skipped sandbox)

  @starters [
    {"hand", :person},
    {"schedule", :schedule},
    {"event", :event},
    {"chat", :chat},
    {"webhook", :webhook},
    {"signal", :signal},
    {"workflow", :workflow}
  ]

  @ranges ~w(today 24h week month)
  @modes ~w(durable memory)
  @tiles_event [:mishka_cms, :automation_runs, :tiles]
  @filters_event MishkaAutomation.Events.runs_filters()

  @doc "The words of the State filter, in the order the select lists them."
  @spec states() :: [String.t()]
  def states, do: @state_order

  @doc "The shown states (`Run.shown_state`) a word of the State filter keeps."
  @spec shown_states(String.t()) :: [atom()]
  def shown_states(word), do: Map.get(@states, word, [])

  @doc """
  The words of the Started by filter with the kind each keeps, in the select's order. "A chat
  message" is left out while chat is off (`MishkaAutomation.Settings.Features`).
  """
  @spec starters() :: [{String.t(), atom()}]
  def starters do
    Enum.reject(@starters, fn {word, _kind} -> word == "chat" and not Features.on?(:chat) end)
  end

  @doc "The words of the How it ran filter: `durable` and `memory` (`MishkaAutomation.Run`'s `mode`)."
  @spec modes() :: [String.t()]
  def modes, do: @modes

  @doc """
  The time ranges: today, the last 24 hours (the Overview's pulse, so its numbers and their links
  cover its bars' span), the last 7 days and the last 30 days.
  """
  @spec ranges() :: [String.t()]
  def ranges, do: @ranges

  @doc "The range a word names, `today` for any other."
  @spec range(term()) :: String.t()
  def range(word) when word in @ranges, do: word
  def range(_word), do: "today"

  @doc "Whether the State filter's word `state` keeps its runs whatever the range: those that go on now."
  @spec now?(term()) :: boolean()
  def now?(state), do: state in @now

  @doc """
  When `range` starts, in UTC: for `today` the midnight that began `now`'s day in `zone` (the
  site's, `zone/1`); for `24h` the start of the clock hour 23 hours before `now`'s in `zone`, the
  first of the 24 hourly bars of the Overview's pulse; seven and thirty days before `now` for
  `week` and `month`; for `this_month` the midnight that began the first day of `now`'s calendar
  month in `zone`.
  """
  @spec since(String.t(), DateTime.t(), String.t()) :: DateTime.t()
  def since(range, now \\ DateTime.utc_now(), zone \\ "Etc/UTC")

  def since("24h", now, zone) do
    local =
      case DateTime.shift_zone(now, zone) do
        {:ok, local} -> local
        {:error, _unknown_zone} -> now
      end

    hour = DateTime.add(now, -(local.minute * 60 + local.second), :second)
    DateTime.add(%{hour | microsecond: {0, 6}}, -23, :hour)
  end

  def since("week", now, _zone), do: DateTime.add(now, -7, :day)
  def since("month", now, _zone), do: DateTime.add(now, -30, :day)

  def since("this_month", now, zone) do
    with {:ok, local} <- DateTime.shift_zone(now, zone),
         {:ok, midnight} <- midnight(Date.beginning_of_month(DateTime.to_date(local)), zone),
         {:ok, start} <- DateTime.shift_zone(midnight, "Etc/UTC") do
      %{start | microsecond: {0, 6}}
    else
      _unknown_zone ->
        DateTime.new!(Date.beginning_of_month(DateTime.to_date(now)), ~T[00:00:00.000000])
    end
  end

  def since(_today, now, zone) do
    with {:ok, local} <- DateTime.shift_zone(now, zone),
         {:ok, midnight} <- midnight(DateTime.to_date(local), zone),
         {:ok, start} <- DateTime.shift_zone(midnight, "Etc/UTC") do
      %{start | microsecond: {0, 6}}
    else
      _unknown_zone -> %{now | hour: 0, minute: 0, second: 0, microsecond: {0, 6}}
    end
  end

  defp midnight(date, zone) do
    case DateTime.new(date, ~T[00:00:00], zone) do
      {:ok, at} -> {:ok, at}
      {:ambiguous, first, _second} -> {:ok, first}
      {:gap, _before, just_after} -> {:ok, just_after}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  The time zone a site's day is read in: its triggers' zone (`automation.triggers.timezone`,
  `MishkaAutomation.Triggers.Defaults`), the global one for `nil` (every site, on All sites).
  """
  @spec zone(String.t() | map() | nil) :: String.t()
  def zone(%{id: site_id}), do: zone(site_id)
  def zone(site_id), do: MishkaAutomation.Triggers.Defaults.get("timezone", site_id)

  @doc "The mishka_installer event another extension filters the list on, see `extra/2`."
  @spec filters_event() :: String.t()
  def filters_event, do: @filters_event

  @doc "The telemetry event of the tiles read, see the moduledoc."
  @spec tiles_event() :: [atom()]
  def tiles_event, do: @tiles_event

  @doc """
  What one row of the list loads for `actor` (see the moduledoc). The workflow is read with its
  `:read_any`, so a master's read of every site finds each run's workflow in its own site.
  """
  @spec loads(map() | nil) :: list()
  def loads(actor) do
    workflow =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, actor: actor)
      |> Ash.Query.load(:project)

    named(actor) ++
      [
        :shown_state,
        :ended_on,
        :needs_text,
        :current_step_name,
        :cost,
        :unpriced_calls,
        :site,
        started_by: [:email, :name],
        workflow: workflow
      ]
  end

  defp named(%{site_id: site_id}) when is_binary(site_id), do: [:started_by_text]
  defp named(_master), do: []

  @doc "Keeps the runs every filter in `args` names (see the moduledoc). A filter left out keeps all."
  @spec filter(Ash.Query.t(), map()) :: Ash.Query.t()
  def filter(query, args) do
    query
    |> search(args[:q])
    |> state(args[:state])
    |> project(args[:project_id])
    |> starter(args[:by])
    |> mode(args[:mode])
    |> in_range(args[:range], args[:state])
    |> workflow(args[:workflow_id])
    |> extra(args[:extra])
  end

  @doc "Keeps the runs every word of `text` finds (see the moduledoc)."
  @spec search(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def search(query, text), do: Reads.words(query, text, &word/2)

  defp word(word, query) do
    like = "%" <> Value.escape_like(word) <> "%"

    text =
      Ash.Expr.expr(
        ilike(workflow.name, ^like) or ilike(workflow.project.name, ^like) or
          ilike(started_by_label, ^like) or ilike(started_by.email, ^like)
      )

    case Helpers.run_number(word) do
      nil -> Ash.Query.filter(query, ^text)
      number -> Ash.Query.filter(query, number == ^number or ^text)
    end
  end

  # The states of the row are named too, for the index of the runs that go on (`Run`'s going index).
  defp state(query, word) when word in @now,
    do: Ash.Query.filter(query, state in ^@going and shown_state in ^shown_states(word))

  defp state(query, "sandbox"), do: Ash.Query.filter(query, sandbox == true)

  defp state(query, word) when word in @ended,
    do: Ash.Query.filter(query, shown_state in ^shown_states(word) and not sandbox)

  defp state(query, word) when is_binary(word) do
    case shown_states(word) do
      [] -> query
      shown -> Ash.Query.filter(query, shown_state in ^shown)
    end
  end

  defp state(query, _word), do: query

  defp project(query, id) when is_binary(id) and id != "",
    do: Ash.Query.filter(query, workflow.project_id == ^id)

  defp project(query, _id), do: query

  defp starter(query, word) when is_binary(word) do
    case List.keyfind(starters(), word, 0) do
      {_word, kind} -> Ash.Query.filter(query, started_by_kind == ^kind)
      nil -> query
    end
  end

  defp starter(query, _word), do: query

  defp mode(query, word) when word in @modes do
    mode = String.to_existing_atom(word)
    Ash.Query.filter(query, mode == ^mode)
  end

  defp mode(query, _word), do: query

  defp in_range(query, _range, state) when state in @now, do: query

  defp in_range(query, range, _state) when range in @ranges,
    do: begun(query, since(range, DateTime.utc_now(), zone(query.tenant)))

  defp in_range(query, _range, _state), do: query

  defp begun(query, nil), do: query
  defp begun(query, since), do: Ash.Query.filter(query, inserted_at >= ^since)

  defp workflow(query, id) when is_binary(id) and id != "",
    do: Ash.Query.filter(query, workflow_id == ^id)

  defp workflow(query, _id), do: query

  @doc """
  Hands the query and the values another extension's filters have in the address (`values`, a
  map of the filter's key to its value) to the `"automation:runs:filters"` event; each plugin
  keeps the runs its own key asks for and hands the query on:

      defmodule MyExtension.RunsFilter do
        use MishkaInstaller.Event.Hook, event: "automation:runs:filters", initial: %{priority: 50}

        @impl true
        def call(%{query: query, values: %{"my_extension.channel" => channel}} = data),
          do: {:reply, %{data | query: Ash.Query.filter(query, started_by_label == ^channel)}}

        def call(data), do: {:reply, data}
      end

  The control a person sets it with is a `:filter` part of the page
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`).
  """
  @spec extra(Ash.Query.t(), map() | nil) :: Ash.Query.t()
  def extra(query, values) when is_map(values) and map_size(values) > 0 do
    case MishkaInstaller.Event.Hook.call(@filters_event, %{query: query, values: values}) do
      %{query: %Ash.Query{} = filtered} -> filtered
      _nothing -> query
    end
  end

  def extra(query, _values), do: query

  @typedoc "What the tiles and the heading say, see `tiles/2`."
  @type tiles :: %{
          running: non_neg_integer(),
          waiting: non_neg_integer(),
          soonest_until: DateTime.t() | nil,
          failed: non_neg_integer(),
          failed_workflows: non_neg_integer(),
          well: non_neg_integer(),
          well_share: float() | nil,
          asked: non_neg_integer(),
          sandbox: non_neg_integer(),
          total: non_neg_integer(),
          workflows: non_neg_integer()
        }

  @doc """
  The tiles of the runs `user` reads (every site's for a master on All sites, `site_id` nil) in
  `opts[:range]` (`ranges/0`), of one workflow with `opts[:workflow_id]`: the Runs table's State
  counts (`state_counts/2`) read with the list's own read, as atoms. Runs going now (running, or
  waiting for their own time, as the Workflows list counts them; see `Run.shown_state`), waiting
  for a person and the soonest end of their open cards, both whatever the range, failed and the workflows they failed in,
  finished well (`:well`, a person asked or not) and of those the ones that asked (`:asked`), the
  sandbox runs, all runs (`:total`) and the share that finished well, and the workflows in view.
  A card with no run (a request to raise a workflow's level) is on Decisions, not here.
  """
  @spec tiles(map(), keyword()) :: tiles()
  def tiles(user, opts \\ []) do
    range = range(opts[:range])
    workflow_id = opts[:workflow_id]

    counts =
      Run
      |> Ash.Query.for_read(
        read(user, :list),
        %{range: range, workflow_id: workflow_id},
        Reads.reader(user)
      )
      |> state_counts(%{
        current_user: user,
        filter_values: %{range: range, workflow: workflow_id}
      })

    %{
      running: counts["running"],
      waiting: counts["waiting"],
      soonest_until: counts["soonest_until"],
      failed: counts["failed"],
      failed_workflows: counts["failed_workflows"],
      well: counts["finished"],
      well_share: counts["well_share"],
      asked: counts["asked"],
      sandbox: counts["sandbox"],
      total: counts[""],
      workflows: counts["workflows"]
    }
  end

  # The State filter's words each counted with the filter's own clause (`state/2`), so a tile and
  # the list it filters agree.
  @counted [
    running: "running",
    waiting: "waiting",
    failed: "failed",
    finished: "finished",
    stopped: "stopped",
    sandbox: "sandbox",
    well: "well",
    asked: "asked",
    warned: "warned"
  ]

  @doc """
  The counts of the Runs table's State filter (its `counts`, gervaz's `filter_counts[:state]`),
  read from the table's own read `query`: its other filters, search, project, range and workflow,
  never the State itself, so each tile says how many rows pressing it shows: what goes on now
  (`"running"`, `"waiting"`) whatever the range, the rest within it. Each word of the
  filter by itself (`"running"`, `"waiting"`, `"failed"`, `"finished"`, `"stopped"`, `"sandbox"`,
  `"well"`, `"asked"`, `"warned"`) and every run (`""`), with `"failed_workflows"` (the workflows the failed
  ones are of) and `"soonest_until"` (when the soonest open decision card of the runs waiting for
  a person ends, `Run.card_until`) in one aggregate read, `"well_share"` (finished of all, nil
  with none), and the `"workflows"` in view in a read of its own. `context` is the one the table's `apply` functions get:
  its `current_user` reads, its `filter_values` give the `range` and the `workflow`.

  Emits `[:mishka_cms, :automation_runs, :tiles]` (see the moduledoc).
  """
  @spec state_counts(Ash.Query.t(), map()) :: %{String.t() => term()}
  def state_counts(query, %{current_user: user} = context) do
    values = Map.get(context, :filter_values) || %{}
    range = range(values[:range])
    workflow_id = values[:workflow]

    since = since_of(query)
    failed = Run |> Ash.Query.new() |> state("failed") |> begun(since)

    aggregates = [
      {:all, :count, query: begun(Ash.Query.new(Run), since)},
      {:soonest_until, :min, query: state(Ash.Query.new(Run), "waiting"), field: :card_until},
      {:failed_workflows, :count, query: failed, field: :workflow_id, uniq?: true}
      | Enum.map(@counted, fn {name, word} -> {name, :count, query: counted(word, since)} end)
    ]

    counted =
      query
      |> with_going(since, user)
      |> Ash.Query.unset([:sort, :load])
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    runs =
      Map.new(aggregates, fn aggregate ->
        name = elem(aggregate, 0)
        {name, Map.get(counted, name) || 0}
      end)

    counts =
      @counted
      |> Map.new(fn {name, word} -> {word, runs[name]} end)
      |> Map.merge(%{
        "" => runs.all,
        "failed_workflows" => runs.failed_workflows,
        "well_share" => if(runs.all > 0, do: runs.finished / runs.all),
        "soonest_until" => counted[:soonest_until],
        "workflows" => workflows(user, workflow_id)
      })

    :telemetry.execute(
      @tiles_event,
      %{running: runs.running, waiting: runs.waiting, total: runs.all},
      %{range: range, site_id: user.site_id}
    )

    counts
  end

  defp since_of(%{arguments: %{range: range}, tenant: tenant}) when range in @ranges,
    do: since(range, DateTime.utc_now(), zone(tenant))

  defp since_of(_every_time), do: nil

  defp counted(word, _since) when word in @now, do: state(Ash.Query.new(Run), word)
  defp counted(word, since), do: Run |> Ash.Query.new() |> state(word) |> begun(since)

  # The list's read `query` with every filter but its range, for the runs of the range and those
  # that go on: one read counts both.
  defp with_going(query, nil, _user), do: query

  defp with_going(query, since, user) do
    Run
    |> Ash.Query.for_read(
      query.action.name,
      Map.delete(query.arguments, :range),
      Reads.reader(user)
    )
    |> Ash.Query.filter(inserted_at >= ^since or state in ^@going)
  end

  @doc """
  The run counts of the tiles, for the runs `user` reads (every site's for a master on All sites)
  in `range` (`ranges/0`), of one workflow when `workflow_id` is given: `:running` and `:waiting` (for
  a person) now, whatever the range, `:total`, `:failed` and `:failed_workflows` (sandbox runs aside, as in every way a run ended), `:well` (finished with no warning, a person asked or not,
  as the Finished filter keeps them), `:asked` (finished after asking a person, the shown state
  `:asked`), `:sandbox` (every sandbox run, however it ended, as the Sandbox filter keeps them), and `:well_share` (`:well` of `:total`, nil with none). One aggregate
  read of the runs of the range and those still going, never the whole history (the runs'
  `(site_id, inserted_at)` and `(site_id, state)` indexes); the Overview reads its band from it.
  """
  @spec run_counts(map(), String.t(), String.t() | nil) ::
          %{atom() => non_neg_integer() | float() | nil}
  def run_counts(user, range, workflow_id \\ nil) do
    since = since(range(range), DateTime.utc_now(), zone(user.site_id))
    in_range = Run |> Ash.Query.filter(inserted_at >= ^since) |> workflow(workflow_id)
    real = Ash.Query.filter(in_range, not sandbox)
    failed = Ash.Query.filter(real, state == :failed)
    well = Ash.Query.filter(real, state == :succeeded and not warned)

    aggregates = [
      {:running, :count, query: Run |> state("running") |> workflow(workflow_id)},
      {:waiting, :count, query: Run |> state("waiting") |> workflow(workflow_id)},
      {:total, :count, query: in_range},
      {:failed, :count, query: failed},
      {:failed_workflows, :count, query: failed, field: :workflow_id, uniq?: true},
      {:well, :count, query: well},
      {:asked, :count, query: Ash.Query.filter(well, asked)},
      {:sandbox, :count, query: Ash.Query.filter(in_range, sandbox)}
    ]

    counts =
      Run
      |> Ash.Query.for_read(read(user, :list), %{}, Reads.reader(user))
      |> Ash.Query.unset([:sort, :load])
      |> Ash.Query.filter(inserted_at >= ^since or state in ^@going)
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    runs = Map.new(aggregates, fn {name, _kind, _opts} -> {name, Map.get(counts, name) || 0} end)
    Map.put(runs, :well_share, if(runs.total > 0, do: runs.well / runs.total))
  end

  @doc """
  The open decision cards `user` reads (every site's for a master on All sites) through `read`
  of `MishkaAutomation.Wait`: `:cards` (every card of the site) or `:deck_waiting` (only those the
  reader may answer, the Overview's and the Control room's): `:waiting` (how many) and
  `:soonest_until` (the soonest end of the ones that have one, nil when none has), `:runs` (how
  many runs they come from) and `:outside` (how many of them no run asked, such as a call through
  the MCP hub or a request to share a note). Counted as every number of waiting cards is
  (`MishkaAutomation.Decisions.Audience.open_cards/0`). One aggregate read. `opts`:

    * `:workflow_id` - only the cards of that workflow's runs.
  """
  @spec cards(map(), atom(), keyword()) :: %{
          waiting: non_neg_integer(),
          soonest_until: DateTime.t() | nil,
          runs: non_neg_integer(),
          outside: non_neg_integer()
        }
  def cards(user, read, opts \\ []) do
    counts =
      Wait
      |> Ash.Query.for_read(read, %{}, Reads.reader(user))
      |> Ash.Query.unset([:sort])
      |> Ash.Query.filter(^Audience.open_cards())
      |> card_workflow(opts[:workflow_id])
      |> Ash.aggregate(
        [
          {:waiting, :count},
          {:soonest_until, :min, field: :until},
          {:runs, :count, field: :run_id, uniq?: true},
          {:outside, :count, query: Ash.Query.filter(Wait, is_nil(run_id))}
        ],
        Reads.reader(user)
      )
      |> Reads.counted()

    %{
      waiting: Map.get(counts, :waiting) || 0,
      soonest_until: Map.get(counts, :soonest_until),
      runs: Map.get(counts, :runs) || 0,
      outside: Map.get(counts, :outside) || 0
    }
  end

  defp card_workflow(query, id) when is_binary(id),
    do: Ash.Query.filter(query, run.workflow_id == ^id)

  defp card_workflow(query, _id), do: query

  defp workflows(_user, workflow_id) when is_binary(workflow_id), do: 1

  defp workflows(user, _workflow_id) do
    Workflow
    |> Ash.Query.for_read(read(user, :lanes), %{}, Reads.reader(user))
    |> Ash.Query.unset([:load])
    |> Ash.Query.filter(state != :archived)
    |> Ash.count(Reads.reader(user))
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  @doc "The read of `resource`'s list for `user`: `own` on one site, its master read on every site."
  @spec read(map(), atom()) :: atom()
  def read(%{site_id: nil}, :list), do: :master_list
  def read(%{site_id: nil}, :export), do: :master_export
  def read(%{site_id: nil}, :lanes), do: :master_list
  def read(_user, own), do: own
end
