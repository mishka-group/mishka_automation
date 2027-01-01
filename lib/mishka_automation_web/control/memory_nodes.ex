# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MemoryNodes do
  @moduledoc """
  The Nodes tab of the Control room's Memory runs part (#142, ADR 0017), a master's only: a gervaz
  table of the servers (`MishkaAutomation.MemoryNode`), each with its numbers and three presses:

    * **Stop taking memory runs** on it (for a deploy): its new memory starts are refused or run
      durable, as each workflow says when it is full; its runs in flight finish. Not saved: a
      restarted server takes them again. Undo takes them again.
    * **Take them again**.
    * **Cancel everything in flight** on it: a final action, asked with a reason.

  Each asks why first and is kept as a `MishkaAutomation.MemoryAction` row (`:control_node`), one
  line of the activity log. `MishkaAutomationWeb.Control.Memory` hands its `"memory_node"` events
  and the servers' numbers (`MishkaAutomation.Memory.Nodes`) here.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [send_update: 2]

  alias MishkaAutomation.Memory.Nodes
  alias MishkaAutomation.Settings.SitesForm
  alias MishkaAutomationWeb.{Components, Undo}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Ask

  @table "control-memory-nodes"
  @presses %{"closed" => :closed, "opened" => :opened, "cancelled" => :cancelled}

  @doc "The id of the tab's gervaz table."
  @spec table() :: String.t()
  def table, do: @table

  @doc """
  A server's numbers were heard: its row is read again, or the table when a server joined or went.
  Answers the servers drawn now, by name.
  """
  @spec heard(MapSet.t(String.t()), map()) :: MapSet.t(String.t())
  def heard(drawn, level) do
    names = MapSet.new(Nodes.list(), &to_string(&1.node))

    case names == drawn do
      true -> send_update(MishkaGervaz.Table.Web.Live, id: @table, touch: [to_string(level.node)])
      false -> send_update(MishkaGervaz.Table.Web.Live, id: @table, gervaz_refresh: true)
    end

    names
  end

  @doc "Answers the tab's events: a press asks why, its answer acts."
  @spec event(String.t(), map(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def event("memory_node", %{"node" => name, "do" => press}, socket)
      when is_map_key(@presses, press) do
    case SitesForm.master(socket.assigns.current_user) do
      nil ->
        socket

      _master ->
        Ask.ask(socket, question(press, name), nil, "memory_node_do", %{
          "node" => name,
          "do" => press
        })
    end
  end

  def event("memory_node_do", %{"node" => name, "do" => press} = params, socket)
      when is_map_key(@presses, press),
      do: press(socket, name, Map.fetch!(@presses, press), params["reason"])

  def event(_event, _params, socket), do: socket

  @doc "An Undo of a server's press: it takes memory runs again."
  @spec undo(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def undo(socket, name),
    do: press(socket, name, :opened, MishkaAutomationWeb.Library.ToolChanges.undo_reason())

  defp press(socket, name, kind, reason) do
    with master when is_map(master) <- SitesForm.master(socket.assigns.current_user),
         {:ok, action} <-
           MishkaAutomation.control_node_memory(kind, name, %{reason: blank(reason)},
             actor: master
           ) do
      send_update(MishkaGervaz.Table.Web.Live, id: @table, touch: [name])

      socket
      |> forget(kind, name)
      |> MishkaGervaz.Toast.push(:ok, done(kind, name, action.count), undo_toast(kind, name))
    else
      _refused ->
        MishkaGervaz.Toast.push(
          socket,
          :error,
          gettext("It was not done: only a master may, and the server must still be heard.")
        )
    end
  end

  defp forget(socket, :cancelled, _name), do: socket
  defp forget(socket, _kind, name), do: Undo.forget(socket, &(&1 == {:memory_node, name}))

  defp undo_toast(:closed, name), do: [undo: {:memory_node, name}]
  defp undo_toast(_kind, _name), do: []

  defp done(:closed, name, _count),
    do: gettext("{$node} takes no new memory runs; those in flight finish.", node: name)

  defp done(:opened, name, _count), do: gettext("{$node} takes memory runs again.", node: name)

  defp done(:cancelled, name, count) when is_integer(count),
    do: gettext("Stopped {$count} memory runs on {$node}.", count: count, node: name)

  defp done(:cancelled, name, _count),
    do: gettext("{$node} was told to stop its memory runs in flight.", node: name)

  defp blank(reason) do
    case String.trim(to_string(reason || "")) do
      "" -> nil
      words -> words
    end
  end

  defp question("closed", name),
    do: [
      title: gettext("Stop taking memory runs on {$node}?", node: name),
      body:
        gettext(
          "Its new memory starts are refused, or run durable where a workflow says so; its runs in flight finish. It is not saved: the server takes them again when it restarts."
        ),
      tone: :warn,
      confirm_label: gettext("Stop taking them"),
      reason: [label: gettext("Why (optional)"), placeholder: gettext("A deploy")]
    ]

  defp question("opened", name),
    do: [
      title: gettext("Take memory runs again on {$node}?", node: name),
      body: gettext("It takes new memory starts again."),
      tone: :info,
      confirm_label: gettext("Take them again"),
      reason: [label: gettext("Why (optional)"), placeholder: gettext("The deploy is done")]
    ]

  defp question("cancelled", name),
    do: [
      title: gettext("Stop every memory run in flight on {$node}?", node: name),
      body:
        gettext(
          "Every memory run in flight on it stops now, of every site, and nothing of it is kept: it cannot be taken back. It takes new starts as before."
        ),
      tone: :danger,
      confirm_label: gettext("Stop them all"),
      reason: [label: gettext("Why"), placeholder: gettext("A stuck server"), required: true]
    ]

  ## Cells

  @doc "A server's name, whether it is the one this page is on, and whether it takes memory runs."
  def name_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid={"memory-node-#{@record.id}"}>
      <span class={["truncate text-[12.5px] font-bold text-[#17161a]", Components.mono_font()]}>
        {@record.id}
      </span>
      <span class="text-[11px] font-medium text-[#6f6d68]">
        <span :if={@record.here?}>{gettext("This page's server")} · </span>
        <span
          :if={@record.closed?}
          class="font-bold text-[#8a5a00]"
          data-testid={"memory-node-closed-#{@record.id}"}
        >
          {gettext("Takes no memory runs")}
        </span>
        <span :if={not @record.closed?} class="text-[#2e7d4f]">
          {gettext("Takes memory runs")}
        </span>
      </span>
    </span>
    """
  end

  @doc "A server's runs in flight against its cap."
  def in_flight_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="text-[12px] font-medium text-[#3a382f]">
      {gettext("{$count} of {$cap}", count: @record.in_flight, cap: @record.cap)}
    </span>
    """
  end

  @doc "A server's starts in the last second and its refused this minute."
  def rate_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex flex-col text-[12px] font-medium text-[#3a382f]">
      <span>{Localized.number(@record.per_second)}</span>
      <span :if={@record.refused > 0} class="text-[11px] text-[#be123c]">
        {gettext("{$count} refused", count: @record.refused)}
      </span>
    </span>
    """
  end

  @doc "A server's schedulers and the live plans it keeps."
  def schedulers_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex flex-col text-[12px] font-medium text-[#3a382f]">
      <span>{@record.schedulers}</span>
      <span class="text-[11px] text-[#6f6d68]">
        {gettext(
          ".input {$count :number}\n.match $count\none {{1 plan kept}}\n* {{{$count} plans kept}}",
          count: @record.plans
        )}
      </span>
    </span>
    """
  end

  @doc "A server's presses."
  def actions_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex flex-wrap justify-end gap-1.5">
      <Components.action_button
        :if={not @record.closed?}
        icon="pause"
        class="h-8! px-2.5! text-[11.5px]!"
        phx-click="memory_node"
        phx-value-node={@record.id}
        phx-value-do="closed"
        data-testid={"memory-node-close-#{@record.id}"}
      >
        {gettext("Stop taking memory runs")}
      </Components.action_button>
      <Components.action_button
        :if={@record.closed?}
        icon="play"
        class="h-8! px-2.5! text-[11.5px]!"
        phx-click="memory_node"
        phx-value-node={@record.id}
        phx-value-do="opened"
        data-testid={"memory-node-open-#{@record.id}"}
      >
        {gettext("Take them again")}
      </Components.action_button>
      <Components.action_button
        variant={:danger_outline}
        icon="stop"
        class="h-8! px-2.5! text-[11.5px]!"
        phx-click="memory_node"
        phx-value-node={@record.id}
        phx-value-do="cancelled"
        data-testid={"memory-node-cancel-#{@record.id}"}
      >
        {gettext("Cancel everything in flight")}
      </Components.action_button>
    </span>
    """
  end
end
