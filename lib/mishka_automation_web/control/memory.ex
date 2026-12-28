# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Memory do
  @moduledoc """
  The Control room's Memory runs part (#142, ADR 0017), drawn only where memory runs are on: for
  a site's admin (or a master in one picked site) when a master turned them on for the site; for
  a master on All sites when any site has them.

    * **Vital signs**: the runs in flight against the site's cap, the starts of the last second,
      the last minute's ended (with its p50 and p99 run time), failed and refused, and the site's memory state. Every node sends its
      own numbers each second (`MishkaAutomation.Memory.Level`); the part keeps each node's last
      and adds them up, dropping a node not heard for five seconds.
    * **The site's controls** (a site in scope only; a master on All sites picks one first):
      Pause memory runs on this site, Move them to durable runs, Turn them on again, Stop
      everything in flight, and Limits (Settings). Each asks why first, and is kept as a
      `MishkaAutomation.MemoryAction` row (`MishkaAutomation.control_site_memory/3`); a state
      change offers Undo.
    * **The servers** (a master's only, the Servers tab, `MishkaAutomationWeb.Control.MemoryNodes`):
      each server's numbers, and the presses to stop it taking memory runs, take them again, or
      cancel everything in flight on it.
    * **The memory workflows**: a gervaz table (`MishkaAutomation.MemoryWorkflow`,
      `MishkaAutomationWeb.Templates.MemoryRows`) whose row controls come here as
      `"memory_press"` and act through the workflow's `:control_memory` (a master on All sites
      through `:master_control_memory`). Each row's numbers are a
      `MishkaAutomationWeb.Control.MemoryNumbers` this part updates each second.

  The part follows the sites that may run memory (`MishkaAutomation.Memory.sites_key/0`): a site
  taken off the list in another tab hides the part, or its rows, at once.

  The Control room calls `attach/1` in `mount/3`, hands every `"memory_"` event to `event/3`, and
  draws `part/1`. The part's messages (the numbers, a press seen on another page, an Undo) are
  answered by its own `handle_info` hook and never reach the page.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, send_update: 2]

  alias MishkaAutomation.{Memory, MemoryWorkflow, Topics, Workflow}
  alias MishkaAutomation.Memory.{Control, Nodes, Stats}
  alias MishkaAutomation.Settings.{Defaults, Store}
  alias MishkaAutomation.Workflow.Page.{MemoryCapForm, MemoryLimitsForm}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Control.{MemoryNodes, MemoryNumbers}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Templates.MemoryRows
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias Phoenix.LiveView.JS

  @table "control-memory-workflows"
  @stale_ms 5_000
  @site_do ~w(paused durable on cancelled)
  @row_do ~w(paused durable on cancelled)

  @doc "The id of the part's gervaz table."
  @spec table() :: String.t()
  def table, do: @table

  @doc """
  Puts the part on the Control room: which sites it shows, their states, and, once connected, it
  follows their numbers and presses. `sites:` names them instead (a workflow page gives its
  workflow's site, so its "How it runs" panel gets the same numbers, presses and Undo). A page
  attached once is left as it is.
  """
  @spec attach(Phoenix.LiveView.Socket.t(), keyword()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ [])

  def attach(%{assigns: %{memory: _attached}} = socket, _opts), do: socket

  def attach(socket, opts) do
    user = socket.assigns.current_user
    fixed? = Keyword.has_key?(opts, :sites)
    sites = Keyword.get_lazy(opts, :sites, fn -> sites(user) end)
    nodes? = Keyword.get(opts, :nodes, true) and AdminSite.master?(user)

    if connected?(socket) do
      sites
      |> Enum.flat_map(&Topics.memory/1)
      |> Enum.concat(if nodes?, do: [Nodes.topic()], else: [])
      |> Enum.concat(if fixed?, do: fixed_topics(sites), else: Store.topics(nil))
      |> Enum.each(&Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
    end

    memory = %{
      sites: sites,
      fixed?: fixed?,
      nodes?: nodes?,
      nodes: MapSet.new(),
      site_id: user.site_id,
      states: Map.new(sites, &{&1, Control.site_state(&1)}),
      caps: Map.new(sites, &{&1, Defaults.memory(&1).at_once}),
      levels: %{},
      shown: MapSet.new()
    }

    socket
    |> assign(:memory, memory)
    |> attach_hook(:automation_memory, :handle_info, &info/2)
  end

  # A workflow page follows its site's settings (the memory sites, the site's memory state).
  defp fixed_topics(sites), do: sites |> Enum.flat_map(&Store.topics/1) |> Enum.uniq()

  defp sites(%{site_id: nil}) do
    active = MapSet.new(SiteState.get_active_sites(), & &1.id)

    MishkaCmsCore.Settings.get(Memory.sites_key(), [])
    |> List.wrap()
    |> Enum.filter(&MapSet.member?(active, &1))
  end

  defp sites(%{site_id: site_id}), do: if(Memory.on?(site_id), do: [site_id], else: [])

  ## Messages

  defp info({:automation_memory_level, %{site_id: site_id} = level}, socket) do
    %{memory: memory} = socket.assigns
    now = System.monotonic_time(:millisecond)
    before = get_in(memory.levels, [site_id, level.node])

    levels =
      Map.update(
        memory.levels,
        site_id,
        %{level.node => {now, level}},
        &Map.put(&1, level.node, {now, level})
      )

    fresh = fresh(Map.get(levels, site_id), now)
    level |> rows(before, fresh) |> Enum.each(&numbers(memory, &1))

    {:halt, assign(socket, :memory, %{memory | levels: Map.put(levels, site_id, fresh)})}
  end

  defp info({:memory_rows_shown, ids, page?}, %{assigns: %{memory: memory}} = socket) do
    shown = if page?, do: MapSet.new(ids), else: MapSet.union(memory.shown, MapSet.new(ids))
    {:halt, assign(socket, :memory, %{memory | shown: shown})}
  end

  defp info({:automation_settings, _site_id, key}, %{assigns: %{memory: memory}} = socket) do
    case key == Memory.sites_key() and not memory.fixed? do
      true -> {:cont, resited(socket)}
      false -> {:cont, socket}
    end
  end

  defp info({:automation_memory_node, level}, socket) do
    %{memory: memory} = socket.assigns
    nodes = MemoryNodes.heard(memory.nodes, level)
    {:halt, assign(socket, :memory, %{memory | nodes: nodes})}
  end

  defp info({:toast_undo, {:memory_node, name}}, socket),
    do: {:halt, MemoryNodes.undo(socket, name)}

  defp info(%Phoenix.Socket.Broadcast{topic: "automation:memory_action:" <> _rest}, socket) do
    %{memory: memory} = socket.assigns
    states = Map.new(memory.sites, &{&1, Control.site_state(&1)})

    if states != memory.states,
      do: send_update(MishkaGervaz.Table.Web.Live, id: @table, gervaz_refresh: true)

    {:halt, assign(socket, :memory, %{memory | states: states})}
  end

  defp info({:toast_undo, {:memory_site, site_id, state}}, socket),
    do:
      {:halt,
       site_press(socket, site_id, state, MishkaAutomationWeb.Library.ToolChanges.undo_reason())}

  defp info({:form_saved, :create, %MemoryCapForm{memory_at_once: same, before: same}}, socket),
    do: {:halt, MishkaGervaz.Toast.push(socket, :info, gettext("Nothing changed."))}

  defp info({:form_saved, :create, %MemoryCapForm{} = saved}, socket),
    do:
      {:halt,
       MishkaGervaz.Toast.push(
         socket,
         :ok,
         cap_done(saved.memory_at_once),
         undo: {:memory_cap, saved.workflow_id, saved.before}
       )}

  defp info({:toast_undo, {:memory_cap, id, before}}, socket),
    do: {:halt, cap_back(socket, id, before)}

  defp info({:form_saved, :create, %MemoryLimitsForm{} = saved}, socket) do
    new_socket =
      case MemoryLimitsForm.changed?(saved) do
        true ->
          MishkaGervaz.Toast.push(
            socket,
            :ok,
            gettext("Its memory limits are saved. They hold from its next publish."),
            undo: {:memory_limits, saved.workflow_id, saved.before}
          )

        false ->
          MishkaGervaz.Toast.push(socket, :info, gettext("Nothing changed."))
      end

    {:halt, new_socket}
  end

  defp info({:toast_undo, {:memory_limits, id, before}}, socket),
    do: {:halt, limits_back(socket, id, before)}

  defp info({:toast_undo, {:memory_row, id, state}}, socket),
    do:
      {:halt, row_press(socket, id, state, MishkaAutomationWeb.Library.ToolChanges.undo_reason())}

  defp info(_message, socket), do: {:cont, socket}

  # The sites that may run memory changed in another tab: the part follows the new list, so a
  # site taken off it is hidden at once and one put on it is drawn.
  defp resited(socket) do
    %{memory: memory, current_user: user} = socket.assigns
    now = sites(user)
    {gone, came} = {memory.sites -- now, now -- memory.sites}

    gone
    |> Enum.flat_map(&Topics.memory/1)
    |> Enum.each(&Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1))

    came
    |> Enum.flat_map(&Topics.memory/1)
    |> Enum.each(&Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))

    if gone != [] or came != [],
      do: send_update(MishkaGervaz.Table.Web.Live, id: @table, gervaz_refresh: true)

    assign(socket, :memory, %{
      memory
      | sites: now,
        states: Map.new(now, &{&1, Control.site_state(&1)}),
        caps: Map.new(now, &{&1, Defaults.memory(&1).at_once}),
        levels: Map.take(memory.levels, now)
    })
  end

  # A workflow page hands its row's numbers to the page, which gives them to its open tab; the
  # Control room sends them to the rows its table shows (`{:memory_rows_shown, ids, page?}`, from
  # `MishkaAutomation.MemoryWorkflow`'s read), so no number goes to a row that is not drawn.
  defp numbers(%{fixed?: true}, row), do: send(self(), {:memory_numbers, row})

  defp numbers(%{shown: shown}, row) do
    if MapSet.member?(shown, row[:workflow_id]),
      do: send_update(MemoryNumbers, Keyword.delete(row, :workflow_id))
  end

  defp fresh(nodes, now),
    do: Map.filter(nodes, fn {_node, {at, _level}} -> now - at <= @stale_ms end)

  # Each workflow this node's level names now or named the second before, so a row whose
  # numbers this node dropped (a quiet site, a minute's flush) is drawn with what is left.
  defp rows(level, before, nodes) do
    named =
      case before do
        {_at, %{workflows: workflows}} -> Map.keys(workflows)
        nil -> []
      end

    for workflow_id <- Enum.uniq(Map.keys(level.workflows) ++ named) do
      shared = for {_node, {_at, one}} <- nodes, do: Map.get(one.workflows, workflow_id, %{})

      [
        id: "memory-numbers-#{workflow_id}",
        workflow_id: workflow_id,
        in_flight: Enum.sum_by(shared, &Map.get(&1, :in_flight, 0)),
        counts:
          Enum.reduce(
            shared,
            %{},
            &Map.merge(&2, Map.delete(&1, :in_flight), fn _k, a, b -> a + b end)
          )
      ]
    end
  end

  ## Events

  @doc "Answers the part's events, which the Control room hands on: a press, then its answer."
  @spec event(String.t(), map(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def event("memory_site", %{"do" => press}, socket) when press in @site_do do
    case socket.assigns.memory.site_id do
      nil ->
        socket

      site_id ->
        Ask.ask(socket, site_question(press, site_id), nil, "memory_site_do", %{"do" => press})
    end
  end

  def event("memory_site_do", %{"do" => press} = params, socket) when press in @site_do do
    case socket.assigns.memory.site_id do
      nil -> socket
      site_id -> site_press(socket, site_id, String.to_existing_atom(press), params["reason"])
    end
  end

  def event("memory_press", %{"id" => id, "do" => press}, socket) when press in @row_do do
    case workflow(socket, id) do
      {:ok, workflow} ->
        Ask.ask(socket, row_question(press, workflow), workflow, "memory_press_do", %{
          "id" => id,
          "do" => press
        })

      :error ->
        refused(socket)
    end
  end

  def event("memory_press_do", %{"id" => id, "do" => press} = params, socket)
      when press in @row_do,
      do: row_press(socket, id, String.to_existing_atom(press), params["reason"])

  def event("memory_node" <> _rest = event, params, socket),
    do: MemoryNodes.event(event, params, socket)

  def event(_event, _params, socket), do: socket

  defp site_press(socket, site_id, press, reason) do
    case Control.site_state(site_id) do
      ^press -> MishkaGervaz.Toast.push(socket, :info, already(press))
      before -> site_pressed(socket, site_id, press, reason, before)
    end
  end

  defp site_pressed(socket, site_id, press, reason, before) do
    user = socket.assigns.current_user

    case MishkaAutomation.control_site_memory(press, %{reason: blank(reason)},
           actor: user,
           tenant: site_id
         ) do
      {:ok, action} ->
        socket
        |> put_state(site_id, press)
        |> MishkaGervaz.Toast.push(
          :ok,
          site_done(press, action),
          undo(press, {:memory_site, site_id, before})
        )

      {:error, _refused} ->
        refused(socket)
    end
  end

  defp row_press(socket, id, press, reason) do
    user = socket.assigns.current_user

    with {:ok, workflow} <- workflow(socket, id),
         :ok <- changes(workflow, press),
         {:ok, _saved} <- control(user, workflow, press, blank(reason)) do
      send_update(MishkaGervaz.Table.Web.Live, id: @table, touch: [id])

      MishkaGervaz.Toast.push(
        socket,
        :ok,
        row_done(press, workflow),
        undo(press, {:memory_row, id, workflow.memory_state})
      )
    else
      :already ->
        send_update(MishkaGervaz.Table.Web.Live, id: @table, touch: [id])
        MishkaGervaz.Toast.push(socket, :info, already(press))

      _refused ->
        refused(socket)
    end
  end

  defp cap_back(socket, id, before) do
    user = socket.assigns.current_user

    with {:ok, workflow} <- workflow(socket, id),
         {:ok, _saved} <-
           MishkaAutomation.Scope.update(
             workflow,
             :control_memory,
             %{memory_at_once: before},
             user
           ) do
      MishkaGervaz.Toast.push(socket, :info, cap_done(before))
    else
      _refused -> refused(socket)
    end
  end

  defp limits_back(socket, id, before) do
    user = socket.assigns.current_user

    with {:ok, workflow} <- workflow(socket, id),
         {:ok, _saved} <-
           MishkaAutomation.Scope.update(workflow, :control_memory, %{limits: before}, user) do
      MishkaGervaz.Toast.push(socket, :info, gettext("Its memory limits are back as they were."))
    else
      _refused -> refused(socket)
    end
  end

  defp cap_done(nil), do: gettext("It runs at most the site's limit at once in memory.")

  defp cap_done(cap),
    do:
      gettext("It runs at most {$count} at once in memory, on all servers together.", count: cap)

  # A press of the state already kept (a window left open in another tab after the state
  # changed) writes nothing.
  defp changes(%{memory_state: state}, state), do: :already
  defp changes(%{memory_state: nil}, :on), do: :already
  defp changes(_workflow, _press), do: :ok

  defp already(:paused), do: gettext("Its memory runs were already paused. Nothing changed.")
  defp already(:durable), do: gettext("Its new starts already run durable. Nothing changed.")
  defp already(:on), do: gettext("Its memory runs were already on. Nothing changed.")

  defp control(user, workflow, :cancelled, reason),
    do: call(user, workflow, %{cancel: true, reason: reason})

  defp control(user, workflow, state, reason),
    do: call(user, workflow, %{memory_state: state, reason: reason})

  defp call(%{site_id: nil} = user, workflow, input),
    do: MishkaAutomation.master_control_workflow_memory(workflow, input, actor: user)

  defp call(user, workflow, input),
    do:
      MishkaAutomation.control_workflow_memory(workflow, input,
        actor: user,
        tenant: user.site_id
      )

  defp workflow(socket, id) do
    user = socket.assigns.current_user

    opts =
      case user.site_id do
        nil -> [action: :read_any, actor: user]
        site_id -> [actor: user, tenant: site_id]
      end

    case Ecto.UUID.cast(id) do
      {:ok, uuid} ->
        case Ash.get(Workflow, uuid, opts) do
          {:ok, workflow} -> {:ok, workflow}
          {:error, _none} -> :error
        end

      :error ->
        :error
    end
  end

  defp put_state(socket, _site_id, :cancelled), do: socket

  defp put_state(socket, site_id, state) do
    memory = socket.assigns.memory

    if Map.get(memory.states, site_id) != state,
      do: send_update(MishkaGervaz.Table.Web.Live, id: @table, gervaz_refresh: true)

    Phoenix.Component.assign(socket, :memory, %{
      memory
      | states: Map.put(memory.states, site_id, state)
    })
  end

  defp undo(:cancelled, _back), do: []
  defp undo(_state, back), do: [undo: back]

  defp blank(reason) do
    case String.trim(to_string(reason || "")) do
      "" -> nil
      words -> words
    end
  end

  defp refused(socket),
    do:
      MishkaGervaz.Toast.push(
        socket,
        :error,
        gettext(
          "You may not change this. A workflow's publisher or owner, or the Automation settings area for a site, may."
        )
      )

  defp site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      _none -> gettext("this site")
    end
  end

  defp site_question("paused", site_id),
    do: [
      title: gettext("Pause memory runs on {$site}?", site: site_name(site_id)),
      body:
        gettext(
          "New memory starts are refused: a webhook answers 503 and its caller tries again later. Runs in flight finish. A reason, when you give one, is kept in the activity log."
        ),
      tone: :warn,
      confirm_label: gettext("Pause memory runs"),
      reason: [
        label: gettext("Why (optional)"),
        placeholder: gettext("The shop's database is down")
      ]
    ]

  defp site_question("durable", site_id),
    do: [
      title: gettext("Move {$site}'s memory runs to durable runs?", site: site_name(site_id)),
      body:
        gettext(
          "New starts run as durable runs: each one is written down and can wait, retry and be traced, but answers slower. Runs in flight finish in memory."
        ),
      tone: :info,
      confirm_label: gettext("Move to durable"),
      reason: [
        label: gettext("Why (optional)"),
        placeholder: gettext("We need every run traced today")
      ]
    ]

  defp site_question("on", site_id),
    do: [
      title: gettext("Turn memory runs on again on {$site}?", site: site_name(site_id)),
      body: gettext("New starts run in memory again, each workflow as its own state says."),
      tone: :info,
      confirm_label: gettext("Turn on again"),
      reason: [label: gettext("Why (optional)"), placeholder: gettext("The database is back")]
    ]

  defp site_question("cancelled", site_id),
    do: [
      title: gettext("Stop every memory run in flight on {$site}?", site: site_name(site_id)),
      body:
        gettext(
          "Every run in flight on every node stops now, and nothing of it is kept: it cannot be taken back. New starts are taken as before."
        ),
      tone: :danger,
      confirm_label: gettext("Stop them all"),
      reason: [label: gettext("Why"), placeholder: gettext("A bad deploy"), required: true]
    ]

  defp row_question("paused", workflow),
    do: [
      title: gettext("Pause memory runs of {$workflow}?", workflow: workflow.name),
      body:
        gettext(
          "Its new starts are refused (a webhook answers 503); its runs in flight finish. The workflow itself stays live."
        ),
      tone: :warn,
      confirm_label: gettext("Pause"),
      reason: [label: gettext("Why (optional)"), placeholder: gettext("Too many orders at once")]
    ]

  defp row_question("durable", workflow),
    do: [
      title: gettext("Move {$workflow} to durable runs?", workflow: workflow.name),
      body:
        gettext(
          "Its new starts run as durable runs, written down and traced; its runs in flight finish in memory."
        ),
      tone: :info,
      confirm_label: gettext("Move to durable"),
      reason: [
        label: gettext("Why (optional)"),
        placeholder: gettext("We need to trace a failure")
      ]
    ]

  defp row_question("on", workflow),
    do: [
      title: gettext("Run {$workflow} in memory again?", workflow: workflow.name),
      body: gettext("Its new starts run in memory again."),
      tone: :info,
      confirm_label: gettext("Turn on again"),
      reason: [label: gettext("Why (optional)")]
    ]

  defp row_question("cancelled", workflow),
    do: [
      title: gettext("Stop {$workflow}'s memory runs in flight?", workflow: workflow.name),
      body:
        gettext(
          "Every run of it in flight on every node stops now, and nothing of it is kept: it cannot be taken back. New starts are taken as before."
        ),
      tone: :danger,
      confirm_label: gettext("Stop them"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Stuck on a slow service"),
        required: true
      ]
    ]

  defp site_done(:paused, _action), do: gettext("Memory runs are paused on this site.")
  defp site_done(:durable, _action), do: gettext("This site's new starts run durable.")
  defp site_done(:on, _action), do: gettext("Memory runs are on again on this site.")

  defp site_done(:cancelled, action), do: stopped(Node.list(), action.count || 0)

  defp stopped([], count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Stopped 1 memory run.}}\n* {{Stopped {$count} memory runs.}}",
        count: count
      )

  defp stopped(_nodes, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Stopped 1 memory run on this node; the other nodes stop theirs now.}}\n* {{Stopped {$count} memory runs on this node; the other nodes stop theirs now.}}",
        count: count
      )

  defp row_done(:paused, workflow),
    do: gettext("Memory runs of {$workflow} are paused.", workflow: workflow.name)

  defp row_done(:durable, workflow),
    do: gettext("{$workflow} runs durable now.", workflow: workflow.name)

  defp row_done(:on, workflow),
    do: gettext("{$workflow} runs in memory again.", workflow: workflow.name)

  defp row_done(:cancelled, workflow),
    do: gettext("{$workflow}'s memory runs in flight are stopping.", workflow: workflow.name)

  ## The part

  @doc "The part: the vital signs, the site's controls and the memory workflows."
  attr(:memory, :map, required: true)
  attr(:user, :map, required: true)

  def part(assigns) do
    assigns = assign(assigns, :vitals, vitals(assigns.memory))

    ~H"""
    <Frame.part
      :if={@memory.sites != []}
      title={gettext("Memory runs")}
      sub={
        gettext(
          "Workflows that answer at once and keep no journal: what is in flight now, and the controls to pause, move or stop them."
        )
      }
      flush
      testid="control-memory"
    >
      <:tools>
        <Components.pill
          :if={@vitals.state}
          entry={MemoryRows.state(@vitals.state)}
          testid="control-memory-state"
        />
        <.site_controls :if={@memory.site_id} state={@vitals.state} />
        <span
          :if={is_nil(@memory.site_id)}
          class="text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="control-memory-pick"
        >
          {gettext("Pick a site in the top bar to pause or stop all its memory runs.")}
        </span>
        <Components.action_button
          icon="sliders"
          navigate={Routes.settings_path("limits")}
          class="h-9! text-[12.5px]!"
          data-testid="control-memory-limits"
        >
          {gettext("Limits")}
        </Components.action_button>
      </:tools>

      <div
        class="grid grid-cols-4 border-t border-[#f0efea] max-[900px]:grid-cols-2"
        data-testid="control-memory-vitals"
      >
        <.tile
          key="in-flight"
          label={gettext("In flight")}
          value={@vitals.in_flight}
          note={@vitals.cap_note}
          share={@vitals.share}
        />
        <.tile
          key="per-second"
          label={gettext("Starts a second")}
          value={@vitals.per_second}
          note={gettext("in the last full second")}
        />
        <.tile
          key="ended"
          label={gettext("Ended in the last minute")}
          value={@vitals.ended}
          note={ended_note(@vitals)}
        />
        <.tile
          key="refused"
          label={gettext("Refused in the last minute")}
          value={@vitals.refused}
          note={gettext("a cap or a pause said no")}
        />
      </div>

      <div :if={@memory.nodes?} class="border-t border-[#f0efea] px-5">
        <Components.tabs
          id="control-memory-tabs"
          options={[
            %{value: "workflows", label: gettext("Workflows")},
            %{value: "nodes", label: gettext("Servers")}
          ]}
          value="workflows"
          js={&tab/1}
          testid="control-memory-tab"
        />
      </div>
      <div
        id="control-memory-pane-workflows"
        class={["pt-3", !@memory.nodes? && "border-t border-[#f0efea]"]}
      >
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={table()}
          resource={MemoryWorkflow}
          current_user={@user}
          url_state={nil}
        />
      </div>
      <div
        :if={@memory.nodes?}
        id="control-memory-pane-nodes"
        class="hidden px-5 pt-3 pb-5"
        data-testid="control-memory-nodes"
      >
        <p class="m-0 pb-2 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "Every server, each second. Stopping one from taking memory runs is for a deploy: it is not saved, and a restarted server takes them again."
          )}
        </p>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={MemoryNodes.table()}
          resource={MishkaAutomation.MemoryNode}
          current_user={@user}
          url_state={nil}
        />
      </div>
    </Frame.part>
    """
  end

  defp tab(key) do
    other = if key == "workflows", do: "nodes", else: "workflows"

    JS.hide(to: "#control-memory-pane-" <> other)
    |> JS.show(to: "#control-memory-pane-" <> key)
    |> JS.set_attribute({"aria-selected", "false"}, to: "#control-memory-tabs [role=tab]")
    |> JS.set_attribute({"aria-selected", "true"})
  end

  attr(:state, :atom, default: :on)

  defp site_controls(assigns) do
    ~H"""
    <Components.action_button
      :if={@state in [nil, :on]}
      icon="pause"
      class="h-9! text-[12.5px]!"
      phx-click="memory_site"
      phx-value-do="paused"
      data-testid="control-memory-pause"
    >
      {gettext("Pause on this site")}
    </Components.action_button>
    <Components.action_button
      :if={@state in [nil, :on]}
      icon="swap"
      class="h-9! text-[12.5px]!"
      phx-click="memory_site"
      phx-value-do="durable"
      data-testid="control-memory-durable"
    >
      {gettext("Move to durable")}
    </Components.action_button>
    <Components.action_button
      :if={@state in [:paused, :durable]}
      icon="play"
      class="h-9! text-[12.5px]!"
      phx-click="memory_site"
      phx-value-do="on"
      data-testid="control-memory-on"
    >
      {gettext("Turn on again")}
    </Components.action_button>
    <Components.action_button
      variant={:danger_outline}
      icon="stop"
      class="h-9! text-[12.5px]!"
      phx-click="memory_site"
      phx-value-do="cancelled"
      data-testid="control-memory-cancel"
    >
      {gettext("Stop all in flight")}
    </Components.action_button>
    """
  end

  attr(:key, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :integer, required: true)
  attr(:note, :string, default: nil)
  attr(:share, :integer, default: nil)

  defp tile(assigns) do
    ~H"""
    <div
      class="min-w-0 border-r border-[#f0efea] px-5 py-3.5 last:border-r-0 max-[900px]:border-b"
      data-testid={"control-memory-#{@key}"}
    >
      <div class="text-[10px] font-bold uppercase tracking-[0.1em] text-[#5c5a54]">{@label}</div>
      <div class={[
        "mt-1.5 text-[24px] leading-none font-semibold tracking-[-0.02em] text-[#17161a]",
        Components.space_font()
      ]}>
        <span class="mk-tick" id={"control-memory-#{@key}-#{@value}"} data-role="value">
          {(is_integer(@value) && Localized.number(@value)) || @value}
        </span>
      </div>
      <div
        :if={@share}
        class="mt-2 h-1 w-full max-w-[140px] overflow-hidden rounded-full bg-[#f0efea]"
      >
        <div
          class={["h-full rounded-full", (@share >= 90 && "bg-[#d97706]") || "bg-[#6d69e6]"]}
          style={"width: #{@share}%"}
        >
        </div>
      </div>
      <div :if={@note} class="mt-1.5 truncate text-[11px] font-medium text-[#6f6d68]">{@note}</div>
    </div>
    """
  end

  @doc false
  @spec vitals(map()) :: map()
  def vitals(memory) do
    levels = for {_site, nodes} <- memory.levels, {_node, {_at, level}} <- nodes, do: level
    counts = for level <- levels, {_id, counts} <- level.workflows, do: counts
    in_flight = Enum.sum_by(levels, & &1.in_flight)
    cap = memory.caps |> Map.values() |> Enum.sum()
    nodes = levels |> MapSet.new(& &1.node) |> MapSet.size() |> max(1)

    %{
      in_flight: in_flight,
      per_second: Enum.sum_by(levels, & &1.per_second),
      ended: sum(counts, [:started]),
      failed: sum(counts, [:failed, :timeout, :over_budget, :crashed, :cancelled]),
      refused: sum(counts, [:refused]),
      p50: counts |> merged() |> Stats.percentile(0.5),
      p99: counts |> merged() |> Stats.percentile(0.99),
      share: if(cap > 0, do: min(round(in_flight * 100 / (cap * nodes)), 100)),
      cap_note: cap_note(cap, nodes),
      state: state(memory)
    }
  end

  defp merged(counts), do: Enum.reduce(counts, %{}, &Map.merge(&2, &1, fn _k, a, b -> a + b end))

  defp ended_note(%{p50: nil} = vitals), do: gettext("{$count} failed", count: vitals.failed)

  defp ended_note(vitals),
    do:
      gettext("{$count} failed · p50 {$p50} · p99 {$p99}",
        count: vitals.failed,
        p50: MemoryNumbers.time(vitals.p50),
        p99: MemoryNumbers.time(vitals.p99)
      )

  defp sum(counts, keys),
    do: Enum.sum(for one <- counts, key <- keys, do: Map.get(one, key, 0))

  defp cap_note(cap, 1), do: gettext("of {$cap} at once", cap: cap)

  defp cap_note(cap, nodes),
    do: gettext("of {$cap} at once on each of {$nodes} nodes", cap: cap, nodes: nodes)

  defp state(%{site_id: nil}), do: nil
  defp state(memory), do: Map.get(memory.states, memory.site_id, :on)
end
