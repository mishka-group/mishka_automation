# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Taps do
  @moduledoc """
  How a CMS event reaches the triggers that listen on it (#144): one tap, a mishka_installer plugin
  made at run time, on each event at least one active trigger names, and nothing on any other.

  ## The listened set

  This node keeps, in an ETS table read by every process, which sites listen on which event: the
  event triggers that are on, not removed, of a workflow that is live (the Trigger's `:listened`
  read). It changes when one of them changes:

    * a trigger is added, edited, switched, removed or brought back, or a publish moves the
      builder's rows (`MishkaAutomation.Resources.Notifiers.ListenedEvents` on the Trigger);
    * a workflow is published, paused, archived, restored or deleted (the same notifier on the
      Workflow).

  The notifier reads the site's set once, after the commit, in the process that made the change,
  and broadcasts it on `MishkaCmsCore.PubSub` (`sync/1`), so every node of a cluster keeps the same
  set. When a node starts, the Trigger's `:listen_all` (`@reboot`) reads every site's set in one
  query (`sync_all/0`); a node that starts later asks the others for theirs.

  The table is the application's (`table/0`), not this server's: a tap runs in the process that
  fired the event, and a `before_*` event refuses the write when one of its plugins raises, so a
  tap must find its table while this server is down. A server that starts again puts every site's
  set again from the table.

  ## Any way

  A trigger on an "any way" key (`"cms_core:media:any_create"`,
  `MishkaAutomation.Triggers.Events`) taps every event that key covers
  (`MishkaAutomation.Triggers.Events.covers/1`): the table keeps, for each tapped event and site,
  the trigger keys it reaches, so `after_master_form_upload` reaches the triggers on itself and on
  `any_create`, each key one `:listening` read. A write fires one `after_<action>` event, so a
  trigger starts once for it. When Discovery scans again the sites' sets are put again, so a key
  covers the actions the code has now.

  ## The taps

  When the first site starts listening on an event, the event gets a tap: a module made at run
  time (`tap_module/1`) whose `call/2` is `heard/3`, registered and started on the event through
  `MishkaInstaller.Event.Event`, so the event's compiled chain calls it. When the last site stops,
  the tap is unregistered. An event nobody listens on keeps its compiled chain as it was, or no
  module at all. Only an event some code fires, or an extension described
  (`MishkaAutomation.Triggers.Events.known?/1`), gets a tap.

  A tap module exists only in the memory of a node. Every node that hears a tap registered makes
  its own copy and recompiles the event, so the event never waits on a module it cannot load;
  when the installer drops a tap whose module a restarted node no longer has, a node that still
  listens registers it again. Each tap is registered `ephemeral: true`
  (`MishkaInstaller.Event.Event.ephemeral?/1`), so a node that starts after a stop or a crash
  drops the taps it no longer holds with a debug line, not a warning, and taps again what its
  sites listen on.

  ## Hearing an event

  `heard/3` runs in the process that fired the event and answers its data unchanged, unless a
  workflow of the site answers the event (below). It costs one
  ETS lookup for a site with no trigger on the event, and reads nothing. For a listening site it
  checks the site's switch (`MishkaAutomation.Settings.Switch.on?/1`, the settings cache), then
  hands the event to a task (`MishkaAutomation.Triggers.Events.heard/3`, the `:listening` read and
  one `:hear` job per trigger whose "Only when" holds), so the caller never waits. The tasks run
  under one `Task.Supervisor` with at most `:tasks` children (500); over that the event is dropped
  with a warning.

  ## An event that is answered

  A site's row says when one of its triggers answers the event (`MishkaAutomation.Triggers.Events`,
  "An event that waits for an answer"). `heard/3` then waits for that workflow's answer, in the
  process that fired the event, and gives back the data as it was answered
  (`MishkaAutomation.Triggers.Answer`, with its own time, fallback and telemetry event). When two
  triggers answer one event the older one is asked (`answering/2`). A site whose switch is off is
  not asked, and a run's depth stops nothing here, since an answering run changes nothing.

  ## Linked memories

  A site's set also holds `"knowledge:<source key>"` for each linked system its memories use
  (`MishkaAutomation.Knowledge.Follow`), which covers the source resource's `after_save` and
  destroy events. A tap hands those keys to `MishkaAutomation.Knowledge.Follow.heard/3` in a task
  of its own, whatever the site's switch and a run's depth: it starts no run.

  ## Loops

  An event a workflow run caused carries the run's origin in its `meta`
  (`MishkaAutomation.Engine.Origin`, put there by the core's notifier and before hook from the
  write's Ash context). With no origin, a person's own edit, the event goes on as above. With
  one, a listening site first checks the chain's depth, one read of the settings cache: a run it
  would start deeper than the site's `runs.event_depth` (3) starts nothing, said once
  (`Origin.stopped/1`, outcome `:too_deep`). Otherwise the origin goes on with the event to every
  trigger, where a trigger of the run's own workflow is skipped
  (`MishkaAutomation.Resources.Actions.Fire`) and any other starts one level deeper.

  A step that calls the site's own API is seen too: the call carries the run's origin, signed, and
  the change it makes hands it on (`MishkaAutomation.Hooks.ApiOrigin`). What it does not stop: a
  call that comes back through another server, or to an address of an extension that does not read
  the origin. That starts a new chain at depth 0; the per-minute limit of a workflow's starts
  still slows it.

  ## Options

  `config :mishka_automation, #{inspect(__MODULE__)}, tasks: 500`.

  ## Telemetry

    * `[:mishka_cms, :automation_tap, :heard]` once for each event a tap heard, with the
      measurement `:queued` (the `:hear` jobs queued) and the metadata `:event`, `:site_id` and
      `:outcome`: `:no_site`, `:not_listening`, `:followed` (only a linked memory listens,
      `MishkaAutomation.Knowledge.Follow`), `:off` (the site's Automation is off), `:too_deep`
      (a run's change that would start a run past the site's chain depth), `:queued`
      (from the task, once it ended) or `:dropped` (the tasks were full).
    * `[:mishka_cms, :automation_tap, :synced]` after this node took a site's set, with the
      measurement `:events` and the metadata `:site_id`.
    * `[:mishka_cms, :automation_tap, :tapped]` when this node added a tap, and
      `[:mishka_cms, :automation_tap, :untapped]` when it removed one, with the metadata `:event`
      and `:outcome` (`:ok`, `:unknown` for an event nothing fires, or `:error`).
  """

  use GenServer

  require Logger

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.Follow
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Trigger
  alias MishkaAutomation.Triggers.{Answer, Events}
  alias MishkaInstaller.Event.{Event, EventHandler}

  @table __MODULE__
  @tasks MishkaAutomation.Triggers.Taps.Tasks
  @topic "automation:taps"
  @pubsub MishkaCmsCore.PubSub
  @engine %{private: %{ash_oban?: true}}
  @prefix "Elixir.MishkaAutomation.Triggers.Taps.Tap"
  @heard [:mishka_cms, :automation_tap, :heard]
  @synced [:mishka_cms, :automation_tap, :synced]
  @tapped [:mishka_cms, :automation_tap, :tapped]
  @untapped [:mishka_cms, :automation_tap, :untapped]

  @typedoc """
  The events one site listens on, each with how its triggers take it: in the background, or
  answered by one of them inside the action that asks (`MishkaAutomation.Triggers.Answer`).
  """
  @type events :: %{String.t() => :background | {:answer, Answer.spec()}}

  @doc "The telemetry event of an event a tap heard, see the moduledoc."
  @spec heard_event() :: [atom()]
  def heard_event, do: @heard

  @doc "The telemetry event of a site's set taken by this node, see the moduledoc."
  @spec synced_event() :: [atom()]
  def synced_event, do: @synced

  @doc "The telemetry events of a tap added and removed, see the moduledoc."
  @spec tap_events() :: [[atom()]]
  def tap_events, do: [@tapped, @untapped]

  @doc "The children `MishkaAutomation.Application` starts: the tasks' supervisor and the server."
  @spec children() :: [Supervisor.child_spec() | module() | {module(), keyword()}]
  def children,
    do: [{Task.Supervisor, name: @tasks, max_children: option(:tasks, 500)}, __MODULE__]

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Makes the table of the listened set, owned by the calling process:
  `MishkaAutomation.Application.start/2`, whose process lives as long as the application.
  """
  @spec table() :: :ok
  def table do
    :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
    :ok
  end

  @doc "Whether `site_id` has an active trigger that `event` reaches, on this node. One ETS lookup."
  @spec listening?(String.t(), String.t()) :: boolean()
  def listening?(event, site_id), do: :ets.member(@table, {event, site_id})

  @doc """
  The trigger keys of `site_id` that `event` reaches, on this node (see "Any way"): `[event]` for
  a trigger on the event itself, an "any way" key that covers it, both, or `[]`. One ETS lookup.
  """
  @spec reaches(String.t(), String.t()) :: [String.t()]
  def reaches(event, site_id) do
    {keys, _answering} = listeners(event, site_id)
    keys
  end

  @doc "The trigger of `site_id` that answers `event`, on this node, or nil. One ETS lookup."
  @spec answering(String.t(), String.t()) :: Answer.spec() | nil
  def answering(event, site_id) do
    {_keys, answering} = listeners(event, site_id)
    answering
  end

  defp listeners(event, site_id) do
    case :ets.lookup(@table, {event, site_id}) do
      [{_key, keys, answering}] -> {keys, answering}
      [] -> {[], nil}
    end
  end

  @doc """
  The module of `event`'s tap. It exists only while the event is tapped. Its name is an atom, so
  it is asked only for an event the code fires (`MishkaAutomation.Triggers.Events.known?/1`): the
  names are as many as the events, never one per typed name.
  """
  @spec tap_module(String.t()) :: module()
  # sobelow_skip ["DOS.ModuleConcat"]
  def tap_module(event),
    do: Module.concat(__MODULE__, "Tap" <> Base.encode16(:crypto.hash(:sha256, event)))

  @doc "Whether `event` has a tap registered with the installer. `false` for an unknown event."
  @spec tapped?(String.t()) :: boolean()
  def tapped?(event),
    do:
      (Events.known?(event) or Follow.event?(event)) and
        not is_nil(Event.get(:name, tap_module(event)))

  @doc """
  The events `site_id` listens on: its event triggers that are on, not removed, of a live
  workflow, and the linked sources of its memories (`MishkaAutomation.Knowledge.Follow`). Two
  queries.
  """
  @spec listened(String.t()) :: events()
  def listened(site_id) do
    Trigger
    |> Ash.Query.for_read(:listened)
    |> Ash.read!(tenant: site_id, context: @engine)
    |> taken()
    |> Map.merge(Follow.listened(site_id))
  end

  # How the triggers `rows` take each event they name; the oldest of two that answer one.
  defp taken(rows) do
    Enum.reduce(rows, %{}, fn row, taken ->
      Map.update(taken, row.settings["event"], how(row), &either(&1, how(row)))
    end)
  end

  defp either({:answer, one}, {:answer, other}), do: {:answer, older(one, other)}
  defp either({:answer, _spec} = answers, :background), do: answers
  defp either(:background, how), do: how

  defp how(%{settings: %{"delivery" => "answer", "event" => event}} = trigger) do
    case Events.answer(event) do
      nil -> :background
      answer -> {:answer, Answer.spec(trigger, answer)}
    end
  end

  defp how(_trigger), do: :background

  @doc """
  Reads `site_id`'s set (`listened/1`) and hands it to every node, which add and remove their taps
  to match. The node's own server takes it after the call returns: wait on `synced_event/0`.
  """
  @spec sync(String.t()) :: :ok
  def sync(site_id) when is_binary(site_id), do: put(site_id, listened(site_id))

  @doc """
  Hands every node `events` as `site_id`'s whole set (`%{}` forgets the site), which they add and
  remove their taps to match, as `sync/1` does with the set it read.
  """
  @spec put(String.t(), events()) :: :ok
  def put(site_id, events),
    do: Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_taps, :site, site_id, events})

  @doc "Reads every site's set in two queries and hands them to every node, as when a node starts."
  @spec sync_all() :: :ok
  def sync_all do
    by_site =
      Trigger
      |> Ash.Query.for_read(:listened)
      |> Ash.read!(context: @engine)
      |> Enum.group_by(& &1.site_id)
      |> Map.new(fn {site_id, rows} -> {site_id, taken(rows)} end)
      |> Map.merge(Follow.listened_all(), fn _site_id, triggers, linked ->
        Map.merge(triggers, linked)
      end)

    Phoenix.PubSub.broadcast(@pubsub, @topic, {:automation_taps, :all, by_site})
  end

  @doc """
  What a tap runs when its event fires (see "Hearing an event"): answers `{:reply, data}` with the
  data unchanged, whatever happens, or as a workflow of the site answered it.
  """
  @spec heard(String.t(), term(), map() | nil) :: {:reply, term()}
  def heard(event, data, meta) do
    case Events.site_id(data, meta) do
      nil ->
        told(event, nil, :no_site, 0)
        {:reply, data}

      site_id ->
        {keys, answering} = listeners(event, site_id)
        hear(keys, answering, event, site_id, data, meta)
        {:reply, answered(answering, event, site_id, data, meta)}
    end
  end

  defp hear([], nil, event, site_id, _data, _meta),
    do: told(event, site_id, :not_listening, 0)

  defp hear([], _answering, _event, _site_id, _data, _meta), do: :ok

  defp hear(keys, _answering, event, site_id, data, meta) do
    {linked, own} = Enum.split_with(keys, &Follow.key?/1)
    followed(linked, event, site_id, data)
    switched_on(own, event, site_id, data, meta)
  end

  defp answered(nil, _event, _site_id, data, _meta), do: data

  defp answered(answering, event, site_id, data, meta) do
    case Switch.on?(site_id) do
      false -> data
      true -> Answer.ask(event, site_id, answering, data, meta)
    end
  end

  # A linked memory follows its records whatever the site's Automation switch and a run's chain
  # depth say: it starts no run, it only marks an index stale.
  defp followed([], _event, _site_id, _data), do: :ok

  defp followed(keys, event, site_id, data) do
    case Task.Supervisor.start_child(@tasks, fn -> Follow.heard(keys, data, site_id) end) do
      {:ok, _pid} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "automation: #{event} on site #{site_id} was not followed: #{Raised.kinds(reason)}"
        )

        :ok
    end
  end

  defp switched_on([], event, site_id, _data, _meta), do: told(event, site_id, :followed, 0)

  defp switched_on(keys, event, site_id, data, meta) do
    case Switch.on?(site_id) do
      false -> told(event, site_id, :off, 0)
      true -> deep_enough(keys, event, site_id, data, {Origin.of_meta(meta), meta})
    end
  end

  defp deep_enough(keys, event, site_id, data, {nil, meta}),
    do: hand_over(keys, event, site_id, data, meta)

  defp deep_enough(keys, event, site_id, data, {origin, meta}) do
    case Origin.too_deep(origin, Origin.limit(site_id)) do
      :ok ->
        hand_over(keys, event, site_id, data, meta)

      {:too_deep, depth, limit} ->
        MishkaAutomation.Triggers.DeepStops.count(site_id, event)

        Origin.stopped(%{
          site_id: site_id,
          event: event,
          origin: origin,
          depth: depth,
          limit: limit,
          reason: :too_deep
        })

        told(event, site_id, :too_deep, 0)
    end
  end

  defp hand_over(keys, event, site_id, data, meta) do
    meta = %{site_id: site_id, origin: Origin.of_meta(meta), actor: meta[:actor]}

    task = fn ->
      queued = Enum.sum_by(keys, &Events.heard(&1, data, meta))
      told(event, site_id, :queued, queued)
    end

    case Task.Supervisor.start_child(@tasks, task) do
      {:ok, _pid} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "automation: #{event} on site #{site_id} was dropped: #{Raised.kinds(reason)}"
        )

        told(event, site_id, :dropped, 0)
    end
  end

  defp told(event, site_id, outcome, queued),
    do:
      :telemetry.execute(@heard, %{queued: queued}, %{
        event: event,
        site_id: site_id,
        outcome: outcome
      })

  @impl true
  def init(_opts) do
    Phoenix.PubSub.subscribe(@pubsub, @topic)
    MishkaInstaller.subscribe("event")

    :telemetry.attach(
      {__MODULE__, self()},
      [:mishka_installer, :event, :discovery, :stop],
      &__MODULE__.rediscovered/4,
      self()
    )

    {:ok, %{sites: %{}, covered: %{}, events: %{}}, {:continue, :kept}}
  end

  @doc false
  def rediscovered(_event, _measurements, _metadata, server), do: send(server, :rediscovered)

  @impl true
  def handle_continue(:kept, state) do
    new_state =
      @table
      |> :ets.match({{:site, :"$1"}, :"$2"})
      |> Enum.reduce(state, fn [site_id, events], acc -> put_site(acc, site_id, events) end)

    Phoenix.PubSub.broadcast_from(@pubsub, self(), @topic, {:automation_taps, :ask})
    {:noreply, new_state}
  end

  @impl true
  def handle_info({:automation_taps, :site, site_id, events}, state) do
    new_state = put_site(state, site_id, events)
    {:noreply, new_state}
  end

  def handle_info({:automation_taps, :all, by_site}, state) do
    sites = Map.keys(state.sites) ++ Map.keys(by_site)

    new_state =
      sites
      |> Enum.uniq()
      |> Enum.reduce(state, &put_site(&2, &1, Map.get(by_site, &1, %{})))

    {:noreply, new_state}
  end

  def handle_info({:automation_taps, :ask}, %{sites: sites} = state) when sites != %{} do
    Phoenix.PubSub.broadcast_from(@pubsub, self(), @topic, {:automation_taps, :answer, sites})
    {:noreply, state}
  end

  def handle_info({:automation_taps, :answer, by_site}, %{sites: sites} = state)
      when sites == %{} do
    new_state =
      Enum.reduce(by_site, state, fn {site_id, events}, acc -> put_site(acc, site_id, events) end)

    {:noreply, new_state}
  end

  def handle_info(%{channel: "event", status: status, data: %{name: name, event: event}}, state)
      when is_atom(name) and is_binary(event) do
    case tap_of?(name, event) do
      true -> heal(status, name, event, Map.has_key?(state.events, event))
      false -> :ok
    end

    {:noreply, state}
  end

  def handle_info(:rediscovered, state) do
    new_state =
      Enum.reduce(state.sites, state, fn {site_id, events}, acc ->
        put_site(acc, site_id, events)
      end)

    {:noreply, new_state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp tap_of?(name, event),
    do: String.starts_with?(Atom.to_string(name), @prefix) and tap_module(event) == name

  defp heal(:unregister, _name, event, true), do: tap(event)

  defp heal(status, name, event, _listening?)
       when status in [:register, :start, :restart, :enable] do
    case Code.ensure_loaded?(name) do
      true ->
        :ok

      false ->
        define(name, event)
        EventHandler.do_compile(event, :automation_tap)
    end
  end

  defp heal(_status, _name, _event, _listening?), do: :ok

  defp put_site(state, site_id, events) do
    old = Map.get(state.covered, site_id, %{})
    covered = cover(events)

    for {event, {keys, answering}} <- covered,
        do: :ets.insert(@table, {{event, site_id}, keys, answering})

    for {event, _listeners} <- old,
        not is_map_key(covered, event),
        do: :ets.delete(@table, {event, site_id})

    counts =
      state.events
      |> drop_site(Map.keys(old), site_id)
      |> add_site(Map.keys(covered), site_id)

    for event <- Map.keys(state.events), not is_map_key(counts, event), do: untap(event)

    for event <- Map.keys(covered),
        not is_map_key(state.events, event) or not tapped?(event),
        do: tap(event)

    :telemetry.execute(@synced, %{events: map_size(events)}, %{site_id: site_id})

    new_state =
      case events == %{} do
        true ->
          :ets.delete(@table, {:site, site_id})

          %{
            state
            | sites: Map.delete(state.sites, site_id),
              covered: Map.delete(state.covered, site_id)
          }

        false ->
          :ets.insert(@table, {{:site, site_id}, events})

          %{
            state
            | sites: Map.put(state.sites, site_id, events),
              covered: Map.put(state.covered, site_id, covered)
          }
      end

    Map.merge(new_state, %{events: counts, released: false})
  end

  defp cover(events) do
    for {key, how} <- Enum.sort_by(events, &elem(&1, 0)),
        event <- covers(key),
        reduce: %{} do
      covered -> Map.put(covered, event, covered |> Map.get(event, {[], nil}) |> also(key, how))
    end
  end

  defp also({keys, answering}, key, :background), do: {keys ++ [key], answering}
  defp also({keys, nil}, _key, {:answer, spec}), do: {keys, spec}
  defp also({keys, spec}, _key, {:answer, other}), do: {keys, older(spec, other)}

  defp older(one, other) do
    case DateTime.compare(one.since, other.since) do
      :eq -> Enum.min_by([one, other], & &1.trigger_id)
      :lt -> one
      :gt -> other
    end
  end

  defp covers(key) do
    case Follow.key?(key) do
      true -> Follow.covers(key)
      false -> Events.covers(key)
    end
  end

  defp drop_site(counts, events, site_id) do
    Enum.reduce(events, counts, fn event, acc ->
      left = acc |> Map.get(event, MapSet.new()) |> MapSet.delete(site_id)

      case MapSet.size(left) do
        0 -> Map.delete(acc, event)
        _some -> Map.put(acc, event, left)
      end
    end)
  end

  defp add_site(counts, events, site_id) do
    Enum.reduce(events, counts, fn event, acc ->
      Map.update(acc, event, MapSet.new([site_id]), &MapSet.put(&1, site_id))
    end)
  end

  defp tap(event) do
    outcome =
      case Events.known?(event) or Follow.event?(event) do
        true -> register(tap_module(event), event)
        false -> :unknown
      end

    :telemetry.execute(@tapped, %{}, %{event: event, outcome: outcome})
  end

  defp register(module, event) do
    define(module, event)

    with {:ok, plugin} <- Event.register(module, event, %{priority: 90, ephemeral: true}),
         :ok <- started(plugin) do
      :ok
    else
      error ->
        Logger.warning("automation: could not tap #{event}: #{Raised.kinds(error)}")
        :error
    end
  end

  defp started(%{status: :registered, name: name}) do
    case Event.start(:name, name, false) do
      {:ok, _plugin} -> :ok
      error -> error
    end
  end

  defp started(_plugin), do: :ok

  defp untap(event) do
    outcome =
      case Event.get(:name, tap_module(event)) do
        nil ->
          :ok

        _plugin ->
          case Event.unregister(:name, tap_module(event), false) do
            {:ok, _plugin} -> :ok
            _error -> :error
          end
      end

    :telemetry.execute(@untapped, %{}, %{event: event, outcome: outcome})
  end

  defp define(module, event) do
    case Code.ensure_loaded?(module) do
      true ->
        :ok

      false ->
        config = [
          app: :mishka_automation,
          __plugin__: module,
          __event__: event,
          __initial__: %{priority: 90},
          __queue__: false,
          __checking__: 1000
        ]

        Module.create(
          module,
          quote do
            @moduledoc false
            def config, do: unquote(Macro.escape(config))
            def config(key), do: Keyword.get(config(), key)

            def call(data, meta),
              do: MishkaAutomation.Triggers.Taps.heard(unquote(event), data, meta)
          end,
          Macro.Env.location(__ENV__)
        )

        :ok
    end
  end

  defp option(key, default),
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
end
