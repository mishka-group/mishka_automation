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
      today, the last 24 hours, the last 7 or 30 days)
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

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.{Run, Wait, Workflow}
  alias MishkaAutomation.Run.Helpers
  alias MishkaAutomation.Settings.Features

  @states %{
    "running" => [:run, :timer],
    "waiting" => [:wait],
    "failed" => [:fail],
    "finished" => [:ok, :asked],
    "stopped" => [:stopped],
    "skipped" => [:skipped],
    # The Sandbox filter keeps every sandbox run, however it ended (`state/2`), not this shown state.
    "sandbox" => [:sandbox],
    # Track C: One workflow's Runs tab keeps the two ways of finishing apart (#56).
    "well" => [:ok],
    "asked" => [:asked]
  }

  @state_order ~w(running waiting failed finished stopped skipped sandbox)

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

  @doc """
  When `range` starts, in UTC: for `today` the midnight that began `now`'s day in `zone` (the
  site's, `zone/1`); for `24h` the start of the clock hour 23 hours before `now`'s in `zone`, the
  first of the 24 hourly bars of the Overview's pulse; seven and thirty days before `now` for
  `week` and `month`.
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
        :current_step_name,
        :site,
        started_by: [:email, :name],
        workflow: workflow,
        version: [:definition]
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
    |> in_range(args[:range])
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

  defp state(query, "sandbox"), do: Ash.Query.filter(query, sandbox == true)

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

  defp in_range(query, range) when range in @ranges do
    since = since(range, DateTime.utc_now(), zone(query.tenant))
    Ash.Query.filter(query, inserted_at >= ^since)
  end

  defp in_range(query, _range), do: query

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
  The tiles of the runs `user` reads (every site's for a master on All sites, `site_id` nil):
  runs going now (running, or waiting for their own time, as the Workflows list counts them; see
  `Run.shown_state`), and in `opts[:range]` the runs waiting for a person (the ones the Waiting
  filter keeps, so the tile and its list agree) and the soonest end of their open cards, the
  failed runs and the workflows they failed in, the runs that finished well and their share of
  all, those of them that asked a person, the sandbox runs and all runs; and the workflows in
  view. A card with no run (a request to raise a workflow's level) is on Decisions, not here.
  `opts[:workflow_id]` keeps them to one workflow. Three reads, whatever the number of runs.
  """
  @spec tiles(map(), keyword()) :: tiles()
  def tiles(user, opts \\ []) do
    range = range(opts[:range])
    workflow_id = opts[:workflow_id]
    since = since(range, DateTime.utc_now(), zone(user.site_id))

    runs = run_counts(user, range, workflow_id)
    %{soonest_until: soonest_until} = cards(user, :cards, workflow_id: workflow_id, since: since)
    total = runs.total

    tiles =
      runs
      |> Map.put(:soonest_until, soonest_until)
      |> Map.put(:workflows, workflows(user, workflow_id))

    :telemetry.execute(
      @tiles_event,
      %{running: tiles.running, waiting: tiles.waiting, total: total},
      %{range: range, site_id: user.site_id}
    )

    tiles
  end

  @doc """
  The run counts of the tiles, for the runs `user` reads (every site's for a master on All sites)
  in `range` (`ranges/0`), of one workflow when `workflow_id` is given: `:running` (now, whatever
  the range), `:waiting` (waiting for a person, as the Waiting filter keeps them), `:total`, `:failed`, `:failed_workflows`, `:well` (finished, a person asked or not,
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
    failed = Ash.Query.filter(in_range, state == :failed)

    aggregates = [
      {:running, :count,
       query: Run |> Ash.Query.filter(shown_state in [:run, :timer]) |> workflow(workflow_id)},
      {:waiting, :count, query: Ash.Query.filter(in_range, shown_state == :wait)},
      {:total, :count, query: in_range},
      {:failed, :count, query: failed},
      {:failed_workflows, :count, query: failed, field: :workflow_id, uniq?: true},
      {:well, :count, query: Ash.Query.filter(in_range, state == :succeeded and not sandbox)},
      {:asked, :count,
       query: Ash.Query.filter(in_range, state == :succeeded and asked and not sandbox)},
      {:sandbox, :count, query: Ash.Query.filter(in_range, sandbox)}
    ]

    counts =
      Run
      |> Ash.Query.for_read(read(user, :list), %{}, Reads.reader(user))
      |> Ash.Query.unset([:sort, :load])
      |> Ash.Query.filter(inserted_at >= ^since or state in [:queued, :running, :waiting])
      |> Ash.aggregate(aggregates, Reads.reader(user))
      |> Reads.counted()

    runs = Map.new(aggregates, fn {name, _kind, _opts} -> {name, Map.get(counts, name) || 0} end)
    Map.put(runs, :well_share, if(runs.total > 0, do: runs.well / runs.total))
  end

  @doc """
  The open decision cards `user` reads (every site's for a master on All sites) through `read`
  of `MishkaAutomation.Wait`: `:cards` (every card of the site) or `:deck_waiting` (only those the
  reader may answer, the Overview's and the Control room's): `:waiting` (how many) and
  `:soonest_until` (the soonest end of the ones that have one, nil when none has). One aggregate
  read. `opts`:

    * `:workflow_id` - only the cards of that workflow's runs;
    * `:since` - only the cards of runs started since then and waiting, the Runs page's tile;
      a card with no run (a level card) is left out.
  """
  @spec cards(map(), atom(), keyword()) :: %{
          waiting: non_neg_integer(),
          soonest_until: DateTime.t() | nil
        }
  def cards(user, read, opts \\ []) do
    counts =
      Wait
      |> Ash.Query.for_read(read, %{}, Reads.reader(user))
      |> Ash.Query.unset([:sort])
      |> Ash.Query.filter(kind == :decision and state == :open)
      |> card_workflow(opts[:workflow_id])
      |> card_since(opts[:since])
      |> Ash.aggregate(
        [{:waiting, :count}, {:soonest_until, :min, field: :until}],
        Reads.reader(user)
      )
      |> Reads.counted()

    %{waiting: Map.get(counts, :waiting) || 0, soonest_until: Map.get(counts, :soonest_until)}
  end

  defp card_workflow(query, id) when is_binary(id),
    do: Ash.Query.filter(query, run.workflow_id == ^id)

  defp card_workflow(query, _id), do: query

  defp card_since(query, %DateTime{} = since),
    do:
      Ash.Query.filter(
        query,
        not is_nil(run_id) and run.state == :waiting and run.inserted_at >= ^since
      )

  defp card_since(query, _since), do: query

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
  def read(%{site_id: nil}, :lanes), do: :master_read
  def read(_user, own), do: own
end
