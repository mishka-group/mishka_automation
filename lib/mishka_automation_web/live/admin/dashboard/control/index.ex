# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index do
  @moduledoc """
  The Control room (board "Control room: the live map and the trace explorer") at
  `/admin/dashboard/automation/control`, opened from the Overview: the whole install, live, or the
  one site a site admin has or a master picked.

    * The vital signs: the runs going now and the site's places for them (its runs at once), the
      runs of today and of the last minute, the model calls and the tool calls a minute, the cards
      waiting for the reader and the spend of the month, each with its line of the last two
      minutes (`MishkaAutomation.Spend.Page` for the model calls and the spend, shown to a reader
      of usage). Under the model calls stands how many are out now of the site's "Model calls at once", and how
      long the next one waits while every server is full.
    * The live map (`MishkaAutomationWeb.Control.Map`): what starts work, the work, who does it,
      what it uses and what guards it, joined by lines that carry each workflow's state. A focus
      (a state, a box, a project or a team) lights what it touches.
    * The log: every line the runs write (`MishkaAutomation.RunEvent`, read through
      `MishkaAutomation.Run.Log`), newest first, forty at a time, by level, source, words, who did
      it and (a master on All sites) site, or only a box's or a run's lines; the bars of the last two
      minutes over it.
    * The trace: one run's steps as spans on one timeline, with their tries, waits, held time and
      connection calls (`MishkaAutomationWeb.Control.Trace`). A run the reader cannot see (gone, or
      not of their site) says so in its place, as One run's page does.

  "Export the log" opens the export's form (`MishkaAutomationWeb.Control.Export`,
  `MishkaAutomation.LogExport`): which events (what the filters show now, with its count, the
  last hour or the last 24 hours), the format (JSON lines, CSV, OpenTelemetry), the levels and
  whether to leave out the text. With no line to export the form says so and keeps no request.
  A saved request is written by its job; the page follows it (`MishkaAutomation.Topics.log_export/1`),
  shows how far it got in the window, then says "The file is ready: automation-events.<format>
  with <n> events." and downloads it in a hidden frame. The bell keeps its link for 7 days.

  The focus, the filters, the window and the trace are in the address (`focus`, `level`,
  `source`, `q`, `by`, `site`, `box`, `trace`, `only`, `window`).

  It reads off its first paint (`start_async/3`) through `MishkaAutomationWeb.Control.Page`,
  whose moduledoc counts its queries. A site admin reads their site, a master the site picked,
  or every site on All sites.

  A read that does not come back (its task exits, a timeout) leaves no skeleton behind: the vital
  signs and the map, the log, and "Show 40 more" each say what could not be read, with Try again,
  and one warning goes to the server log. A later read of the map that fails keeps the map shown.

  Live: it follows the site's runs, workflows, cards and log lines, and what the map draws
  beside them: its connections (their health), its projects (their names), the people of its
  projects, the step types it turned off or on, its spend, its coding agents, its eval runs
  and what its checks found
  (`MishkaAutomation.Topics`). A burst of changes is read once
  (`MishkaCmsCoreWeb.Live.Admin.LivePage.soon/2`): a run, a workflow, a card or any of those
  reads the vital signs and the map again, at most once every two seconds
  (`refresh_every/0`; a change sooner waits for its turn, and the changes that wait with it are
  read with it), a log line reads the lines newer
  than the newest shown, which slide in on top (a stream), and an open trace is read again while
  its run goes. "Live tail. Pause" holds the page (`LivePage.hold/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_control, :read]` once the vital signs and the map are shown, with
      the measurements `:workflows`, `:running` and `:alerts` (the alerts on the log), and the
      metadata `:site_id`.
    * `[:mishka_cms, :automation_control, :log]` once lines are shown, with the measurements
      `:lines` (the lines it added) and `:matched` (the lines its filters keep), and the metadata
      `:site_id` and `:newer` (true for the lines that arrived live).
    * `[:mishka_cms, :automation_control, :trace]` once a trace is shown, with the measurement
      `:spans` and the metadata `:run_id`.
    * `[:mishka_cms, :automation_control, :receipt_trace]` once the trace of a receipt is shown or
      read again, with the measurement `:stages` and the metadata `:receipt_id`.

  ## Receipts

  The saved agent receipts (#82, `MishkaAutomation.Receipt`) are lines of the log beside the
  runs', source "Receipts", newest first by time (`MishkaAutomationWeb.Control.Receipts.merge/4`
  pages both). While the source is on, Status, Who and Operation narrow them (`rstatus=`,
  `rsource=`, `op=`, `rnode=` in the address). A receipt's trace id opens its stages (`receipt=`; a page
  opened on one, as "Open the receipt" of a card does, goes to its trace), read
  again when the site's events topic (`MishkaAutomation.Topics.events/1`) says a receipt was
  saved, so a late stage shows by itself.
  """

  use MishkaCmsCore.ExtensionLiveView

  require Logger

  alias MishkaAutomation.{Alert, LogExport, Receipt, RunEvent, Scope}
  alias MishkaAutomation.Alert.{OnReceipts, Watch}
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Receipts.Links
  alias MishkaAutomation.Receipts.Log, as: ReceiptLog
  alias MishkaAutomation.Resources.Checks.ReceiptReader
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, RecordSite, Routes, UIAdapter}
  alias MishkaAutomationWeb.Control.{Alerts, Export, LineFacts, MapZoom, Memory, Page, Parts}
  alias MishkaAutomationWeb.Control.Map, as: MapLayout
  alias MishkaAutomationWeb.Control.{ReceiptParts, Receipts, ReceiptTrace, Trace}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, Windows}

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.control_room")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  @read_event [:mishka_cms, :automation_control, :read]
  @log_event [:mishka_cms, :automation_control, :log]
  @trace_event [:mishka_cms, :automation_control, :trace]
  @receipt_trace_event [:mishka_cms, :automation_control, :receipt_trace]
  @states ~w(wait fail run)
  @params ~w(focus level source q by site box trace only window op rstatus rsource rnode receipt)
  @receipt_args [:op, :rstatus, :rsource, :rnode, :receipt_id]

  @doc "The telemetry event of the vital signs and the map shown, see the moduledoc."
  @spec read_event() :: [atom()]
  def read_event, do: @read_event

  @doc "The telemetry event of log lines shown, see the moduledoc."
  @spec log_event() :: [atom()]
  def log_event, do: @log_event

  @doc """
  How often, at most, a change reads the vital signs and the map again, in milliseconds: two
  seconds, or `config :mishka_automation, :control_refresh_every` (a test sets 0).
  """
  @spec refresh_every() :: non_neg_integer()
  def refresh_every, do: Application.get_env(:mishka_automation, :control_refresh_every, 2_000)

  @doc "The telemetry event of a trace shown, see the moduledoc."
  @spec trace_event() :: [atom()]
  def trace_event, do: @trace_event

  @doc "The telemetry event of the trace of a receipt shown, see the moduledoc."
  @spec receipt_trace_event() :: [atom()]
  def receipt_trace_event, do: @receipt_trace_event

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(
        page_title: gettext("Control room"),
        params: %{},
        zone: RunList.zone(user.site_id),
        reads_receipts?: ReceiptReader.reads?(user)
      )
      |> assign(data: nil, graph: nil, view: nil, focus: nil, box: nil, dirty: MapSet.new())
      |> assign(args: nil, filters: %{}, log: nil, trace: nil, trace_read: nil, rtrace: nil)
      |> assign(rdays: nil, rdays_of: nil)
      |> assign(land: receipt_param(params["receipt"]))
      |> assign(download: nil, sheet: nil, map_zoom: "fit", map_fit: nil)
      |> assign(export_round: 0, export_defaults: nil, writing: nil)
      |> assign(alerting?: false, alert_round: 0, alert_open: nil)
      |> assign(read_failed?: false, log_failed?: false, more_failed?: false)
      |> assign(sites: sites(socket.assigns))
      |> stream_configure(:lines, dom_id: & &1.id)
      |> stream(:lines, [])
      |> MishkaAutomationWeb.Live.follow(&topics/1)
      |> MishkaGervaz.Toast.attach()
      |> Ask.attach()
      |> Windows.attach(start_over: :alert_round)
      |> Leave.attach(params: [])
      |> Memory.attach()

    {:ok, new_socket}
  end

  defp topics(site_id),
    do:
      Topics.runs(site_id) ++
        Topics.workflows(site_id) ++
        Topics.cards(site_id) ++
        Topics.log(site_id) ++
        Topics.events(site_id) ++
        Topics.alerts(site_id) ++
        Topics.connections(site_id) ++
        Topics.members(site_id) ++
        Topics.projects(site_id) ++
        Topics.step_type_switches(site_id) ++
        Topics.spend(site_id) ++
        Topics.models(site_id) ++
        Topics.skills(site_id) ++
        Topics.coding(site_id) ++
        Topics.eval_runs(site_id) ++ Topics.findings(site_id)

  defp sites(%{all_sites: true}),
    do:
      SiteState.get_active_sites()
      |> Enum.map(&Map.take(&1, [:id, :name]))
      |> Enum.sort_by(& &1.name)

  defp sites(_one_site), do: nil

  # The map's workflow boxes name their site for a master, on All sites or one picked site; a
  # site's admin sees only their own site, so the line stays out. The names come from the site
  # cache, no query.
  defp map_graph(data, %{current_user: user, all_sites: all_sites?}) do
    site_names =
      case AdminSite.master?(user) do
        true -> Map.new(SiteState.get_active_sites(), &{&1.id, &1.name})
        false -> %{}
      end

    MapLayout.graph(data, all_sites?, site_names)
  end

  @impl true
  def handle_params(params, _uri, socket) do
    params = Helpers.address(params, @params)
    trace = Helpers.uuid(params["trace"])
    receipt = receipt_param(params["receipt"])

    filters = %{
      level: Helpers.pick(params["level"], Enum.map(Log.levels(), &to_string/1), "info"),
      source: Log.source_list(params["source"]),
      q: String.slice(params["q"] || "", 0, 120),
      by: Helpers.pick(params["by"], Log.writers(), ""),
      site: site_param(params["site"], socket.assigns.sites),
      box: box_param(params["box"]),
      trace: trace,
      receipt: receipt,
      only?: params["only"] == "1" and (trace != nil or receipt != nil),
      op: op_param(params["op"]),
      rstatus: params["rstatus"] |> ReceiptLog.status() |> word(),
      rsource: params["rsource"] |> ReceiptLog.who_atom() |> word(),
      rnode: node_param(params["rnode"]),
      window: Helpers.pick(params["window"], Enum.map(Log.windows(), &elem(&1, 0)), "hour")
    }

    new_socket =
      socket
      |> assign(params: params, filters: filters, focus: focus(params["focus"]))
      |> read_first()
      |> read_log()
      |> read_trace()
      |> read_rtrace()
      |> read_rdays()
      |> put_view()

    {:noreply, new_socket}
  end

  defp receipt_param(id) when is_binary(id) do
    if Regex.match?(~r/^rcpt_[a-z0-9]{1,60}$/, id), do: id
  end

  defp receipt_param(_id), do: nil

  defp op_param(name) when is_binary(name) do
    if Regex.match?(~r/^[A-Za-z0-9_.:\-]{1,200}$/, name), do: name
  end

  defp op_param(_name), do: nil

  defp node_param(name) when is_binary(name) do
    if Regex.match?(~r/^[A-Za-z0-9_.@:\-]{1,200}$/, name), do: name
  end

  defp node_param(_name), do: nil

  defp word(nil), do: nil
  defp word(atom), do: to_string(atom)

  defp focus(state) when state in @states, do: {:state, String.to_existing_atom(state)}
  defp focus("node:" <> id) when byte_size(id) in 1..80, do: {:node, id}
  defp focus(_none), do: nil

  defp site_param(site, sites) when is_list(sites) do
    if Enum.any?(sites, &(&1.id == site)), do: site, else: ""
  end

  defp site_param(_site, _one_site), do: ""

  defp box_param(id) when is_binary(id) do
    if MapLayout.events(id) == %{}, do: nil, else: id
  end

  defp box_param(_id), do: nil

  defp page_path(socket, changes) do
    query =
      socket.assigns.params
      |> Map.merge(changes)
      |> Enum.reject(fn {key, value} -> value in [nil, "", false] or default?(key, value) end)
      |> Enum.sort()

    Routes.control_path(query)
  end

  defp default?("level", "info"), do: true
  defp default?("window", "hour"), do: true
  defp default?(_key, _value), do: false

  defp patch(socket, changes),
    do: {:noreply, push_patch(socket, to: page_path(socket, changes), replace: true)}

  ## Reading the vital signs and the map

  defp read_first(%{assigns: %{data: nil}} = socket) do
    case connected?(socket) and not Map.get(socket.assigns, :reading?, false) do
      true -> socket |> assign(reading?: true) |> read_top()
      false -> socket
    end
  end

  defp read_first(socket), do: socket

  defp read_top(socket) do
    user = socket.assigns.current_user

    socket
    |> assign(top_at: now_ms(), top_due: nil)
    |> MishkaGervaz.Messages.start_async(:read, fn -> Page.read(user) end)
  end

  @impl true
  def handle_async(:read, {:ok, data}, socket) do
    :telemetry.execute(
      @read_event,
      %{workflows: data.work.total, running: data.runs.running, alerts: length(data.alerts)},
      %{site_id: socket.assigns.current_user.site_id}
    )

    new_socket =
      socket
      |> assign(data: data, graph: map_graph(data, socket.assigns))
      |> assign(read_failed?: false)
      |> put_view()

    {:noreply, new_socket}
  end

  def handle_async(:read, {:exit, reason}, socket) do
    not_read("vital signs and map", reason)
    new_socket = assign(socket, read_failed?: is_nil(socket.assigns.data), reading?: false)
    {:noreply, new_socket}
  end

  def handle_async(:log, {:exit, reason}, socket) do
    not_read("log", reason)
    {:noreply, assign(socket, :log_failed?, true)}
  end

  def handle_async(:more, {:exit, reason}, socket) do
    not_read("older events", reason)
    {:noreply, assign(socket, :more_failed?, true)}
  end

  def handle_async(:log, {:ok, {args, {lines, more?, keyset}, counts, bars, read_at}}, socket) do
    new_socket =
      case args == socket.assigns.args do
        true ->
          socket
          |> stream(:lines, Enum.map(lines, &row(&1, socket.assigns)), reset: true)
          |> assign(log: log_state(lines, more?, keyset, counts, bars, read_at))
          |> assign(log_failed?: false, more_failed?: false)
          |> told_log(length(lines), counts, false)

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:more, {:ok, {args, {lines, more?, keyset}}}, socket) do
    new_socket =
      case args == socket.assigns.args and socket.assigns.log != nil do
        true ->
          socket
          |> stream(:lines, Enum.map(lines, &row(&1, socket.assigns)))
          |> assign(:more_failed?, false)
          |> update(:log, &%{&1 | shown: &1.shown + length(lines), more?: more?, keyset: keyset})
          |> told_log(length(lines), socket.assigns.log.counts, false)

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:newer, {:ok, {args, lines, counts, bars, read_at}}, socket) do
    new_socket =
      case args == socket.assigns.args and socket.assigns.log != nil do
        true ->
          socket
          |> insert_newer(lines)
          |> update(:log, &%{&1 | counts: counts, bars: bars, rtop: read_at})
          |> told_log(length(lines), counts, true)

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:trace, {:ok, {run_id, {:ok, read}}}, socket) do
    new_socket =
      case socket.assigns.filters.trace == run_id do
        true ->
          site = RecordSite.whose(socket.assigns.current_user, read.run.site_id)
          trace = read |> Trace.build() |> Map.put(:site, site)
          :telemetry.execute(@trace_event, %{spans: length(trace.rows)}, %{run_id: run_id})
          assign(socket, trace: trace, trace_read: read)

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:trace, {:ok, {run_id, {:error, :not_found}}}, socket) do
    new_socket =
      case socket.assigns.filters.trace == run_id do
        true -> assign(socket, trace: %{run_id: run_id, gone?: true}, trace_read: nil)
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:rtrace, {:ok, {receipt_id, {:ok, trace}}}, socket) do
    new_socket =
      case socket.assigns.filters.receipt == receipt_id do
        true ->
          stages = Enum.sum_by(trace.groups, &length(&1.rows))

          :telemetry.execute(@receipt_trace_event, %{stages: stages}, %{
            receipt_id: receipt_id
          })

          assign(socket, rtrace: trace)

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:rtrace, {:ok, {receipt_id, {:error, :not_found}}}, socket) do
    new_socket =
      case socket.assigns.filters.receipt == receipt_id do
        true -> assign(socket, rtrace: %{receipt_id: receipt_id, gone?: true})
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_async(:rdays, {:ok, {asked, days}}, socket) do
    new_socket =
      if socket.assigns.rdays_of == asked, do: assign(socket, rdays: days), else: socket

    {:noreply, new_socket}
  end

  def handle_async(_name, {:exit, _reason}, socket), do: {:noreply, socket}

  defp not_read(part, reason),
    do: Logger.warning("The Control room could not read its #{part}: #{Raised.kinds(reason)}")

  ## Reading the log

  # The log reads again when its arguments change: a filter, the window, the box or "Only its
  # events". A new trace alone changes none of them.
  defp read_log(socket) do
    case connected?(socket) do
      true ->
        args = log_args(socket.assigns)

        case args == socket.assigns.args do
          true -> socket
          false -> socket |> assign(args: args, log: nil) |> start_log(args)
        end

      false ->
        socket
    end
  end

  defp start_log(socket, args) do
    user = socket.assigns.current_user
    read = read_args(args)

    MishkaGervaz.Messages.start_async(socket, :log, fn ->
      read_at = DateTime.utc_now()

      {args, log_page(user, read, {nil, nil}), log_counts(user, read), log_bars(user, read),
       read_at}
    end)
  end

  # A page of the log: the runs' lines and the receipts, a page of each read after its own
  # keyset, the newest `Page.page_size/0` of both shown (`Receipts.merge/4`).
  defp log_page(user, read, {run_after, receipt_after}) do
    size = Page.page_size()

    lines =
      case ReceiptLog.runs_shown?(read) do
        true -> Page.log(user, run_args(read), run_after)
        false -> {[], false, nil}
      end

    receipts = Receipts.page(user, read, receipt_after, size)

    {shown, run_keyset, receipt_keyset, more?} =
      Receipts.merge(lines, receipts, {run_after, receipt_after}, size)

    {shown, more?, {run_keyset, receipt_keyset}}
  end

  defp log_counts(user, read) do
    runs =
      case ReceiptLog.runs_shown?(read) do
        true -> Page.log_counts(user, run_args(read))
        false -> %{total: 0, levels: Map.new(Log.levels(), &{&1, 0}), sources: %{}}
      end

    receipts = Receipts.counts(user, read)

    %{
      total: runs.total + receipts.total,
      levels: Map.merge(runs.levels, receipts.levels, fn _level, one, two -> one + two end),
      sources: Map.put(runs.sources, :receipt, receipts.receipt),
      runs: runs,
      receipts: receipts
    }
  end

  defp log_bars(user, read) do
    case ReceiptLog.runs_shown?(read) do
      true -> Page.bars(user, run_args(read))
      false -> Page.bars(user, read |> run_args() |> Map.put(:source, "receipt"))
    end
  end

  # What the runs' lines are read with: the receipts' own arguments left out.
  defp run_args(read), do: Map.drop(read, @receipt_args)

  defp since(args),
    do: DateTime.add(DateTime.utc_now(), -Log.window(args.window), :second)

  defp log_args(assigns) do
    filters = assigns.filters

    %{
      level: filters.level,
      source: Enum.join(filters.source, ","),
      q: Value.blank(filters.q),
      by: Value.blank(filters.by),
      site_id: Value.blank(filters.site),
      run_id: if(filters.only?, do: filters.trace),
      receipt_id: if(filters.only?, do: filters.receipt),
      op: filters.op,
      rstatus: filters.rstatus,
      rsource: filters.rsource,
      rnode: filters.rnode,
      window: filters.window
    }
    |> Map.merge(box_args(filters.box))
    |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.put_new(:window, "hour")
  end

  defp box_args(nil), do: %{}
  defp box_args(box), do: MapLayout.events(box)

  defp read_args(args), do: args |> Map.delete(:window) |> Map.put(:since, since(args))

  defp log_state(lines, more?, keyset, counts, bars, read_at) do
    %{
      shown: length(lines),
      more?: more?,
      keyset: keyset,
      top: top(lines, 0),
      rtop: read_at,
      counts: counts,
      bars: bars
    }
  end

  defp top(lines, top) do
    lines
    |> Enum.filter(&match?(%RunEvent{}, &1))
    |> Enum.map(& &1.seq)
    |> Enum.max(fn -> top end)
    |> max(top)
  end

  defp time(%RunEvent{at: at}), do: at
  defp time(%Receipt{finished_at: at}), do: at

  defp insert_newer(socket, []), do: socket

  defp insert_newer(socket, lines) do
    rows = lines |> Enum.sort_by(&time/1, DateTime) |> Enum.map(&row(&1, socket.assigns))

    socket
    |> then(fn socket -> Enum.reduce(rows, socket, &stream_insert(&2, :lines, &1, at: 0)) end)
    |> update(:log, &%{&1 | shown: &1.shown + length(lines), top: top(lines, &1.top)})
  end

  defp told_log(socket, added, counts, newer?) do
    :telemetry.execute(
      @log_event,
      %{lines: added, matched: matched(counts, socket.assigns.args)},
      %{site_id: socket.assigns.current_user.site_id, newer: newer?}
    )

    socket
  end

  @doc false
  def filtered?(%{level: level}) when level in ["warn", "error"], do: true
  def filtered?(args), do: map_size(Map.drop(args, [:window, :level])) > 0

  @doc false
  def matched(%{levels: levels}, args),
    do: Map.get(levels, Log.level_atom(args[:level] || "debug"), 0)

  ## Reading the trace

  defp read_trace(socket) do
    case {connected?(socket), socket.assigns.filters.trace, socket.assigns.trace} do
      {false, _run_id, _trace} ->
        socket

      {true, nil, _trace} ->
        assign(socket, trace: nil, trace_read: nil)

      {true, run_id, %{run_id: run_id}} ->
        socket

      {true, run_id, _other} ->
        start_trace(socket, run_id)
    end
  end

  defp start_trace(socket, run_id) do
    reader = RecordSite.reader(socket.assigns.current_user)

    MishkaGervaz.Messages.start_async(socket, :trace, fn ->
      {run_id, Page.trace(reader, run_id)}
    end)
  end

  ## Reading the trace of a receipt

  defp read_rtrace(socket) do
    case {connected?(socket), socket.assigns.filters.receipt, socket.assigns.rtrace} do
      {false, _receipt_id, _trace} -> socket
      {true, nil, _trace} -> assign(socket, rtrace: nil)
      {true, receipt_id, %{receipt_id: receipt_id}} -> socket
      {true, receipt_id, _other} -> start_rtrace(socket, receipt_id)
    end
  end

  defp start_rtrace(socket, receipt_id) do
    %{current_user: user, zone: zone} = socket.assigns

    MishkaGervaz.Messages.start_async(socket, :rtrace, fn ->
      case user |> RecordSite.reader() |> Receipts.trace(receipt_id) do
        {:ok, receipt} ->
          site = RecordSite.whose(user, receipt.site_id)

          {receipt_id,
           {:ok, ReceiptTrace.build(receipt, zone, site: site, link: Links.link(receipt, user))}}

        {:error, :not_found} ->
          {receipt_id, {:error, :not_found}}
      end
    end)
  end

  ## Reading the receipts of each day

  # Shown while the Receipts source is on, read again when the operation or the site changes.
  defp read_rdays(%{assigns: %{filters: filters, rdays_of: read}} = socket) do
    asked = %{op: filters.op, site_id: Value.blank(filters.site)}
    shown? = socket.assigns.reads_receipts? and :receipt in (filters.source || [])

    case {connected?(socket), shown?} do
      {true, true} when asked != read -> start_rdays(assign(socket, rdays_of: asked), asked)
      {_connected?, true} -> socket
      {_connected?, false} -> assign(socket, rdays: nil, rdays_of: nil)
    end
  end

  defp start_rdays(socket, asked) do
    user = socket.assigns.current_user

    MishkaGervaz.Messages.start_async(socket, :rdays, fn ->
      {asked, Receipts.days(user, asked)}
    end)
  end

  ## Live

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:log_export:" <> _id} = message,
        socket
      ),
      do: {:noreply, exported(socket, message)}

  # A coding agent writes many lines a minute, and none of them changes a number of the map.
  def handle_info(%Phoenix.Socket.Broadcast{event: "line"}, socket), do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic} = message, socket) do
    part =
      cond do
        String.starts_with?(topic, "automation:run_event:") -> :log
        String.ends_with?(topic, ":events") -> :receipts
        true -> :top
      end

    new_socket =
      socket
      |> update(:dirty, &MapSet.put(&1, part))
      |> LivePage.heard_row(message, %{}, &refresh/1)

    {:noreply, new_socket}
  end

  def handle_info(:read_top, socket), do: {:noreply, read_top(socket)}

  def handle_info({:form_saved, :create, %Alert{} = alert}, socket) do
    new_socket =
      socket
      |> Windows.close(Alerts.window_id())
      |> assign(:alerting?, false)
      |> MishkaGervaz.Toast.push(
        :ok,
        gettext("The alert \"{$name}\" watches the log now.", name: alert.name),
        undo: {:alert_gone, alert.id}
      )
      |> read_top()

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %LogExport{} = export}, socket) do
    Enum.each(Topics.log_export(export.id), &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
    writing = %{id: export.id, holds: export.holds, written: 0, count: export.count}
    {:noreply, assign(socket, :writing, writing)}
  end

  def handle_info({:form_cancelled, LogExport}, socket),
    do: {:noreply, Windows.close(socket, Export.window_id())}

  def handle_info({:form_cancelled, Alert}, socket),
    do: {:noreply, socket |> Windows.close(Alerts.window_id()) |> assign(:alerting?, false)}

  def handle_info({:toast_undo, {:alert_gone, id}}, socket) do
    user = socket.assigns.current_user
    action = if Scope.master?(user), do: :master_list, else: :list

    new_socket =
      with {:ok, alert} <- Ash.get(Alert, id, action: action, actor: user, tenant: user.site_id),
           :ok <- Scope.destroy(alert, :destroy, user) do
        read_top(socket)
      else
        _gone -> socket
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:alert_back, attrs, site_id}}, socket) do
    {_changed, new_socket} = Alerts.restore(socket, attrs, site_id)
    {:noreply, read_top(new_socket)}
  end

  def handle_info({:gervaz_filter, "control-log-filters", values}, socket) do
    q = String.slice(String.trim(values[:q] || ""), 0, 120)
    patch(socket, %{"q" => q, "by" => values[:by], "site" => values[:site]})
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # The job of the export this page asked for: how far it got, then its file or why there is none.
  defp exported(socket, %{event: "progress"} = message), do: Helpers.progressed(socket, message)

  defp exported(socket, %{event: event, payload: %{id: id, state: :ready} = ended})
       when event in ["build", "fail"] do
    Enum.each(Topics.log_export(id), &Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1))

    socket
    |> ended(id)
    |> assign(:download, Routes.log_export_path(id))
    |> MishkaGervaz.Toast.push(:ok, Export.ready_text(ended), ms: 7000)
  end

  defp exported(socket, %{event: event, payload: %{id: id} = ended})
       when event in ["build", "fail"] do
    Enum.each(Topics.log_export(id), &Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1))

    socket
    |> ended(id)
    |> MishkaGervaz.Toast.push(:error, Export.failed_text(ended), ms: 8000)
  end

  defp exported(socket, _message), do: socket

  defp ended(%{assigns: %{writing: %{id: id}}} = socket, id) do
    socket
    |> Windows.close(Export.window_id())
    |> assign(writing: nil, export_defaults: nil)
  end

  defp ended(socket, _other_id), do: socket

  # One read for every part a burst changed: the vital signs and the map, the lines newer than the
  # newest shown, and a trace whose run still goes.
  defp refresh(socket) do
    dirty = socket.assigns.dirty

    socket
    |> assign(dirty: MapSet.new())
    |> refresh_top(MapSet.member?(dirty, :top))
    |> refresh_log(MapSet.member?(dirty, :log) or MapSet.member?(dirty, :receipts))
    |> refresh_trace(MapSet.size(dirty) > 0)
    |> refresh_rtrace(MapSet.member?(dirty, :receipts))
    |> refresh_rdays(MapSet.member?(dirty, :receipts))
  end

  defp refresh_top(%{assigns: %{top_due: due}} = socket, true) when is_reference(due), do: socket

  defp refresh_top(socket, true) do
    every = refresh_every()
    wait = Map.get(socket.assigns, :top_at, -every) + every - now_ms()

    case wait > 0 do
      true -> assign(socket, :top_due, Process.send_after(self(), :read_top, wait))
      false -> read_top(socket)
    end
  end

  defp refresh_top(socket, false), do: socket

  defp now_ms, do: System.monotonic_time(:millisecond)

  defp refresh_log(%{assigns: %{log: %{top: top, rtop: rtop}, args: args}} = socket, true) do
    user = socket.assigns.current_user
    read = read_args(args)

    MishkaGervaz.Messages.start_async(socket, :newer, fn ->
      read_at = DateTime.utc_now()

      lines =
        case ReceiptLog.runs_shown?(read) do
          true -> Page.newer(user, run_args(read), top)
          false -> []
        end

      {args, lines ++ Receipts.newer(user, read, rtop), log_counts(user, read),
       log_bars(user, read), read_at}
    end)
  end

  defp refresh_log(socket, _dirty), do: socket

  defp refresh_trace(
         %{assigns: %{trace_read: %{run: %{finished_at: nil, id: id}}}} = socket,
         true
       ),
       do: start_trace(socket, id)

  defp refresh_trace(socket, _changed), do: socket

  # An open trace of a receipt is read again when receipts are saved: a late stage changes it.
  defp refresh_rtrace(%{assigns: %{rtrace: %{receipt_id: id}}} = socket, true),
    do: start_rtrace(socket, id)

  defp refresh_rtrace(socket, _saved), do: socket

  defp refresh_rdays(%{assigns: %{rdays_of: %{} = asked}} = socket, true),
    do: start_rdays(socket, asked)

  defp refresh_rdays(socket, _saved), do: socket

  ## What the person presses

  @impl true
  def handle_event("memory_" <> _rest = event, params, socket),
    do: {:noreply, Memory.event(event, params, socket)}

  def handle_event("focus", %{"focus" => focus}, socket) do
    socket
    |> assign(:sheet, nil)
    |> patch(%{"focus" => if(focus(focus), do: focus)})
  end

  def handle_event("map_zoom", %{"fit" => fit}, socket),
    do: {:noreply, assign(socket, :map_fit, MapZoom.read_fit(fit))}

  def handle_event("map_zoom", %{"zoom" => zoom}, socket) when is_number(zoom),
    do: {:noreply, assign(socket, :map_zoom, MapZoom.pinch(zoom, socket.assigns.map_fit))}

  def handle_event("map_zoom", %{"to" => to}, socket) do
    %{map_zoom: zoom, map_fit: fit} = socket.assigns
    {:noreply, assign(socket, :map_zoom, MapZoom.press(zoom, to, fit))}
  end

  def handle_event("sheet", %{"box" => ""}, socket), do: {:noreply, assign(socket, :sheet, nil)}

  def handle_event("sheet", %{"box" => box}, socket) when byte_size(box) <= 120,
    do: {:noreply, assign(socket, :sheet, box)}

  def handle_event("pick", %{"project" => ""}, socket), do: patch(socket, %{"focus" => nil})

  def handle_event("pick", %{"project" => id}, socket),
    do: patch(socket, %{"focus" => "node:prj:" <> id})

  def handle_event("pick", %{"team" => ""}, socket), do: patch(socket, %{"focus" => nil})

  def handle_event("pick", %{"team" => id}, socket),
    do: patch(socket, %{"focus" => "node:" <> id})

  def handle_event("events", %{"box" => box}, socket),
    do: patch(socket, %{"box" => box_param(box)})

  def handle_event("level", %{"level" => level}, socket), do: patch(socket, %{"level" => level})

  def handle_event("source", %{"source" => source}, socket) do
    picked = socket.assigns.filters.source

    sources =
      case Log.source_atom(source) do
        nil -> picked
        source -> if source in picked, do: picked -- [source], else: picked ++ [source]
      end

    patch(socket, %{"source" => Enum.join(sources, ",")})
  end

  def handle_event("clear_filters", _params, socket) do
    patch(socket, %{
      "q" => nil,
      "by" => nil,
      "site" => nil,
      "source" => nil,
      "box" => nil,
      "only" => nil,
      "op" => nil,
      "rstatus" => nil,
      "rsource" => nil,
      "rnode" => nil,
      "level" => "debug"
    })
  end

  def handle_event("receipt_trace", %{"receipt" => id, "open" => _open}, socket) do
    case receipt_param(id) do
      nil -> {:noreply, socket}
      id when id == socket.assigns.filters.receipt -> {:noreply, socket}
      id -> patch(socket, %{"receipt" => id, "trace" => nil, "only" => nil})
    end
  end

  def handle_event("receipt_trace", %{"receipt" => id}, socket) do
    case receipt_param(id) do
      id when is_nil(id) or id == socket.assigns.filters.receipt ->
        patch(socket, %{"receipt" => nil, "only" => nil})

      id ->
        patch(socket, %{"receipt" => id, "trace" => nil, "only" => nil})
    end
  end

  def handle_event("receipt_filter", %{"key" => key, "pick" => value}, socket)
      when key in ["rstatus", "rsource"] do
    picked = Map.get(socket.assigns.filters, String.to_existing_atom(key))
    patch(socket, %{key => if(picked == value, do: nil, else: value)})
  end

  def handle_event("receipt_op", %{"op" => op} = params, socket),
    do: patch(socket, %{"op" => op_param(op), "rnode" => node_param(params["rnode"])})

  def handle_event("trace", %{"run" => run_id, "open" => _open}, socket) do
    case Helpers.uuid(run_id) do
      nil -> {:noreply, socket}
      id when id == socket.assigns.filters.trace -> {:noreply, socket}
      id -> patch(socket, %{"trace" => id, "receipt" => nil})
    end
  end

  def handle_event("trace", %{"run" => run_id}, socket) do
    current = socket.assigns.filters.trace

    case Helpers.uuid(run_id) do
      id when is_nil(id) or id == current -> patch(socket, %{"trace" => nil, "only" => nil})
      id -> patch(socket, %{"trace" => id, "receipt" => nil})
    end
  end

  def handle_event("trace_only", _params, socket) do
    patch(socket, %{"only" => if(socket.assigns.filters.only?, do: nil, else: "1")})
  end

  def handle_event("more", _params, %{assigns: %{log: %{more?: true, keyset: keyset}}} = socket) do
    user = socket.assigns.current_user
    args = socket.assigns.args
    read = read_args(args)

    {:noreply,
     MishkaGervaz.Messages.start_async(socket, :more, fn ->
       {args, log_page(user, read, keyset)}
     end)}
  end

  def handle_event("retry_read", _params, socket) do
    new_socket = socket |> assign(read_failed?: false, reading?: true) |> read_top()
    {:noreply, new_socket}
  end

  def handle_event("retry_log", _params, socket) do
    new_socket = socket |> assign(log_failed?: false, args: nil) |> read_log()
    {:noreply, new_socket}
  end

  def handle_event("retry_more", params, socket),
    do: handle_event("more", params, assign(socket, :more_failed?, false))

  def handle_event("older", _params, socket) do
    case Log.older(socket.assigns.filters.window) do
      nil -> {:noreply, socket}
      window -> patch(socket, %{"window" => window})
    end
  end

  def handle_event("export", _params, %{assigns: %{args: args, log: %{counts: counts}}} = socket)
      when is_map(args) do
    shown = %{runs: matched(counts.runs, args), receipts: matched(counts.receipts, args)}
    user = socket.assigns.current_user
    defaults = Export.defaults(read_args(args), args[:level] || "debug", shown, user)

    new_socket =
      socket
      |> assign(export_defaults: defaults, writing: nil)
      |> update(:export_round, &(&1 + 1))
      |> Windows.open(Export.window_id())

    {:noreply, new_socket}
  end

  def handle_event("new_alert", _params, socket) do
    new_socket =
      socket
      |> assign(:alerting?, true)
      |> update(:alert_round, &(&1 + 1))
      |> Windows.open(Alerts.window_id())

    {:noreply, new_socket}
  end

  def handle_event("alert", %{"id" => id}, socket) do
    new_socket =
      case Alerts.entry(socket.assigns.data, id) do
        nil -> socket
        _entry -> socket |> assign(:alert_open, id) |> Windows.open(Alerts.drawer_id(), :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("show_alert", %{"id" => id}, socket) do
    case Alerts.entry(socket.assigns.data, id) do
      nil ->
        {:noreply, socket}

      %{alert: alert} ->
        socket
        |> Windows.close(Alerts.drawer_id())
        |> assign(:alert_open, nil)
        |> patch(Map.merge(%{"q" => nil, "source" => nil}, Watch.log_params(alert)))
    end
  end

  def handle_event(event, params, socket)
      when event in ~w(mute_alert snooze_alert delete_alert do_delete_alert) do
    case Alerts.press(event, params, socket) do
      {:ok, new_socket} -> {:noreply, read_top(new_socket)}
      {:same, new_socket} -> {:noreply, new_socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the template draws

  defp put_view(%{assigns: %{graph: nil}} = socket), do: socket

  defp put_view(socket) do
    %{graph: graph, data: data, focus: focus} = socket.assigns
    lit = MapLayout.lit(graph, MapLayout.seeds(graph, focus))

    assign(socket,
      view: %{
        map: MapLayout.layout(graph, lit),
        counts: counts(graph, data.work),
        focus_label: focus_label(graph, focus),
        box_label: box_label(graph, socket.assigns.filters.box),
        vitals: vitals(data, socket.assigns),
        picks: picks(graph, focus),
        site_pick: site_pick(socket.assigns),
        head: head_words(data, graph, socket.assigns)
      }
    )
  end

  # The focus chips count every workflow in each state, not only the ones the map draws.
  defp counts(graph, work) do
    %{
      all: length(graph.nodes),
      wait: work.states.waiting,
      fail: work.states.failing,
      run: work.states.running
    }
  end

  defp focus_label(_graph, nil), do: nil
  defp focus_label(_graph, {:state, :wait}), do: gettext("Needs you")
  defp focus_label(_graph, {:state, :fail}), do: gettext("Failing")
  defp focus_label(_graph, {:state, :run}), do: gettext("Running")

  defp focus_label(graph, {:node, id}) do
    case Enum.find(graph.nodes, &(&1.id == id)) do
      nil -> gettext("a box")
      node -> node.name
    end
  end

  defp box_label(_graph, nil), do: nil

  defp box_label(graph, id) do
    case Enum.find(graph.nodes, &(&1.id == id)) do
      nil -> gettext("one box")
      node -> node.name
    end
  end

  defp head_words(data, graph, assigns) do
    where =
      case assigns do
        %{all_sites: true} -> gettext("every site")
        _one_site -> site_name(assigns.current_user.site_id)
      end

    %{
      where: where,
      workflows:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
          count: OverviewParts.number(data.work.total),
          count: data.work.total
        ),
      boxes: length(graph.nodes)
    }
  end

  @doc false
  def head(words, nil, _window) do
    gettext(
      "Everything that happens on {$where}, on one map and in one log. {$workflows}, {$boxes} boxes on the map.",
      words
    )
  end

  def head(words, log, window) do
    events =
      gettext(".input {$count :number}\n.match $count\none {{1 event}}\n* {{{$count} events}}",
        count: OverviewParts.number(log.counts.total),
        count: log.counts.total
      )

    gettext(
      "Everything that happens on {$where}, on one map and in one log. {$workflows}, {$boxes} boxes on the map, {$events} in {$window}.",
      Map.merge(words, %{events: events, window: window_words(window)})
    )
  end

  @doc false
  def export_where(%{all_sites: true}),
    do: gettext("Events of every site, each with its site's name.")

  def export_where(%{current_user: user}),
    do: gettext("Events of {$site}.", site: site_name(user.site_id))

  # A person of one site, and a master who picked one, see that site only.
  defp title(nil), do: gettext("The whole install, live")
  defp title(_site_id), do: gettext("This site, live")

  defp site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _missing -> gettext("this site")
    end
  end

  defp vitals(data, assigns) do
    %{runs: runs, pulse: pulse, cards: cards} = data
    calls = data.model_calls
    tools = data.tool_calls
    month = data.spend

    [
      %{
        key: "running",
        label: gettext("Running now"),
        value: OverviewParts.number(runs.running),
        note: running_note(runs.running, pulse, assigns),
        phone_note:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 run today}}\n* {{{$number} runs today}}",
            number: OverviewParts.number(runs.total),
            count: runs.total
          ),
        ink: "#6d69e6",
        fill: "rgba(109,105,230,0.12)",
        spark: pulse.flight,
        href: Routes.runs_path(state: "running"),
        blink: runs.running > 0,
        phone: true,
        order: 1
      },
      %{
        key: "today",
        label: gettext("Runs today"),
        value: OverviewParts.number(runs.total),
        note:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 started in the last minute}}\n* {{{$count} started in the last minute}}",
            count: pulse.last_minute
          ),
        ink: "#1f9d6b",
        fill: "rgba(31,157,107,0.12)",
        spark: pulse.started,
        href: Routes.runs_path(range: "today"),
        blink: false,
        phone: false,
        order: 5
      },
      %{
        key: "models",
        label: gettext("Model calls a minute"),
        short: gettext("Model calls a min"),
        value: (calls && Localized.number(calls.count)) || "—",
        note: calls_note(data.calls_out, calls),
        phone_note: calls && tokens_note(calls),
        ink: "#6d69e6",
        fill: "rgba(109,105,230,0.12)",
        spark: (calls && calls.spans) || List.duplicate(0, 12),
        href: Routes.settings_path("models"),
        blink: false,
        phone: true,
        order: 3
      },
      %{
        key: "tools",
        label: gettext("Tool calls a minute"),
        short: gettext("Tool calls a min"),
        value: Localized.number(tools.count),
        note: gettext("{$count} refused or failed", count: tools.bad),
        ink: "#3d55b8",
        fill: "rgba(61,85,184,0.12)",
        spark: tools.spans,
        href: Routes.library_path(),
        blink: false,
        phone: true,
        order: 4
      },
      %{
        key: "waiting",
        label: gettext("Cards waiting for you"),
        short: gettext("Waiting for you"),
        value: OverviewParts.number(cards.deck.waiting),
        note: waiting_note(cards.deck),
        ink: "#e0a23a",
        fill: "rgba(224,162,58,0.16)",
        spark: cards.asks,
        href: Routes.decisions_path(),
        blink: cards.deck.waiting > 0,
        phone: true,
        order: 2
      },
      %{
        key: "spend",
        label: gettext("Spend this month"),
        value: (month && Words.dollars(month.spent, month.unpriced_calls)) || "—",
        note: Helpers.spend_note(month),
        ink: "#17161a",
        fill: "rgba(23,22,26,0.07)",
        spark: spend_spark(calls),
        href: Routes.trust_path(),
        blink: false,
        phone: false,
        order: 6
      }
    ]
  end

  defp calls_note(nil, _calls), do: gettext("Not shown for your role")

  # A job waits under a second for its place as a matter of course.
  defp calls_note(%{behind: behind} = out, _calls) when behind >= 1000,
    do:
      gettext("{$out}, the next in line waits {$time}",
        out: out_note(out),
        time: RunPage.ms(behind)
      )

  defp calls_note(out, calls),
    do: gettext("{$out}, {$tokens}", out: out_note(out), tokens: tokens_note(calls))

  defp out_note(%{out: out, limit: limit}),
    do: gettext("{$count} of {$limit} out now", count: out, limit: limit)

  defp tokens_note(%{tokens: tokens}),
    do: gettext("{$tokens} tokens", tokens: OverviewParts.number(tokens))

  # The spend of each span of the last two minutes, in cents, as the vital's line draws it.
  defp spend_spark(nil), do: List.duplicate(0, 12)

  defp spend_spark(%{spend: spend}),
    do: Enum.map(spend, &(&1 |> Decimal.mult(100) |> Decimal.to_float()))

  defp running_note(running, %{at_once: at_once, busy: busy}, %{all_sites: true}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run, {$busy} of {$at_once} places in use on every site}}\n* {{{$count} runs, {$busy} of {$at_once} places in use on every site}}",
        busy: busy,
        at_once: at_once,
        count: running
      )

  defp running_note(running, %{at_once: at_once, busy: busy}, _assigns),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run, {$busy} of {$at_once} places in use}}\n* {{{$count} runs, {$busy} of {$at_once} places in use}}",
        busy: busy,
        at_once: at_once,
        count: running
      )

  defp waiting_note(%{waiting: 0}), do: gettext("All answered")

  defp waiting_note(%{soonest_until: %DateTime{} = until}),
    do: gettext("Soonest: {$time} left", time: DecisionParts.left(until))

  defp waiting_note(_deck), do: gettext("No end time")

  defp picks(graph, focus) do
    projects =
      for node <- graph.nodes,
          node.col == 1,
          node.head,
          node.project,
          do: {node.project, node.name}

    teams = for node <- graph.nodes, node.col == 2, node.minis, do: {node.id, node.name}

    project =
      case focus do
        {:node, "prj:" <> id} -> id
        _other -> ""
      end

    team =
      case focus do
        {:node, "team:" <> _rest = id} -> id
        _other -> ""
      end

    [
      %{
        name: "project",
        label: gettext("Project"),
        value: project,
        options: [{"", gettext("Any project")} | projects],
        hot: project != ""
      }
      | team_pick(teams, team)
    ]
  end

  # Nothing to pick from until the site has a team: the field is there, pale, and says why.
  defp team_pick([], _picked) do
    [
      %{
        name: "team",
        label: gettext("Team or bot"),
        value: "",
        options: [{"", gettext("Any team or bot")}],
        hot: false,
        off: gettext("Teams are not built yet.")
      }
    ]
  end

  defp team_pick(teams, picked) do
    [
      %{
        name: "team",
        label: gettext("Team or bot"),
        value: picked,
        options: [{"", gettext("Any team or bot")} | teams],
        hot: picked != ""
      }
    ]
  end

  defp site_pick(%{current_user: user} = assigns) do
    case AdminSite.master?(user) do
      true ->
        %{current_user: user, chosen: (assigns.all_sites && AdminSite.all()) || user.site_id}

      false ->
        nil
    end
  end

  @doc false
  def shown_counts(%{counts: counts}, _failed?), do: counts
  def shown_counts(nil, false), do: :loading
  def shown_counts(nil, _failed), do: nil

  @doc false
  def levels(counts) do
    for {value, label} <- [
          debug: gettext("Everything"),
          info: gettext("Info and up"),
          warn: gettext("Warnings"),
          error: gettext("Errors")
        ],
        do: %{value: to_string(value), label: label, count: counted(counts, :levels, value)}
  end

  # The log's own number, `:loading` before it is read, and none when it could not be.
  defp counted(%{} = counts, part, key), do: counts |> Map.fetch!(part) |> Map.get(key, 0)
  defp counted(not_read, _part, _key), do: not_read

  # The Receipts chip is left out for somebody who may not read receipts: a 0 would say that there
  # are none. One the address picked stays, with no number, so it can be taken off.
  @doc false
  def sources(counts, picked, reads_receipts?) do
    for source <- Log.log_sources(),
        mine? = source != :receipt or reads_receipts?,
        mine? or source in picked do
      count = if mine?, do: counted(counts, :sources, source)

      %{
        value: to_string(source),
        label: Parts.source_label(source),
        icon: Parts.source_icon(source),
        count: count,
        on?: source in picked
      }
    end
  end

  @doc false
  def filter_values(filters) do
    filters
    |> Map.take([:q, :by, :site])
    |> Map.reject(fn {_name, value} -> value in [nil, ""] end)
  end

  @doc false
  def window_words("day"), do: gettext("the last 24 hours")
  def window_words("week"), do: gettext("the last 7 days")
  def window_words(_hour), do: gettext("the last 60 minutes")

  @doc false
  def older_words(window) do
    case Log.older(window) do
      "day" -> gettext("Load the last 24 hours")
      "week" -> gettext("Load the last 7 days")
      nil -> nil
    end
  end

  @doc false
  def quiet?(%{counts: %{total: 0}}, args), do: not filtered?(args)
  def quiet?(_log, _args), do: false

  @doc false
  def empty_text(%{source: [:receipt]}, _quiet?, false),
    do:
      gettext(
        "You may not read receipts, so none is shown. The permission \"{$name}\" lets you read them.",
        name: OnReceipts.permission()
      )

  def empty_text(filters, quiet?, _reads_receipts?), do: empty_text(filters, quiet?)

  defp empty_text(filters, true) do
    gettext("No run wrote an event in {$window}. A run's events show here as it goes.",
      window: window_words(filters.window)
    )
  end

  defp empty_text(filters, false) do
    words = window_words(filters.window)

    first =
      case filters.q do
        "" -> gettext("No event of {$window} passes these filters.", window: words)
        q -> gettext("Nothing in {$window} holds \"{$q}\".", window: words, q: q)
      end

    first <> " " <> gettext("New events keep arriving, so this can change by itself.")
  end

  @doc false
  def sheet_node(%{map: %{nodes: nodes}}, id) when is_binary(id),
    do: Enum.find(nodes, &(&1.id == id))

  def sheet_node(_view, _id), do: nil

  ## A line of the log, as a row shows it

  defp row(%Receipt{} = receipt, assigns) do
    receipt
    |> ReceiptTrace.line(assigns.zone)
    |> Map.put(:site, row_site(receipt.site_id, assigns.sites))
  end

  defp row(line, assigns) do
    %{
      id: "line-#{line.seq}",
      seq: line.seq,
      run_id: line.run_id,
      time: Trace.clock(line.at, assigns.zone),
      level: line.level,
      source: Log.source_of(line.kind),
      message: line.message,
      who: who(line),
      took: took(line.meta),
      site: row_site(line.site_id, assigns.sites),
      trace: Log.trace_id(line.run_id),
      attrs: attrs(line, assigns),
      links: links(line, assigns.current_user),
      json: json(line)
    }
  end

  defp who(line) do
    case Log.by_of(line) do
      :person -> gettext("A person")
      :agent -> line.meta["agent"] || gettext("A coding agent")
      :system -> gettext("The system")
      :engine -> gettext("The engine")
    end
  end

  defp took(%{"ms" => ms}) when is_integer(ms) and ms >= 0, do: RunPage.ms(ms)
  defp took(_meta), do: ""

  defp row_site(_site_id, nil), do: nil

  defp row_site(site_id, sites) do
    case Enum.find(sites, &(&1.id == site_id)) do
      %{name: name} -> name
      nil -> nil
    end
  end

  defp attrs(line, assigns) do
    meta = line.meta || %{}

    [
      {gettext("Time"), Trace.clock(line.at, assigns.zone)},
      {gettext("Level"), Parts.level_look(line.level).label},
      {gettext("Source"), Parts.source_label(Log.source_of(line.kind))},
      {gettext("Trace"), Log.trace_id(line.run_id)},
      {gettext("Run"), line.run_number && "##{OverviewParts.number(line.run_number)}"},
      {gettext("Workflow"), line.workflow_name},
      {gettext("Step"), line.step_id},
      {gettext("Try"), meta["attempt"] && to_string(meta["attempt"])},
      {gettext("Outcome"), meta["outcome"] && to_string(meta["outcome"])},
      {gettext("Took"), took(meta)}
      | LineFacts.fields(line)
    ]
    |> Kernel.++([
      {gettext("Started by"), started_by(line.started_by_kind)},
      {gettext("Site"), row_site(line.site_id, assigns.sites)}
    ])
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
  end

  defp started_by(nil), do: nil
  defp started_by(:person), do: gettext("By hand")
  defp started_by(:schedule), do: gettext("The schedule")
  defp started_by(:event), do: gettext("A CMS event")
  defp started_by(:webhook), do: gettext("A webhook")
  defp started_by(:chat), do: gettext("A chat message")
  defp started_by(:bot), do: gettext("A bot")
  defp started_by(:signal), do: gettext("A signal")
  defp started_by(:workflow), do: gettext("Another workflow")
  defp started_by(_source), do: gettext("A trigger")

  defp links(line, user) do
    number = line.run_number && OverviewParts.number(line.run_number)

    run =
      line.run_id &&
        {run_link_label(number, line.step_id),
         RunPage.path(line.run_id, %{"step" => line.step_id}), "play"}

    workflow =
      line.workflow_id &&
        {line.workflow_name || gettext("Its workflow"), Routes.workflow_path(line.workflow_id),
         "flow"}

    Enum.reject([run, workflow | LineFacts.links(line, user)], &is_nil/1)
  end

  defp run_link_label(nil, _step), do: gettext("Open the run")
  defp run_link_label(number, nil), do: gettext("Open run \#{$number}", number: number)

  defp run_link_label(number, step),
    do: gettext("Open run \#{$number} at {$step}", number: number, step: step)

  defp json(line) do
    %{
      seq: line.seq,
      at: line.at,
      kind: line.kind,
      level: line.level,
      source: Log.source_of(line.kind),
      message: line.message,
      meta: line.meta,
      run_id: line.run_id,
      run_number: line.run_number,
      workflow_id: line.workflow_id,
      workflow: line.workflow_name,
      step_id: line.step_id,
      trace_id: Log.trace_id(line.run_id)
    }
    |> Jason.encode!(pretty: true)
  end
end
