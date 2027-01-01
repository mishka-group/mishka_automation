# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live do
  @moduledoc """
  How every Automation page stays live the same way (#76), on top of the core's
  `MishkaCmsCoreWeb.Live.Admin.LivePage`.

  ## At most once a second

  A page follows its topics with `follow/2` or `tables/4`, never with the core's
  `LivePage.follow/3` itself: they tell the core how far apart to keep the page's reads
  (`every/0`, one second). The first change is read at once, and whatever changes within the second
  after a read waits for its end and is one read, so a counter moves at most once a second however
  many events arrive. Only a page that reads through `MishkaAutomationWeb.Live.Refresh` (two
  seconds) follows on its own.

  ## The Live button

  `switch/1` is the button `MishkaAutomationWeb.Components.page_head/1` draws on every page: the
  core's `LivePage.live_toggle/1`, which says whether the page follows or is held, and "Reconnecting"
  in its place while the page's socket is lost. The swap is LiveView's own `phx-disconnected` and
  `phx-connected` bindings running `Phoenix.LiveView.JS`, so it needs no hook and no server
  message; once the socket is back the page mounts again and reads everything again.

  The button and the band under the head are the core's own, with its words (how many
  changes wait, Resume). The design's longer sentence and its "Live again. The page caught up."
  toast after Resume are left out: the core's hook answers `live_release` itself, so no page hears
  it.

  ## Holding the rows of gervaz tables

  `LivePage.hold/1` holds what reaches `LivePage.heard_row/4`, but a page that hands its tables'
  broadcasts to them with `MishkaGervaz.Table.Realtime.attach/1` never sees those: gervaz forwards
  them first. `tables/3` puts a hook before gervaz's that, while the page is held, keeps every
  broadcast with the page's held changes (`LivePage.heard_row/4`), so the rows stop moving too;
  Resume hands them to the tables as if they had just arrived.

      socket
      |> Live.tables(&Topics.templates/1, &refresh/1)

  ## Automation is off

  `off/1` keeps in `@off` why the site's Automation is off (`MishkaAutomation.Settings.Switch`), nil
  while it is on, and follows the switch; `off_band/1` says it under a page's head. The pages stay
  open while it is off: runs that were going finish, and their cards still wait for a person.

  ## Newer rows

  Rows never move under a reader who has gone past the first page (#76): a table's `on_realtime`
  hook (`on_realtime/2`, in the resource's gervaz table) keeps a new row out of a table that shows
  page 2 or later, on a page that asked for the line (`newer/2`), and tells the page instead. The
  page counts them and `newer_line/1` says "3 newer runs" with "Go to the top", which opens the
  table's first page, where the rows are.

  "Page 2 or later" is the table's `page`: a numbered table shows page 2, or a Load more table has
  loaded more than its first page. The tables that draw the line are noted in the page's process
  (as gervaz notes the tables that follow realtime topics), because the hook runs in the table and
  sees none of the page's assigns; a table no page asked for takes every new row as before.

  ## Telemetry

    * `[:mishka_cms, :automation_live, :newer_row]` when a new row is kept out of a table past its
      first page, with the measurement `:count` (`1`) and the metadata `:table` (its id) and
      `:resource`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @pubsub MishkaCmsCore.PubSub
  @newer_event [:mishka_cms, :automation_live, :newer_row]
  @newer_tables {__MODULE__, :newer_tables}
  @every 1_000

  @doc """
  The fewest milliseconds between two reads of a page's counts: a second, or `every:` of this
  module's config, which the tests set to 0.
  """
  @spec every() :: non_neg_integer()
  def every, do: Application.get_env(:mishka_automation, __MODULE__, [])[:every] || @every

  @doc "Follows `topics` as the core's `LivePage.follow/3` does, the page's reads `every/0` apart."
  @spec follow(Phoenix.LiveView.Socket.t(), (String.t() -> [String.t()])) ::
          Phoenix.LiveView.Socket.t()
  def follow(socket, topics) when is_function(topics, 1),
    do: LivePage.follow(socket, topics, every: every())

  @doc "The telemetry event of a row kept out of a table past its first page."
  @spec newer_event() :: [atom()]
  def newer_event, do: @newer_event

  @doc """
  Follows `topics` (`follow/2`), hands the page's gervaz tables their broadcasts
  (`MishkaGervaz.Table.Realtime.attach/1`) and holds them with the rest while the page is held:
  `refresh` is the page's own read of its counts, run once the held changes are applied.

  A broadcast a table takes stops there, unless `halt: false`: then the page's `handle_info/2`
  hears it too, for a page whose own head or numbers move with its tables' rows (the workflow's
  runs, a step type's step runs). Its `LivePage.heard_row/4` then hands the table nothing twice.
  """
  @spec tables(
          Phoenix.LiveView.Socket.t(),
          (String.t() -> [String.t()]),
          LivePage.refresh(),
          keyword()
        ) :: Phoenix.LiveView.Socket.t()
  def tables(socket, topics, refresh, opts \\ []) when is_function(refresh, 1) do
    socket
    |> attach_hook(:automation_live_hold, :handle_info, &hold_row(&1, &2, refresh))
    |> MishkaGervaz.Table.Realtime.attach(halt: Keyword.get(opts, :halt, true))
    |> follow(topics)
  end

  @doc "No topics: for a page whose Live button holds only what its own tables follow."
  @spec none(String.t()) :: []
  def none(_site_id), do: []

  defp hold_row(%Phoenix.Socket.Broadcast{} = message, socket, refresh) do
    case LivePage.held(socket) do
      nil -> {:cont, socket}
      _waiting -> {:halt, LivePage.heard_row(socket, message, %{}, refresh)}
    end
  end

  defp hold_row(_message, socket, _refresh), do: {:cont, socket}

  ## Automation is off

  @doc """
  Keeps in `@off` why Automation is off for the site of `@current_user`, nil while it is on, and
  follows the switch. A master on All sites has no site to say it of.
  """
  @spec off(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def off(%{assigns: %{current_user: %{site_id: nil}}} = socket), do: assign(socket, :off, nil)

  def off(%{assigns: %{current_user: %{site_id: site_id} = user}} = socket) do
    topic = "setting:#{site_id}:updated"
    if Phoenix.LiveView.connected?(socket), do: Phoenix.PubSub.subscribe(@pubsub, topic)

    socket
    |> assign(:off, Switch.why(site_id, user))
    |> attach_hook(:automation_off, :handle_info, &off_heard(&1, &2, topic))
  end

  defp off_heard(%Phoenix.Socket.Broadcast{topic: topic, payload: payload}, socket, topic) do
    %{site_id: site_id} = user = socket.assigns.current_user

    case payload do
      %{data: %{key: "automation.on"}} ->
        {:halt, assign(socket, :off, Switch.why(site_id, user))}

      _another ->
        {:cont, socket}
    end
  end

  defp off_heard(_message, socket, _topic), do: {:cont, socket}

  attr(:off, :any, required: true, doc: "the page's `@off` (`off/1`)")
  attr(:site_id, :string, required: true)

  @doc "The band under a page's head while Automation is off for the site: who, when and why, and the way to the switch."
  def off_band(assigns) do
    ~H"""
    <Components.banner :if={@off} tone={:bad} icon="pause" testid="page-off-band">
      <strong>{gettext("Automation is off on {$site}", site: site_name(@site_id))}</strong>
      <span class="block font-medium">
        {gettext(
          "Nothing starts here. Runs that had begun go on to their end, and nothing was deleted."
        )}
      </span>
      <span :if={line = Frame.why_line(@off)} class="block font-medium">{line}</span>
      <:actions>
        <Components.action_button navigate={Routes.settings_path()} data-testid="page-off-settings">
          {gettext("Open Settings")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  defp site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      _unknown -> gettext("this site")
    end
  end

  ## Newer rows

  @doc """
  Asks for the newer-rows line of the tables `table_ids` on this page: their new rows past the
  first page wait, counted in `@newer` (`%{table_id => count}`), and Go to the top clears the count.
  """
  @spec newer(Phoenix.LiveView.Socket.t(), [String.t()]) :: Phoenix.LiveView.Socket.t()
  def newer(socket, table_ids) do
    Process.put(@newer_tables, MapSet.new(table_ids))

    socket
    |> assign(:newer, %{})
    |> attach_hook(:automation_newer, :handle_info, &newer_heard/2)
    |> attach_hook(:automation_newer_seen, :handle_event, &newer_seen/3)
  end

  defp newer_heard({@newer_tables, table_id}, socket),
    do: {:halt, update(socket, :newer, &Map.update(&1, table_id, 1, fn count -> count + 1 end))}

  defp newer_heard(_message, socket), do: {:cont, socket}

  defp newer_seen("automation_newer_seen", %{"table" => table_id}, socket),
    do: {:halt, update(socket, :newer, &Map.delete(&1, table_id))}

  defp newer_seen(_event, _params, socket), do: {:cont, socket}

  @doc """
  A gervaz table's `on_realtime` hook: a table kept to its `first` rows (a card of the newest)
  takes no change itself, since a new row would be its fifth, and its page reads it again. A new
  row of a table that shows page 2 or later, on a page that asked for its line (`newer/2`), is
  kept out of the table and counted on the page. A table kept to one tool group (`fixed_filters`
  `group`, One MCP's keys and calls) takes no row of another group. Any other change goes on to
  the table.
  """
  @spec on_realtime(Ash.Notifier.Notification.t(), Phoenix.LiveView.Socket.t()) ::
          {:halt | :cont, Phoenix.LiveView.Socket.t()}
  def on_realtime(
        _notification,
        %{assigns: %{table_state: %{fixed_filters: %{first: _}}}} = socket
      ),
      do: {:halt, socket}

  def on_realtime(
        %{data: %{group: group}},
        %{assigns: %{table_state: %{fixed_filters: %{group: wanted}}}} = socket
      )
      when group != wanted,
      do: {:halt, socket}

  def on_realtime(%{action: %{type: :create}, resource: resource}, socket) do
    case {socket.assigns.table_state, Process.get(@newer_tables, MapSet.new())} do
      {%{page: page}, tables} when page > 1 ->
        past_first_page(socket, resource, MapSet.member?(tables, socket.assigns.id))

      _first_page ->
        {:cont, socket}
    end
  end

  def on_realtime(_notification, socket), do: {:cont, socket}

  defp past_first_page(socket, _resource, false), do: {:cont, socket}

  defp past_first_page(socket, resource, true) do
    send(self(), {@newer_tables, socket.assigns.id})
    :telemetry.execute(@newer_event, %{count: 1}, %{table: socket.assigns.id, resource: resource})
    {:halt, socket}
  end

  ## Drawing

  @doc """
  The Live button of a page's head: `LivePage.live_toggle/1`, and "Reconnecting" in its place while
  the socket is lost. `held` is the page's `@live_held`.
  """
  attr(:held, :any, default: nil)
  attr(:id, :string, default: "page-live")

  @spec switch(map()) :: Phoenix.LiveView.Rendered.t()
  def switch(assigns) do
    ~H"""
    <span
      id={@id}
      class="inline-flex max-[640px]:[&_button]:h-11"
      phx-disconnected={
        JS.hide(to: "##{@id}-on") |> JS.show(to: "##{@id}-off", display: "inline-flex")
      }
      phx-connected={JS.show(to: "##{@id}-on", display: "inline-flex") |> JS.hide(to: "##{@id}-off")}
    >
      <span id={"#{@id}-on"} class="inline-flex">
        <LivePage.live_toggle held={@held} testid={@id} />
      </span>
      <span
        id={"#{@id}-off"}
        role="status"
        data-testid={"#{@id}-reconnecting"}
        class="hidden h-9 items-center gap-2 rounded-[10px] max-[640px]:h-11 border border-[#ecebe6] bg-white px-3 text-[12px] font-bold text-[#6f6d68]"
      >
        <span class="mk-blink size-2 rounded-full bg-[#a6a49d]" />
        {gettext("Reconnecting")}
      </span>
    </span>
    """
  end

  @doc """
  "3 newer runs" and Go to the top, when rows arrived while the table `table` shows page 2 or later;
  nothing when none did. `count` is the page's `@newer[table]`.
  """
  attr(:table, :string, required: true)
  attr(:count, :any, default: nil)
  attr(:noun, :atom, values: [:runs, :workflows, :entries], default: :runs)

  @spec newer_line(map()) :: Phoenix.LiveView.Rendered.t()
  def newer_line(assigns) do
    ~H"""
    <div
      :if={(@count || 0) > 0}
      role="status"
      data-testid={"#{@table}-newer"}
      class="flex flex-wrap items-center justify-between gap-3 rounded-[13px] border border-[#e1dff8] bg-[#f6f5fe] px-4 py-2.5 text-[12.5px] font-semibold text-[#3b37a8]"
    >
      <span>{newer_words(@noun, @count)}</span>
      <button
        type="button"
        phx-click={
          JS.push("go_to_page", value: %{page: "1"}, target: "##{@table}")
          |> JS.push("automation_newer_seen", value: %{table: @table})
        }
        data-testid={"#{@table}-newer-top"}
        class="h-8 rounded-[9px] bg-[#17161a] px-3 text-[12px] font-bold text-white"
      >
        {gettext("Go to the top")}
      </button>
    </div>
    """
  end

  defp newer_words(:runs, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 newer run}}\n* {{{$count} newer runs}}",
        count: count
      )

  defp newer_words(:workflows, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 newer workflow}}\n* {{{$count} newer workflows}}",
        count: count
      )

  defp newer_words(:entries, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 newer entry}}\n* {{{$count} newer entries}}",
        count: count
      )
end
