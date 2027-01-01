# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index do
  @moduledoc """
  The Runs page (#29) at `/admin/dashboard/automation/runs`: every run of every workflow of the
  site, or of every site for a master on All sites, newest first with the live ones on top.

  The page is thin. The list is `MishkaAutomationWeb.Run.Table`, `MishkaAutomation.Run`'s gervaz
  table, and five tiles above it each filter it by a word of its State filter. The tiles draw that
  filter's counts, which the table reads itself after each load and each burst of changes, under
  its other filters (`MishkaAutomation.Run.List.state_counts/2`, gervaz's `filter_counts`), so a
  tile says how many rows pressing it shows; the card's heading counts all runs from the same read. The page owns its
  address in #29's parameters, `state`, `q`, `project`, `by`, `mode` (how it ran, durable or in
  memory), `range` (today, week, month, and
  24h, which the Overview's pulse links to and the Time control shows only while it is picked; what
  runs or waits now is listed whatever the range, so none is picked then and picking one leaves it) and
  `workflow` (the runs of one workflow, as its page's "All runs of this workflow" opens it: a chip
  above the list names it and clears it), which every control changes and the table reads back (`MishkaCmsCoreWeb.Live.Admin.UrlNames`),
  so a shared link opens the same list. Search, State, Started by and How it ran are the table's own filters in
  one form that sends the page the new values (`MishkaAutomationWeb.PageFilters.form/1`). Project is the table's combobox of the projects the reader
  sees, whose pick the table hands the page (`MishkaAutomationWeb.PageFilters`). "Clear the filters" clears all but the range.

  ## Live

  The rows and the tiles follow their runs through the table's own realtime; a decision card made,
  answered or ended (`MishkaAutomation.Topics.cards/1`) asks the table to count again, once for a
  burst (`MishkaCmsCoreWeb.Live.Admin.LivePage.heard_row/4`, `MishkaGervaz.Table.Web.Live.recount/1`). "Pause live" holds
  every change until Resume (`LivePage.live_toggle/1`).

  ## Export

  "Export" opens the export form (`MishkaAutomation.RunExport`). Today is made at once and the page
  downloads the file in a hidden frame; the last 7 and 30 days are made in the background and the
  bell says when the file is ready.

  ## What other extensions add

  The page asks once, when it mounts, for the parts of `"automation.runs"`
  (`MishkaAutomationWeb.Run.Table.parts/2`): `:header_action` buttons in its head (pressed, the
  part's `handle` runs with the socket; its own Export and All workflows are parts too,
  `MishkaAutomation.Hooks.RunsPage`), `:filter` controls in its filter row, and the table's
  `:column` and `:row_action` parts.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.runs")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Run, RunExport, Topics}
  alias MishkaAutomation.Run.Export
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Run.Table
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, PageParts, Panel, UrlNames, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @page MishkaAutomation.Events.runs_page()
  @path "/admin/dashboard/automation/runs"
  @table "runs-table"
  @export_window MishkaAutomation.Hooks.RunsPage.export_window()
  @filters ~w(q state site project by mode workflow)
  @form_filters ~w(q state by mode)

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    parts = Table.parts(@page, %{actor: user, site_id: user.site_id})

    new_socket =
      socket
      |> assign(:page_title, gettext("Runs"))
      |> assign(:params, %{})
      |> assign(:url_state, nil)
      |> assign(:parts, parts)
      |> assign(:form_round, 0)
      |> assign(:download, nil)
      |> assign(:only, nil)
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&Topics.cards/1)
      |> MishkaAutomationWeb.Live.newer([@table])

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    keys = ["range" | @filters] ++ Enum.map(socket.assigns.parts.filter, & &1.key)
    own = Helpers.address(params, keys, ~w(site project workflow))
    names = Keyword.put(Table.names(), :defaults, %{"range" => "today"})

    url_state =
      own
      |> Table.params(socket.assigns.parts)
      |> UrlNames.decode(uri, Run, names)

    new_socket =
      socket
      |> assign(:params, own)
      |> assign(:url_state, url_state)
      |> only(own["workflow"])

    {:noreply, new_socket}
  end

  ## The address

  @impl true
  def handle_event("filter", %{"_target" => [name]} = params, socket)
      when name not in @form_filters do
    case Enum.any?(socket.assigns.parts.filter, &(&1.key == name)) do
      true -> {:noreply, patch(socket, %{name => params[name]})}
      false -> {:noreply, socket}
    end
  end

  def handle_event("filter", params, socket),
    do: {:noreply, patch(socket, PageFilters.changes(params, @form_filters))}

  # A list of what goes on now has no range, so picking one leaves that list.
  def handle_event("range", %{"range" => range}, %{assigns: %{params: params}} = socket) do
    state = if RunList.now?(params["state"]), do: nil, else: params["state"]
    {:noreply, patch(socket, %{"range" => RunList.range(range), "state" => state})}
  end

  def handle_event("tile", %{"state" => state}, socket) do
    picked = if socket.assigns.params["state"] == state, do: nil, else: state
    {:noreply, patch(socket, %{"state" => picked})}
  end

  def handle_event("clear", _params, socket) do
    plugins = Enum.map(socket.assigns.parts.filter, & &1.key)
    {:noreply, patch(socket, Map.new(@filters ++ plugins, &{&1, nil}))}
  end

  def handle_event("every_workflow", _params, socket),
    do: {:noreply, patch(socket, %{"workflow" => nil})}

  def handle_event("runs_header_action", %{"key" => key} = params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.parts.header_action, key, socket, params)}

  def handle_event("runs_row_action", params, socket),
    do: {:noreply, Table.handle_row_action(socket, socket.assigns.parts, params)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the table, the topics and the form say

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: Run}} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, & &1)}

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &recount/1)}

  def handle_info({:form_saved, :create, %RunExport{} = export}, socket) do
    new_socket =
      socket
      |> Windows.close(@export_window)
      |> update(:form_round, &(&1 + 1))
      |> exported(export)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, RunExport}, socket),
    do: {:noreply, Windows.close(socket, @export_window)}

  def handle_info({:page_filter, name, value}, socket) when name in @filters,
    do: {:noreply, patch(socket, %{name => value})}

  def handle_info({:put_flash, kind, message}, socket) do
    tone = if kind == :error, do: :error, else: :info
    {:noreply, Toast.push(socket, tone, message)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp exported(socket, %{state: :ready} = export) do
    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{The file with {$count} run is ready.}}\n* {{The file with {$count} runs is ready.}}",
        count: export.count
      )

    socket
    |> assign(:download, MishkaAutomationWeb.Routes.export_path(export.id))
    |> Toast.push(:ok, text)
  end

  defp exported(socket, _making) do
    text = gettext("The export was started. You get a link when it is ready.")
    Toast.push(socket, :ok, text)
  end

  ## The address, written

  defp patch(socket, changes) do
    params = Map.merge(socket.assigns.params, changes)
    query = UrlNames.query(params)
    push_patch(socket, to: if(query == "", do: @path, else: @path <> "?" <> query))
  end

  ## The workflow the list keeps to

  defp only(%{assigns: %{only: %{id: id}}} = socket, id), do: socket

  defp only(socket, id) when is_binary(id) and id != "" do
    user = socket.assigns.current_user

    workflow =
      case Ash.get(MishkaAutomation.Workflow, id,
             action: :read_any,
             actor: user,
             tenant: user.site_id
           ) do
        {:ok, workflow} -> workflow
        {:error, _error} -> nil
      end

    assign(socket, :only, workflow && %{id: workflow.id, name: workflow.name})
  end

  defp only(%{assigns: %{only: nil}} = socket, _none), do: socket
  defp only(socket, _none), do: assign(socket, :only, nil)

  ## The tiles

  defp recount(socket) do
    MishkaGervaz.Table.Web.Live.recount(@table)
    socket
  end

  ## What the template draws

  @doc false
  def table_id, do: @table

  @doc false
  def export_window, do: @export_window

  @doc false
  def export_form_id(assigns), do: "export-form-#{assigns.form_round}"

  @doc false
  def any_filter?(params),
    do: Enum.any?(params, fn {key, value} -> key != "range" and value not in [nil, ""] end)

  @doc false
  def tiles(counts, picked) do
    [
      %{state: "running", label: gettext("Running now")},
      %{state: "waiting", label: gettext("Runs waiting for a person")},
      %{state: "failed", label: gettext("Failed")},
      %{state: "finished", label: gettext("Finished well")},
      %{state: "sandbox", label: gettext("Sandbox runs")}
    ]
    |> Enum.map(&Map.put(&1, :value, counts[&1.state] || 0))
    |> Enum.map(&Map.merge(&1, tile_look(&1, counts)))
    |> Enum.map(&Map.put(&1, :on, &1.state == picked))
  end

  defp tile_look(%{state: "running"}, _counts),
    do: %{note: gettext("they move while you watch"), tone: :info, live: true}

  defp tile_look(%{state: "waiting", value: waiting}, counts),
    do: %{note: waiting_note(waiting, counts["soonest_until"]), tone: :warn, live: waiting > 0}

  defp tile_look(%{state: "failed"}, counts),
    do: %{
      note:
        gettext(
          ".input {$count :number}\n.match $count\none {{in {$count} workflow}}\n* {{in {$count} workflows}}",
          count: counts["failed_workflows"] || 0
        ),
      tone: :bad,
      live: false
    }

  defp tile_look(%{state: "finished"}, counts),
    do: %{note: share(counts["well_share"]), tone: :ok, live: false}

  defp tile_look(%{state: "sandbox"}, _counts),
    do: %{note: gettext("counted on their own"), tone: :blue, live: false}

  defp waiting_note(waiting, %DateTime{} = until) when waiting > 0,
    do: gettext("the soonest has {$time} left", time: DecisionParts.left(until))

  defp waiting_note(_waiting, _until), do: gettext("nothing waits")

  defp share(nil), do: gettext("none yet")

  defp share(share),
    do: gettext("{$share}% of all", share: :erlang.float_to_binary(share * 100, decimals: 1))

  @doc false
  def count(number), do: String.trim_leading(Words.number(%{number: number}), "#")

  @doc false
  def sub(counts, "week"),
    do:
      gettext(
        ".input {$workflows :number}\n.match $workflows\none {{{$count} in the last 7 days across 1 workflow}}\n* {{{$count} in the last 7 days across {$workflows} workflows}}",
        count: count(counts[""] || 0),
        workflows: counts["workflows"] || 0
      )

  def sub(counts, "24h"),
    do:
      gettext(
        ".input {$workflows :number}\n.match $workflows\none {{{$count} in the last 24 hours across 1 workflow}}\n* {{{$count} in the last 24 hours across {$workflows} workflows}}",
        count: count(counts[""] || 0),
        workflows: counts["workflows"] || 0
      )

  def sub(counts, "month"),
    do:
      gettext(
        ".input {$workflows :number}\n.match $workflows\none {{{$count} in the last 30 days across 1 workflow}}\n* {{{$count} in the last 30 days across {$workflows} workflows}}",
        count: count(counts[""] || 0),
        workflows: counts["workflows"] || 0
      )

  def sub(counts, _today),
    do:
      gettext(
        ".input {$workflows :number}\n.match $workflows\none {{{$count} today across 1 workflow}}\n* {{{$count} today across {$workflows} workflows}}",
        count: count(counts[""] || 0),
        workflows: counts["workflows"] || 0
      )

  @doc false
  def range_shown(%{"state" => state} = params) do
    if RunList.now?(state), do: nil, else: params["range"] || "today"
  end

  def range_shown(params), do: params["range"] || "today"

  @doc false
  def range_options(picked) do
    [
      %{value: "today", label: gettext("Today")},
      picked == "24h" && %{value: "24h", label: gettext("24 hours")},
      %{value: "week", label: gettext("7 days")},
      %{value: "month", label: gettext("30 days")}
    ]
    |> Enum.filter(& &1)
  end

  @doc false
  def export_range("24h"), do: "today"
  def export_range(range), do: range || "today"

  @doc false
  def part_variant(%{tone: tone}) when tone in [:primary, :danger], do: tone
  def part_variant(_part), do: :secondary

  @doc false
  def part_label(part), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)

  attr(:tile, :map, required: true)

  defp tile_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="tile"
      phx-value-state={@tile.state}
      aria-pressed={to_string(@tile.on)}
      data-testid={"runs-tile-#{@tile.state}"}
      class={[
        "mk-card cursor-pointer rounded-2xl border bg-white px-4 py-3.5 text-left text-[#1b1a18] shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
        (@tile.on && "border-[#5b57d6]") || "border-[#ecebe6]"
      ]}
    >
      <span class="flex items-center gap-[7px] text-[10.5px] font-bold text-[#6f6d68]">
        <Components.dot tone={@tile.tone} live={@tile.live} />
        {@tile.label}
      </span>
      <span class={[
        "mt-1.5 block h-[26px] overflow-hidden text-2xl leading-[26px] font-semibold tracking-[-0.02em] text-[#17161a]",
        Components.space_font()
      ]}>
        <span
          class="mk-tick"
          id={"runs-tile-#{@tile.state}-#{@tile.value}"}
          data-testid={"runs-tile-#{@tile.state}-value"}
        >
          {count(@tile.value)}
        </span>
      </span>
      <span class="mt-[3px] block text-[11.5px] font-medium text-[#6f6d68]">{@tile.note}</span>
    </button>
    """
  end
end
