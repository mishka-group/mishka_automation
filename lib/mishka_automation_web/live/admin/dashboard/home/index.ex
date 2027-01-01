# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index do
  @moduledoc """
  The Overview (#27, board 2) at `/admin/dashboard/automation?floor=&state=&pulse=`, the page the
  sidebar entry opens: a live summary of the workflows, their runs and the decisions they wait for.

  The page is thin. It reads each part on its own, off its first paint (`start_async/3`), through
  `MishkaAutomationWeb.Overview.Page.fetch/4`, whose reads are the ones the linked pages use, so
  each number is the one its page shows and opens it filtered as it counts:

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
      list) and the trust ladder with its note (Autonomy levels).

  The grouping of the floor, the state it lights (`state=`) and the span of the pulse are in the
  address. A state chip asks the page to light it (`"light"`, a patch): the floor then draws only
  the squares of that state, and its groups and pages follow it, while the chips still count every
  state.

  The floor draws only what the reader opened (`MishkaAutomationWeb.Overview.Page.floor_view/4`):
  two rows of groups (six by project, four by level, two by site) with "Show more groups"
  (`"more_groups"`) for two rows more; each group drawn whole up to 25 lines of squares, "Show N
  more" (`"more_squares"`) for the next 25 only in a very large group. What is open is kept across live reads
  and starts again when the grouping or the lit state changes. The floor is not a mishka_gervaz
  table: it is one derived shape of every workflow, grouped and counted in memory, not a paged
  read of one resource, so the paging is here, over assigns.

  ## Each block on its own

  A block shows its skeleton until the parts it draws arrive (the band: the floor, today's runs,
  the cards waiting and the month's spend; the lanes and the ladder also the floor, for their
  totals; Fuel the spend). A part that
  cannot be read turns each block that draws it into a short error with "Try again", which reads
  only that block's failed parts again; the other blocks stay as they are. A part read again
  behind a live change that fails keeps what is on the screen.

  Another extension adds a block under the trust ladder: a `:panel` part of the page
  `"automation.overview"` (`MishkaAutomation.Events.overview_page/0`) on the core's
  `"dashboard:page_parts"` event (`MishkaCmsCoreWeb.Live.Admin.PageParts`), drawn with the
  `:context` of the page (`:actor`, `:site_id`).
  The spend of the month and its parts are the day lines' (`MishkaAutomation.Spend.Page.month/3`),
  shown to a reader of usage and live on the site's spend (`MishkaAutomation.Topics.spend/1`).
  The bots on duty are their teams (`MishkaAutomationWeb.Bots.Duty.read/1`).

  A site admin reads their site, a master the site picked, or every site on All sites. A person sees
  and is read only the blocks, numbers and buttons whose pages they may open
  (`MishkaAutomationWeb.Overview.Page.reads/1`); who may not open Workflows gets links to the pages
  they may open.

  Setting Automation up is here too (`MishkaAutomationWeb.Overview.Setup`, the core's
  `ExtensionInstallerPanel`): a site not set up shows "Not set up" in the page head, which opens
  the installer, for whoever may set it up.

  Below 640px it is the phone design: no page head (the admin's menu bar names the page), the
  band's four tiles with their short words, then the rest one under another.

  Live: it follows the site's runs, workflows, cards and projects (a rename shows on the floors,
  `MishkaAutomation.Topics`); a burst of
  changes reads the page once (`MishkaCmsCoreWeb.Live.Admin.LivePage.soon/2`), off the process
  (`start_async/3`). The Live pill of the pulse holds the page and lets it go
  (`LivePage.hold/1`). The time left of the cards waiting and of the band's soonest one counts
  down in the browser (`MishkaAutomationWeb.Decisions.Parts.time_left/1`), with no clock here.

  ## Telemetry

    * `[:mishka_cms, :automation_overview, :read]` once every part asked for has arrived or
      failed, with the measurements `:workflows` (how many it counted), `:failed` (the runs failed
      today), `:waiting` (the cards waiting for the reader) and `:spent` (the month's spend in
      dollars, a float), each only when its part was read,
      and the metadata `:site_id` (nil for every site): a test or a dashboard waits on it.
    * `[:mishka_cms, :automation_overview, :read_failed]` when a part could not be read, with the
      measurement `:count` (1) and the metadata `:part` (`:floor`, `:runs`, `:pulse`, `:waiting`,
      `:lanes`, `:trust` or `:spend`) and `:site_id`.
  """

  use MishkaCmsCore.ExtensionLiveView

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Overview.{Page, Parts, Setup}
  alias MishkaAutomationWeb.SidebarMenu
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanel
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, PageParts}

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  @states ~w(healthy running waiting failing paused draft)
  @lights ["all" | @states]
  @read_event [:mishka_cms, :automation_overview, :read]
  @failed_event [:mishka_cms, :automation_overview, :read_failed]
  @page MishkaAutomation.Events.overview_page()

  @panels %{
    band: [:floor, :runs, :waiting, :spend],
    bots: [:bots],
    fuel: [:spend],
    floor: [:floor],
    pulse: [:pulse],
    waiting: [:waiting],
    lanes: [:lanes, :floor],
    ladder: [:floor, :trust]
  }

  @doc "The telemetry event of the page's read, see the moduledoc."
  @spec read_event() :: [atom()]
  def read_event, do: @read_event

  @doc "The telemetry event of a part that could not be read, see the moduledoc."
  @spec read_failed_event() :: [atom()]
  def read_failed_event, do: @failed_event

  @impl true
  def mount(_params, session, socket) do
    context = %{actor: socket.assigns.current_user, site_id: socket.assigns.current_user.site_id}

    new_socket =
      socket
      |> assign(page_title: gettext("Automation"), params: %{})
      |> assign(floor: "project", lit: :all, pulse: "24h", open: closed())
      |> assign(data: %{}, pending: MapSet.new())
      |> assign_opened()
      |> assign(started?: false, view: nil)
      |> assign(context: context, blocks: PageParts.all(@page, :panel, context))
      |> MishkaAutomationWeb.Live.follow(&topics/1)
      |> MishkaAutomationWeb.Live.off()
      |> Setup.assign_setup(session)
      |> put_view()

    {:ok, new_socket}
  end

  # What the person may open is what the page reads and shows; a part of another page is not read.
  defp assign_opened(%{assigns: %{current_user: user}} = socket) do
    reads = Map.new(Page.reads(), &{&1, :hidden})

    assign(socket,
      reads: Map.merge(reads, Map.new(Page.reads(user), &{&1, :loading})),
      opened: SidebarMenu.opened(user)
    )
  end

  defp topics(site_id),
    do:
      Topics.runs(site_id) ++
        Topics.workflows(site_id) ++
        Topics.cards(site_id) ++ Topics.projects(site_id) ++ Topics.spend(site_id)

  @impl true
  def handle_params(params, _uri, socket) do
    floors = floors(socket.assigns)
    pulse = Helpers.pick(params["pulse"], Page.pulses(), "24h")
    floor = Helpers.pick(params["floor"], floors, "project")
    lit = lit(params["state"])

    new_socket =
      socket
      |> assign(params: Map.take(params, ~w(floor state pulse)))
      |> assign(open: reopen(socket.assigns, floor, lit))
      |> assign(floor: floor, lit: lit)
      |> read_first(pulse)
      |> put_view()

    {:noreply, new_socket}
  end

  defp closed, do: %{groups: 1, lines: %{}}

  defp reopen(%{floor: floor, lit: lit, open: open}, floor, lit), do: open
  defp reopen(_assigns, _floor, _lit), do: closed()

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

  # The first connected address reads every part; a new span then reads only the pulse, its
  # numbers and the week's runs.
  defp read_first(%{assigns: %{started?: false}} = socket, pulse) do
    socket = assign(socket, pulse: pulse)

    case connected?(socket) do
      true -> socket |> assign(started?: true) |> loading(parts(socket))
      false -> socket
    end
  end

  defp read_first(%{assigns: %{pulse: pulse}} = socket, pulse), do: socket

  defp read_first(socket, pulse), do: socket |> assign(pulse: pulse) |> loading([:pulse])

  defp parts(socket), do: for({part, state} <- socket.assigns.reads, state != :hidden, do: part)

  # The parts the person waits for: drawn as their skeleton until they arrive.
  defp loading(socket, parts) do
    reads = Map.merge(socket.assigns.reads, Map.new(parts, &{&1, :loading}))
    Enum.reduce(parts, assign(socket, reads: reads), &start_read(&2, &1))
  end

  defp start_read(socket, part) do
    user = socket.assigns.current_user
    pulse = socket.assigns.pulse

    socket
    |> update(:pending, &MapSet.put(&1, part))
    |> MishkaGervaz.Messages.start_async({:read, part}, fn -> Page.fetch(part, user, pulse) end)
  end

  # A change heard live reads every part again, the page kept as it is until each arrives.
  defp refresh(socket), do: Enum.reduce(parts(socket), socket, &start_read(&2, &1))

  @impl true
  def handle_async({:read, part}, {:ok, {:ok, value}}, socket) do
    new_socket =
      socket
      |> update(:data, &Map.put(&1, part, value))
      |> update(:reads, &Map.put(&1, part, :ok))
      |> settled(part)
      |> put_view()

    {:noreply, new_socket}
  end

  def handle_async({:read, part}, {:ok, {:error, reason}}, socket),
    do: {:noreply, failed(socket, part, reason)}

  def handle_async({:read, part}, {:exit, reason}, socket),
    do: {:noreply, failed(socket, part, reason)}

  # A part the person waits for shows its error and "Try again"; a part read again behind a live
  # change keeps what is on the screen.
  defp failed(socket, part, reason) do
    Logger.warning("The Overview could not read its #{part}: #{Raised.kinds(reason)}")

    :telemetry.execute(@failed_event, %{count: 1}, %{
      part: part,
      site_id: socket.assigns.current_user.site_id
    })

    shown = if socket.assigns.reads[part] == :ok, do: :ok, else: :failed

    socket
    |> update(:reads, &Map.put(&1, part, shown))
    |> settled(part)
    |> put_view()
  end

  defp settled(socket, part) do
    pending = MapSet.delete(socket.assigns.pending, part)
    socket = assign(socket, pending: pending)

    case MapSet.size(pending) do
      0 -> read_done(socket)
      _more -> socket
    end
  end

  defp read_done(%{assigns: %{data: data}} = socket) do
    measurements =
      Map.reject(
        %{
          workflows: data[:floor] && length(data.floor),
          failed: data[:runs] && data.runs.failed,
          waiting: data[:waiting] && data.waiting.count,
          spent: data[:spend] && Decimal.to_float(data.spend.spent)
        },
        fn {_key, value} -> is_nil(value) end
      )

    :telemetry.execute(@read_event, measurements, %{
      site_id: socket.assigns.current_user.site_id
    })

    socket
  end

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

  def handle_event("light", %{"state" => state}, socket) when state in @lights,
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"state" => state}), replace: true)}

  def handle_event("more_squares", %{"group" => key}, socket) do
    new_socket =
      case Enum.any?(socket.assigns.view.floor.groups, &(to_string(&1.key) == key)) do
        true -> socket |> update(:open, &open_lines(&1, key)) |> put_view()
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("more_groups", _params, socket) do
    new_socket =
      case socket.assigns.view.floor.hidden_groups > 0 do
        true -> socket |> update(:open, &%{&1 | groups: &1.groups + 1}) |> put_view()
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("pulse", %{"pulse" => pulse}, socket) when pulse in ["24h", "7d"],
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"pulse" => pulse}), replace: true)}

  def handle_event("retry", %{"panel" => panel}, socket) do
    case Enum.find(Map.keys(@panels), &(Atom.to_string(&1) == panel)) do
      nil ->
        {:noreply, socket}

      panel ->
        failed = Enum.filter(@panels[panel], &(socket.assigns.reads[&1] == :failed))
        {:noreply, socket |> loading(failed) |> put_view()}
    end
  end

  def handle_event("site", %{"site" => site_id}, socket) do
    case AdminSite.keep(socket.assigns.current_user, site_id) do
      :ok -> {:noreply, push_navigate(socket, to: Routes.overview_path(), replace: true)}
      _refused -> {:noreply, socket}
    end
  end

  def handle_event(event, params, socket) when is_binary(event) do
    case event in Setup.events() do
      true -> {:noreply, Setup.handle(event, params, socket)}
      false -> {:noreply, socket}
    end
  end

  defp open_lines(open, key), do: %{open | lines: Map.update(open.lines, key, 1, &(&1 + 1))}

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## What the template draws

  defp put_view(socket) do
    %{data: data, reads: reads} = socket.assigns
    panels = Map.new(@panels, fn {panel, parts} -> {panel, status(reads, parts)} end)
    assign(socket, panels: panels, view: view(data, panels, socket.assigns))
  end

  defp status(reads, parts) do
    states = parts |> Enum.map(&Map.fetch!(reads, &1)) |> Enum.reject(&(&1 == :hidden))

    cond do
      states == [] -> :hidden
      :failed in states -> :failed
      :loading in states -> :loading
      true -> :ok
    end
  end

  defp view(data, panels, assigns) do
    floor = if assigns.reads.floor == :ok, do: data.floor, else: []
    counts = Page.state_counts(floor)
    total = length(floor)

    %{
      counts: counts,
      total: total,
      head: panels.floor == :ok && head(floor, total, assigns),
      band: panels.band == :ok && band(data, counts, total),
      floor: Page.floor_view(floor, assigns.floor, assigns.lit, assigns.open),
      failing: assigns.reads.lanes == :ok && failing(data.lanes, counts),
      floors: floor_options(assigns),
      levels: Page.level_counts(floor),
      bars: (panels.pulse == :ok && data.pulse.bars) || [],
      pulse_runs: pulse_runs(data)
    }
  end

  defp pulse_runs(%{pulse: %{runs: %{} = runs}}), do: runs
  defp pulse_runs(_data), do: nil

  defp head(_floor, total, %{all_sites: true}) do
    gettext(
      ".input {$count :number}\n.match $count\none {{1 workflow on {$sites} sites. You decide what may run on its own.}}\n* {{{$count} workflows on {$sites} sites. You decide what may run on its own.}}",
      count: Parts.number(total),
      sites: Page.site_count(),
      count: total
    )
  end

  defp head(floor, total, _one_site) do
    projects = floor |> MapSet.new(& &1.project_id) |> MapSet.size()

    gettext("{$workflows} across {$projects}. You decide what may run on its own.",
      workflows:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
          count: Parts.number(total),
          count: total
        ),
      projects:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 project}}\n* {{{$count} projects}}",
          count: projects
        )
    )
  end

  defp band(data, counts, total),
    do:
      workflow_tile(data[:floor], counts, total) ++
        going_tile(data[:runs]) ++
        waiting_tile(data[:waiting]) ++
        run_tiles(data[:runs], counts.failing) ++ spend_tile(data[:spend])

  defp workflow_tile(nil, _counts, _total), do: []

  defp workflow_tile(_floor, counts, total) do
    [
      %{
        key: "workflows",
        label: gettext("Workflows"),
        value: Parts.number(total),
        note: gettext("{$count} healthy", count: Parts.number(counts.healthy)),
        fg: "text-[#4fd39f]",
        dot: "bg-[#4fd39f]",
        navigate: Routes.workflows_path(),
        phone: false
      }
    ]
  end

  defp going_tile(nil), do: []

  defp going_tile(runs) do
    [
      %{
        key: "running",
        label: gettext("Running now"),
        value: Parts.number(runs.running),
        note: gettext("Live"),
        fg: "text-[#a5a1ff]",
        dot: "bg-[#a5a1ff]",
        blink: true,
        navigate: Routes.runs_path(state: "running")
      }
    ]
  end

  defp waiting_tile(nil), do: []

  defp waiting_tile(waiting) do
    [
      %{
        key: "waiting",
        label: gettext("Cards waiting for you"),
        value: Parts.number(waiting.count),
        note: waiting_note(waiting),
        until: waiting.count > 0 && waiting.soonest_until,
        from: waiting_from(waiting),
        fg: "text-[#f0b453]",
        dot: "bg-[#f0b453]",
        blink: waiting.count > 0,
        navigate: Routes.decisions_path()
      }
    ]
  end

  defp run_tiles(nil, _failing), do: []

  defp run_tiles(runs, failing) do
    [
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
        value: Parts.number(runs.failed),
        note: failed_note(runs.failed_workflows, failing),
        fg: "text-[#f08aa0]",
        dot: "bg-[#f08aa0]",
        navigate: Routes.runs_path(state: "failed", range: "today")
      }
    ]
  end

  defp spend_tile(nil), do: []

  defp spend_tile(month) do
    [
      %{
        key: "spend",
        label: gettext("Spend this month"),
        value: Words.dollars(month.spent, month.unpriced_calls),
        note: Helpers.spend_note(month),
        fg: "text-[#a5a1ff]",
        dot: "bg-[#a5a1ff]",
        navigate: Routes.trust_path(),
        phone: false
      }
    ]
  end

  # The Runs page counts the runs that wait, this tile the cards: it says how the two meet.
  defp waiting_from(%{count: 0}), do: nil

  defp waiting_from(%{runs: 0}), do: gettext("None of them from a run")

  defp waiting_from(%{runs: runs, outside: 0}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{From 1 run}}\n* {{From {$count} runs}}",
        count: runs
      )

  defp waiting_from(%{runs: runs, outside: outside}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{From 1 run, {$outside} asked outside a run}}\n* {{From {$count} runs, {$outside} asked outside a run}}",
        count: runs,
        outside: Parts.number(outside)
      )

  # The tile counts the runs that failed today; the lanes beside it stay red until a later run goes well,
  # so it says how many of those there are.
  defp failed_note(0, 0), do: gettext("None failed")

  defp failed_note(0, failing),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow still failing}}\n* {{{$count} workflows still failing}}",
        count: failing
      )

  defp failed_note(workflows, failing) do
    today =
      gettext(
        ".input {$count :number}\n.match $count\none {{In 1 workflow}}\n* {{In {$count} workflows}}",
        count: workflows
      )

    case failing do
      0 -> today
      _some -> gettext("{$today}, {$count} still failing", today: today, count: failing)
    end
  end

  defp waiting_note(%{count: 0}), do: gettext("All answered")

  defp waiting_note(%{soonest_until: %DateTime{}}),
    do: gettext("Soonest: {$time} left", time: "%{left}")

  defp waiting_note(_waiting), do: gettext("No end time")

  defp today_note(runs, size \\ :wide)
  defp today_note(%{total: 0}, _size), do: gettext("None yet today")

  # The share is of the runs that ended, as the pulse and the Runs page count it.
  defp today_note(%{well_share: nil}, _size), do: gettext("None ended yet")

  defp today_note(runs, :phone),
    do: gettext("{$share} well", share: Parts.share(runs.well_share))

  defp today_note(runs, _wide),
    do: gettext("{$share} of the ended finished well", share: Parts.share(runs.well_share))

  defp failing(%{lanes: [%{shown_state: :failing} = first | _rest]} = lanes, counts) do
    %{
      id: first.id,
      name: first.name,
      project: (first.project && first.project.name) || gettext("No project"),
      line: Page.failing_line(first, lanes.drop),
      more: max(counts.failing - 1, 0)
    }
  end

  defp failing(_lanes, _counts), do: nil

  @doc false
  def waiting_head(:hidden), do: gettext("What you may open in Automation.")
  def waiting_head(_read), do: gettext("You decide what may run on its own.")

  defp floor_options(assigns) do
    labels = %{
      "project" => gettext("By project"),
      "level" => gettext("By level"),
      "site" => gettext("By site")
    }

    for floor <- floors(assigns), do: %{value: floor, label: Map.fetch!(labels, floor)}
  end

  @doc false
  def opens?(opened, key), do: Enum.any?(opened, &(&1.key == key))

  @doc false
  def month_name(today), do: Localized.date(today, :MMMM)
end
