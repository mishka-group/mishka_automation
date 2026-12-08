# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index do
  @moduledoc """
  The Overview (#27, board 2) at `/admin/dashboard/automation?floor=&state=&pulse=`, the page the
  sidebar entry opens: a live summary of the workflows, their runs and the decisions they wait for.

  The page is thin. It reads everything once, off its first paint (`start_async/3`), through
  `MishkaAutomationWeb.Overview.Page`, whose reads are the ones the linked pages use, so each
  number is the one its page shows and opens it filtered as it counts:

    * the band: the workflows and how many are healthy (Workflows), the runs going now, today's
      runs and their share that finished well, the runs that failed today and in how many
      workflows (the Runs page's tiles, `MishkaAutomation.Run.List.run_counts/3`), and the cards
      waiting for the reader (the deck of Decisions);
    * the floor: one square for each workflow, by project, by level or (a master on All sites) by
      site, with the state chips of the Workflows list; a chip lights only its squares, a group
      opens its workflows, a site is picked (`MishkaCmsCore.Accounts.AdminSite.keep/2`);
    * the pulse: the runs of each hour of the last 24 hours, or of each six hours of the last 7
      days, and the share that finished well, the runs that asked a person and those that failed
      in the same span, as the Runs list counts them;
    * the cards waiting, the lanes that need the reader first (the first rows of the Workflows
      list) and the trust ladder with its note (Trust and budgets).

  The grouping of the floor, the state it lights and the span of the pulse are in the address.
  What nothing records yet (the spend of the month, its parts, the bots and a run's cost) comes
  from `MishkaAutomationWeb.Overview.Sample` with the "Sample" chip.

  A site admin reads their site, a master the site picked, or every site on All sites.

  Below 640px it is the phone design: no page head (the admin's menu bar names the page), the
  band's four tiles with their short words, then the rest one under another.

  Live: it follows the site's runs, workflows and cards (`MishkaAutomation.Topics`); a burst of
  changes reads the page once (`MishkaCmsCoreWeb.Live.Admin.LivePage.soon/2`), off the process
  (`start_async/3`). The Live pill of the pulse holds the page and lets it go
  (`LivePage.hold/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_overview, :read]` once the page's read is shown, with the
      measurements `:workflows` (how many it counted), `:failed` (the runs failed today) and
      `:waiting` (the cards waiting for the reader), and the metadata `:site_id` (nil for every
      site): a test or a dashboard waits on it.
  """

  use MishkaCmsCore.ExtensionLiveView

  alias MishkaAutomation.Topics
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Overview.{Page, Parts, Sample}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  @states ~w(healthy running waiting failing paused draft)
  @read_event [:mishka_cms, :automation_overview, :read]

  @doc "The telemetry event of the page's read, see the moduledoc."
  @spec read_event() :: [atom()]
  def read_event, do: @read_event

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Automation"), params: %{})
      |> assign(floor: "project", lit: :all, pulse: "24h")
      |> assign(data: nil, view: nil, pulse_loading?: false, pulse_failed?: false)
      |> LivePage.follow(&topics/1)

    {:ok, new_socket}
  end

  defp topics(site_id),
    do: Topics.runs(site_id) ++ Topics.workflows(site_id) ++ Topics.cards(site_id)

  @impl true
  def handle_params(params, _uri, socket) do
    floors = floors(socket.assigns)
    pulse = pick(params["pulse"], Page.pulses(), "24h")

    new_socket =
      socket
      |> assign(params: Map.take(params, ~w(floor state pulse)))
      |> assign(floor: pick(params["floor"], floors, "project"))
      |> assign(lit: lit(params["state"]))
      |> read_pulse(pulse)
      |> put_view()

    {:noreply, new_socket}
  end

  defp pick(value, allowed, default), do: if(value in allowed, do: value, else: default)

  defp lit(state) when state in @states, do: String.to_existing_atom(state)
  defp lit(_state), do: :all

  defp floors(%{all_sites: true}), do: Page.floors()
  defp floors(_one_site), do: Page.floors() -- ["site"]

  defp page_path(socket, changes) do
    query =
      socket.assigns.params
      |> Map.merge(changes)
      |> Enum.reject(fn {_key, value} -> value in [nil, "", "all", "project", "24h"] end)
      |> Enum.sort()

    case query do
      [] -> Routes.overview_path()
      query -> Routes.overview_path() <> "?" <> URI.encode_query(query)
    end
  end

  ## Reading

  defp read(socket) do
    user = socket.assigns.current_user
    pulse = socket.assigns.pulse
    start_async(socket, :read, fn -> Page.read(user, pulse) end)
  end

  # The first address reads the whole page, once connected; a new span then reads only the pulse
  # and its numbers.
  defp read_pulse(%{assigns: %{data: nil}} = socket, pulse) do
    socket = assign(socket, pulse: pulse)

    case connected?(socket) and not Map.get(socket.assigns, :reading?, false) do
      true -> socket |> assign(reading?: true) |> read()
      false -> socket
    end
  end

  defp read_pulse(%{assigns: %{pulse: pulse}} = socket, pulse), do: socket

  defp read_pulse(socket, pulse) do
    user = socket.assigns.current_user

    socket
    |> assign(pulse: pulse, pulse_loading?: true, pulse_failed?: false)
    |> start_async(:pulse, fn -> pulse_read(user, pulse) end)
  end

  defp pulse_read(user, "7d"),
    do: %{pulse: Page.pulse(user, "7d"), week: RunList.run_counts(user, "week")}

  defp pulse_read(user, span), do: %{pulse: Page.pulse(user, span), week: nil}

  @impl true
  def handle_async(:read, {:ok, data}, socket) do
    :telemetry.execute(
      @read_event,
      %{workflows: length(data.floor), failed: data.runs.failed, waiting: data.waiting.count},
      %{
        site_id: socket.assigns.current_user.site_id
      }
    )

    new_socket =
      socket
      |> assign(data: data)
      |> put_view()

    {:noreply, new_socket}
  end

  def handle_async(:pulse, {:ok, %{pulse: bars, week: week}}, %{assigns: %{data: %{}}} = socket) do
    new_socket =
      socket
      |> update(:data, &%{&1 | pulse: bars, week: week})
      |> assign(pulse_loading?: false)
      |> put_view()

    {:noreply, new_socket}
  end

  def handle_async(:pulse, {:ok, _pulse}, socket),
    do: {:noreply, socket |> assign(pulse_loading?: false) |> read()}

  def handle_async(:pulse, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, pulse_loading?: false, pulse_failed?: true)}

  def handle_async(:read, {:exit, _reason}, socket), do: {:noreply, socket}

  defp refresh(socket), do: read(socket)

  ## What the person presses

  @impl true
  def handle_event("floor", %{"floor" => floor}, socket) do
    case floor in floors(socket.assigns) do
      true ->
        {:noreply, push_patch(socket, to: page_path(socket, %{"floor" => floor}), replace: true)}

      false ->
        {:noreply, socket}
    end
  end

  def handle_event("lit", %{"state" => state}, socket) do
    picked = if lit(state) == socket.assigns.lit, do: nil, else: state
    {:noreply, push_patch(socket, to: page_path(socket, %{"state" => picked}), replace: true)}
  end

  def handle_event("pulse", %{"pulse" => pulse}, socket) when pulse in ["24h", "7d"],
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"pulse" => pulse}), replace: true)}

  def handle_event("pulse_retry", _params, socket) do
    user = socket.assigns.current_user
    pulse = socket.assigns.pulse

    new_socket =
      socket
      |> assign(pulse_loading?: true, pulse_failed?: false)
      |> start_async(:pulse, fn -> pulse_read(user, pulse) end)

    {:noreply, new_socket}
  end

  def handle_event("site", %{"site" => site_id}, socket) do
    case AdminSite.keep(socket.assigns.current_user, site_id) do
      :ok -> {:noreply, push_navigate(socket, to: Routes.overview_path(), replace: true)}
      _refused -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## What the template draws

  defp put_view(%{assigns: %{data: nil}} = socket), do: socket
  defp put_view(socket), do: assign(socket, view: view(socket.assigns.data, socket.assigns))

  defp view(data, assigns) do
    counts = Page.state_counts(data.floor)
    total = data.floor |> length()
    runs = if assigns.pulse == "7d" and data.week, do: data.week, else: data.runs

    %{
      counts: counts,
      total: total,
      head: head(data.floor, total, assigns),
      band: band(data, counts, total),
      groups: Page.groups(data.floor, assigns.floor),
      failing: failing(data, counts),
      floors: floor_options(assigns),
      levels: Page.level_counts(data.floor),
      pulse_runs: runs
    }
  end

  defp head(_floor, total, %{all_sites: true}) do
    ngettext(
      "1 workflow on %{sites} sites. You decide what may run on its own.",
      "%{count} workflows on %{sites} sites. You decide what may run on its own.",
      total,
      count: Parts.number(total),
      sites: Page.site_count()
    )
  end

  defp head(floor, total, _one_site) do
    projects = floor |> Enum.map(& &1.project_id) |> Enum.uniq() |> length()

    gettext("%{workflows} across %{projects}. You decide what may run on its own.",
      workflows: ngettext("1 workflow", "%{count} workflows", total, count: Parts.number(total)),
      projects: ngettext("1 project", "%{count} projects", projects)
    )
  end

  defp band(data, counts, total) do
    %{runs: runs, waiting: waiting} = data
    month = Sample.month()

    [
      %{
        key: "workflows",
        label: gettext("Workflows"),
        value: Parts.number(total),
        note: gettext("%{count} healthy", count: Parts.number(counts.healthy)),
        fg: "text-[#4fd39f]",
        dot: "bg-[#4fd39f]",
        navigate: Routes.workflows_path(),
        phone: false
      },
      %{
        key: "running",
        label: gettext("Running now"),
        value: Parts.number(runs.running),
        note: gettext("Live"),
        fg: "text-[#a5a1ff]",
        dot: "bg-[#a5a1ff]",
        blink: true,
        navigate: Routes.runs_path(state: "running")
      },
      %{
        key: "waiting",
        label: gettext("Waiting for you"),
        value: Parts.number(waiting.count),
        note: waiting_note(waiting),
        fg: "text-[#f0b453]",
        dot: "bg-[#f0b453]",
        blink: waiting.count > 0,
        navigate: Routes.decisions_path()
      },
      %{
        key: "today",
        label: gettext("Runs today"),
        value: Parts.number(runs.total),
        note: today_note(runs),
        phone_note: today_note(runs, :phone),
        fg: "text-[#4fd39f]",
        dot: "bg-[#4fd39f]",
        navigate: Routes.runs_path(range: "today")
      },
      %{
        key: "failed",
        label: gettext("Failed today"),
        phone_label: gettext("Failing"),
        value: Parts.number(runs.failed),
        note:
          ngettext("In 1 workflow", "In %{count} workflows", runs.failed_workflows,
            count: Parts.number(runs.failed_workflows)
          ),
        fg: "text-[#f08aa0]",
        dot: "bg-[#f08aa0]",
        navigate: Routes.runs_path(state: "failed", range: "today")
      },
      %{
        key: "spend",
        label: gettext("Spend this month"),
        value: "$" <> Integer.to_string(trunc(month.used)),
        note: gettext("of $%{cap} · stops at the limit", cap: month.cap),
        fg: "text-[#a5a1ff]",
        dot: "bg-[#a5a1ff]",
        navigate: Routes.trust_path(),
        sample: Sample.why(:spend),
        phone: false
      }
    ]
  end

  defp waiting_note(%{count: 0}), do: gettext("All answered")

  defp waiting_note(%{soonest_until: %DateTime{} = until}),
    do: gettext("Soonest: %{time} left", time: DecisionParts.left(until))

  defp waiting_note(_waiting), do: gettext("No end time")

  defp today_note(runs, size \\ :wide)
  defp today_note(%{total: 0}, _size), do: gettext("None yet today")

  defp today_note(runs, :phone),
    do: gettext("%{share} well", share: Parts.share(runs.well / runs.total))

  defp today_note(runs, _wide),
    do: gettext("%{share} finished well", share: Parts.share(runs.well / runs.total))

  defp failing(%{lanes: [%{shown_state: :failing} = first | _rest]} = data, counts) do
    %{
      id: first.id,
      name: first.name,
      project: (first.project && first.project.name) || gettext("No project"),
      line: Page.failing_line(first, data.drop),
      more: max(counts.failing - 1, 0)
    }
  end

  defp failing(_data, _counts), do: nil

  defp floor_options(assigns) do
    labels = %{
      "project" => gettext("By project"),
      "level" => gettext("By level"),
      "site" => gettext("By site")
    }

    for floor <- floors(assigns), do: %{value: floor, label: Map.fetch!(labels, floor)}
  end

  @doc false
  def month_name(today \\ Date.utc_today()), do: Calendar.strftime(today, "%B")
end
