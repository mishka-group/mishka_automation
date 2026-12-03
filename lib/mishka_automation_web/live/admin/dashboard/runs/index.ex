# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index do
  @moduledoc """
  The Runs page (#29) at `/admin/dashboard/automation/runs`: every run of every workflow of the
  site, or of every site for a master on All sites, newest first with the live ones on top.

  The page is thin. Five tiles count the runs (`MishkaAutomation.Run.List.tiles/2`, a block that
  reads by itself, `MishkaCmsCoreWeb.Live.Admin.Panel`) and each one filters the list; the list is
  `MishkaAutomationWeb.Runs.Table`, `MishkaAutomation.Run`'s gervaz table. The page owns its
  address in #29's parameters, `state`, `q`, `project`, `by` and `range` (today, week, month),
  which every control changes and the table reads back (`MishkaCmsCoreWeb.Live.Admin.UrlNames`),
  so a shared link opens the same list. "Clear the filters" clears all but the range.

  ## Live

  The rows follow their runs through the table's own realtime; every change also reads the tiles
  again, once for a burst (`MishkaCmsCoreWeb.Live.Admin.LivePage.heard_row/4`), and so does a
  decision card made, answered or ended (`MishkaAutomation.Topics.cards/1`). "Pause live" holds
  every change until Resume (`LivePage.live_toggle/1`).

  ## Export

  "Export" opens the export form (`MishkaAutomation.RunExport`). Today and the last 7 days are made
  at once and the page downloads the file in a hidden frame; the last 30 days are made in the
  background and the bell says when the file is ready.

  ## What other extensions add

  The page asks once, when it mounts, for the parts of `"automation.runs"`
  (`MishkaAutomationWeb.Runs.Table.parts/2`): `:header_action` buttons in its head (pressed, the
  part's `handle` runs with the socket; its own Export and All workflows are parts too,
  `MishkaAutomation.Plugins.RunsPage`), `:filter` controls in its filter row, and the table's
  `:column` and `:row_action` parts.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.runs")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{Project, Run, RunExport, Topics}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Runs.Table
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, PageParts, Panel, UrlNames, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @page "automation.runs"
  @path "/admin/dashboard/automation/runs"
  @table "runs-table"
  @export_window MishkaAutomation.Plugins.RunsPage.export_window()
  @filters ~w(q state project by)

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
      |> assign(:projects, [])
      |> assign(:form_round, 0)
      |> assign(:download, nil)
      |> assign(:tiles_range, nil)
      |> Windows.attach(start_over: :form_round, outside: ["runs-search"])
      |> Toast.attach()
      |> LivePage.follow(&Topics.cards/1)
      |> load_projects()

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    keys = ["range" | @filters] ++ Enum.map(socket.assigns.parts.filter, & &1.key)
    own = Map.take(params, keys)
    names = Keyword.put(Table.names(), :defaults, %{"range" => "today"})

    url_state =
      own
      |> Table.params(socket.assigns.parts)
      |> UrlNames.decode(uri, Run, names)

    new_socket =
      socket
      |> assign(:params, own)
      |> assign(:url_state, url_state)
      |> tiles_of_range(RunList.range(own["range"]))

    {:noreply, new_socket}
  end

  ## The address

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, search(socket, q)}
  def handle_event("search", %{"value" => q}, socket), do: {:noreply, search(socket, q)}

  def handle_event("filter", %{"_target" => [name]} = params, socket) do
    case name in @filters or Enum.any?(socket.assigns.parts.filter, &(&1.key == name)) do
      true -> {:noreply, patch(socket, %{name => params[name]})}
      false -> {:noreply, socket}
    end
  end

  def handle_event("range", %{"range" => range}, socket),
    do: {:noreply, patch(socket, %{"range" => RunList.range(range)})}

  def handle_event("tile", %{"state" => state}, socket) do
    picked = if socket.assigns.params["state"] == state, do: nil, else: state
    {:noreply, patch(socket, %{"state" => picked})}
  end

  def handle_event("clear", _params, socket) do
    plugins = Enum.map(socket.assigns.parts.filter, & &1.key)
    {:noreply, patch(socket, Map.new(@filters ++ plugins, &{&1, nil}))}
  end

  def handle_event("runs_header_action", %{"key" => key} = params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.parts.header_action, key, socket, params)}

  def handle_event("runs_row_action", params, socket),
    do: {:noreply, Table.handle_row_action(socket, socket.assigns.parts, params)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the table, the topics and the form say

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_tiles/1)}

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

  def handle_info({:put_flash, kind, message}, socket) do
    tone = if kind == :error, do: :error, else: :info
    {:noreply, Toast.push(socket, tone, message)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp exported(socket, %{state: :ready} = export) do
    text =
      ngettext(
        "The file with %{count} run is ready.",
        "The file with %{count} runs is ready.",
        export.count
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

  defp search(socket, q), do: searched(socket, String.trim(q), socket.assigns.params["q"] || "")

  defp searched(socket, same, same), do: socket
  defp searched(socket, q, _before), do: patch(socket, %{"q" => q})

  defp patch(socket, changes) do
    params = Map.merge(socket.assigns.params, changes)
    query = UrlNames.query(params)
    push_patch(socket, to: if(query == "", do: @path, else: @path <> "?" <> query))
  end

  ## The tiles and the filters' choices

  defp tiles_of_range(%{assigns: %{tiles_range: range}} = socket, range), do: socket

  defp tiles_of_range(socket, range) do
    socket
    |> assign(:tiles_range, range)
    |> read_tiles()
  end

  defp read_tiles(socket) do
    user = socket.assigns.current_user
    range = socket.assigns.tiles_range
    Panel.read(socket, :tiles, fn -> {:ok, RunList.tiles(user, range: range)} end)
  end

  defp load_projects(socket) do
    case connected?(socket) do
      true ->
        user = socket.assigns.current_user
        MishkaGervaz.Messages.start_async(socket, :projects, fn -> projects(user) end)

      false ->
        socket
    end
  end

  @impl true
  def handle_async(:projects, {:ok, projects}, socket),
    do: {:noreply, assign(socket, :projects, projects)}

  def handle_async(:projects, {:exit, _reason}, socket), do: {:noreply, socket}

  defp projects(user) do
    read =
      Project
      |> Ash.Query.for_read(:read_any, %{}, actor: user)
      |> site_only(user)
      |> Ash.Query.load(:site)
      |> Ash.Query.sort(name: :asc)
      |> Ash.read()

    case read do
      {:ok, projects} -> Enum.map(projects, &{&1.id, project_label(&1, user)})
      {:error, _error} -> []
    end
  end

  defp site_only(query, %{site_id: nil}), do: query
  defp site_only(query, %{site_id: site_id}), do: Ash.Query.filter(query, site_id == ^site_id)

  defp project_label(project, %{site_id: nil}),
    do: "#{project.name} · #{project.site && project.site.name}"

  defp project_label(project, _user), do: project.name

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
  def tiles(tiles, picked) do
    [
      %{state: "running", label: gettext("Running now"), value: tiles.running},
      %{state: "waiting", label: gettext("Waiting for a person"), value: tiles.waiting},
      %{state: "failed", label: gettext("Failed"), value: tiles.failed},
      %{state: "finished", label: gettext("Finished well"), value: tiles.well},
      %{state: "sandbox", label: gettext("Sandbox runs"), value: tiles.sandbox}
    ]
    |> Enum.map(&Map.merge(&1, tile_look(&1.state, tiles)))
    |> Enum.map(&Map.put(&1, :on, &1.state == picked))
  end

  defp tile_look("running", _tiles),
    do: %{note: gettext("they move while you watch"), tone: :info, live: true}

  defp tile_look("waiting", tiles),
    do: %{note: waiting_note(tiles), tone: :warn, live: tiles.waiting > 0}

  defp tile_look("failed", tiles),
    do: %{
      note: ngettext("in %{count} workflow", "in %{count} workflows", tiles.failed_workflows),
      tone: :bad,
      live: false
    }

  defp tile_look("finished", tiles), do: %{note: share(tiles.well_share), tone: :ok, live: false}

  defp tile_look("sandbox", _tiles),
    do: %{note: gettext("nothing left the site"), tone: :blue, live: false}

  defp waiting_note(%{waiting: waiting, oldest_until: %DateTime{} = until}) when waiting > 0,
    do: gettext("the oldest has %{time} left", time: left(until))

  defp waiting_note(_tiles), do: gettext("nothing waits")

  defp left(until) do
    case max(DateTime.diff(until, DateTime.utc_now()), 0) do
      seconds when seconds < 3600 -> gettext("%{count} min", count: div(seconds, 60))
      seconds when seconds < 86_400 -> gettext("%{count} h", count: div(seconds, 3600))
      seconds -> gettext("%{count} days", count: div(seconds, 86_400))
    end
  end

  defp share(nil), do: gettext("none yet")

  defp share(share),
    do: gettext("%{share}% of all", share: :erlang.float_to_binary(share * 100, decimals: 1))

  @doc false
  def count(number), do: String.trim_leading(Words.number(%{number: number}), "#")

  @doc false
  def sub(tiles, "week"),
    do:
      gettext("%{count} in the last 7 days across %{workflows} workflows",
        count: count(tiles.total),
        workflows: count(tiles.workflows)
      )

  def sub(tiles, "month"),
    do:
      gettext("%{count} in the last 30 days across %{workflows} workflows",
        count: count(tiles.total),
        workflows: count(tiles.workflows)
      )

  def sub(tiles, _today),
    do:
      gettext("%{count} today across %{workflows} workflows",
        count: count(tiles.total),
        workflows: count(tiles.workflows)
      )

  @doc false
  def state_options,
    do: [
      {"", gettext("Every state")},
      {"running", gettext("Running")},
      {"waiting", gettext("Waiting for a person")},
      {"timer", gettext("Waiting for its time")},
      {"failed", gettext("Failed")},
      {"finished", gettext("Finished well")},
      {"stopped", gettext("Stopped by a person")},
      {"sandbox", gettext("Sandbox")}
    ]

  @doc false
  def starter_options do
    words = %{
      "hand" => gettext("A person, by hand"),
      "schedule" => gettext("A schedule"),
      "event" => gettext("A CMS event"),
      "chat" => gettext("A chat message"),
      "webhook" => gettext("A webhook"),
      "signal" => gettext("A signal")
    }

    starters = Enum.map(RunList.starters(), fn {word, _kind} -> {word, words[word]} end)
    [{"", gettext("Anything")} | starters]
  end

  @doc false
  def range_options,
    do: [
      %{value: "today", label: gettext("Today")},
      %{value: "week", label: gettext("7 days")},
      %{value: "month", label: gettext("30 days")}
    ]

  @doc false
  def part_variant(%{tone: tone}) when tone in [:primary, :danger], do: tone
  def part_variant(_part), do: :secondary

  @doc false
  def part_label(part), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)

  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :string, default: nil)
  attr(:options, :list, required: true)

  defp filter_select(assigns) do
    ~H"""
    <label class="block">
      <span class="mb-1.5 block text-[10.5px] font-bold text-[#6f6d68]">{@label}</span>
      <select
        name={@name}
        aria-label={@label}
        data-testid={"runs-filter-#{@name}"}
        class="mk-field box-border h-[42px] w-full cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-2.5 text-[12.5px] font-semibold text-[#3a382f] outline-none"
      >
        <option :for={{value, label} <- @options} value={value} selected={value == (@value || "")}>
          {label}
        </option>
      </select>
    </label>
    """
  end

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
