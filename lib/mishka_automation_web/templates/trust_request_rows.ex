# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.TrustRequestRows do
  @moduledoc """
  The rows of Autonomy levels' Requests (#168), the template of
  `MishkaAutomation.Resources.Fragments.LevelRequestTable`: the filter bar, then one row a
  request with its workflow (a master on All sites sees its site), who asked when, why, its move
  as two level squares, three meters (runs at the level, good runs in a row and the checks this
  move needs, each against the site's rule) and its status, with the day it closes by itself.
  Pressing a row marks it and sends `trust_open` (`MishkaAutomationWeb.Trust.Decide`), which opens
  its panel beside the list.

  ## The filter bar

  The table's three filters, drawn from its state: where the requests stand as a split bar, then
  the `status` chips (All, ready, need checks, need runs, close by themselves soon) and the `move`
  chips (All, 1 → 2, 2 → 3, 3 → 4), each with the count of rows picking it shows (the filters'
  `counts`, `filter_counts`), and the `find` search box. The picked chip is filled and carries an
  ×; pressing it again or All takes it off, and "Clear filters" takes every filter off while one
  is on. Each press goes to the page (`requests_status`, `requests_move`, `requests_find`,
  `requests_clear`), which writes the address the table reads back. One workflow's Trust tab (a
  fixed `workflow`) draws no bar.

  While a read that starts the list afresh runs, the rows fade and four grey rows take their place
  after 0.2 s; the first read shows only those grey rows. An empty list says nobody asks; one a
  filter emptied says so and offers "Clear filters". More than a page ends with "Load more
  requests".

  ## Test ids

  `trust-status` (the bar), `trust-status-<all|ready|checks|runs|closing>` and
  `trust-by-move-<all|1|2|3>` (with `aria-pressed` and `data-count`), `trust-status-skeleton`
  (while the counts are read), `trust-split`, `trust-request-search`, `trust-request-clear-all`,
  `trust-request-row` (with `data-status`), `trust-request-skeleton`, `trust-request-empty`,
  `trust-request-clear`; the cells' own in `MishkaAutomationWeb.Trust.Cells`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Trust.{Cells, Charts, Request, When}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  # Four columns while the list is 760px wide or more. Narrower (the detail beside it takes its
  # share), a request is two lines: its name and status, then its move; the evidence takes the third
  # line across. Under 980px of screen the rows are cards (`Components.card_mode/1`).
  @grid "grid-cols-[minmax(0,1.7fr)_76px_minmax(0,1.6fr)_158px] min-[981px]:@max-[759px]:grid-cols-[minmax(0,1fr)_auto]"
  @narrow_head "min-[981px]:@max-[759px]:hidden"
  @narrow_name "min-[981px]:@max-[759px]:col-start-1 min-[981px]:@max-[759px]:row-start-1"
  @narrow_status "min-[981px]:@max-[759px]:col-start-2 min-[981px]:@max-[759px]:row-start-1"
  @narrow_move "min-[981px]:@max-[759px]:col-start-1 min-[981px]:@max-[759px]:row-start-2"
  @narrow_evidence "min-[981px]:@max-[759px]:col-span-full min-[981px]:@max-[759px]:row-start-3"
  @skeleton ["62%", "48%", "70%", "54%"]
  @groups [
    {"ready", "bg-[#1f9d6b]"},
    {"checks", "bg-[#e0a23a]"},
    {"runs", "bg-[#b9b6ad]"}
  ]

  @impl true
  def name, do: :trust_request_rows

  @impl true
  def label, do: gettext("Requests to go up")

  @impl true
  def icon, do: "hero-arrow-trending-up"

  @impl true
  def description, do: gettext("One row a request to go up, with what its runs show")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:narrow_head, @narrow_head)
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:skeleton, @skeleton)
      |> assign(:kept?, kept?(state))
      |> assign(:bar?, bar?(state))

    ~H"""
    <div id={@static.id} class="@container" data-testid="trust-request-table">
      <.filter_bar :if={@bar?} state={@state} static={@static} myself={@myself} kept?={@kept?} />

      <div class={Components.card_mode(:frame)}>
        <div class={[
          "grid items-center gap-3.5 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          @grid,
          @narrow_head,
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Workflow")}</span>
          <span>{gettext("Move")}</span>
          <span>{gettext("Its runs")}</span>
          <span>{gettext("Status")}</span>
        </div>

        <div :if={@loading?} class="mk-late" data-testid="trust-request-skeleton">
          <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
        </div>

        <div :if={@failed?}>{render_error(assigns)}</div>

        <div
          id={"#{@static.id}-rows"}
          phx-update="stream"
          class={[@loading? && "mk-stale"]}
          data-testid="trust-request-rows"
        >
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
            grid={@grid}
          />
        </div>

        <span
          :if={!@loading?}
          id={"#{@static.id}-drawn"}
          hidden
          phx-mounted={JS.push("requests_drawn")}
        ></span>

        <div
          :if={@empty? and !@failed? and !@loading?}
          class="flex flex-col items-center gap-1.5 px-5 py-[34px] text-center"
          data-testid="trust-request-empty"
        >
          <span class="flex h-11 w-11 items-center justify-center rounded-[13px] bg-[#edf7f1] text-[#177a53]">
            <Components.glyph name={(@kept? && "search") || "check"} size={20} />
          </span>
          <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {(@kept? && gettext("No request matches")) || gettext("Nobody asks to go up")}
          </div>
          <div class="max-w-[440px] text-xs font-medium text-[#6f6d68]">
            {empty_text(@kept?)}
          </div>
          <button
            :if={@kept? and @bar?}
            type="button"
            phx-click="requests_clear"
            data-testid="trust-request-clear"
            class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          >
            {gettext("Clear filters")}
          </button>
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center px-5 pt-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Load more requests")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp kept?(state) do
    Enum.any?([:find, :site, :status, :move], &Helpers.filter_value(state, &1))
  end

  defp bar?(%{fixed_filters: %{workflow: _workflow}}), do: false
  defp bar?(%{static: _static}), do: true
  defp bar?(_no_state), do: false

  attr(:state, :map, required: true)
  attr(:static, :any, required: true)
  attr(:myself, :any, required: true)
  attr(:kept?, :boolean, required: true)

  defp filter_bar(assigns) do
    state = assigns.state
    status = Map.get(state.filter_counts || %{}, :status)
    moves = Map.get(state.filter_counts || %{}, :move)

    assigns =
      assign(assigns,
        status: Helpers.filter_value(state, :status),
        move: Helpers.filter_value(state, :move),
        find: Helpers.filter_value(state, :find),
        status_counts: counted(status),
        move_counts: counted(moves),
        parts:
          for {key, class} <- @groups do
            %{key: key, class: class, title: group_name(key), count: count(status, key)}
          end
      )

    ~H"""
    <div class="flex flex-col gap-3 px-5 pb-3" data-testid="trust-status">
      <span
        :if={!@status_counts}
        class="mk-skel block h-3.5 rounded-[7px]"
        data-testid="trust-status-skeleton"
      ></span>
      <Charts.split
        :if={@status_counts}
        parts={@parts}
        label={Enum.map_join(@parts, ", ", &"#{&1.title}: #{Localized.number(&1.count)}")}
      />
      <div class="flex flex-wrap items-center justify-between gap-x-6 gap-y-2.5">
        <div
          class="flex flex-wrap items-center gap-1.5"
          role="group"
          aria-label={gettext("Keep the list to where the requests stand")}
        >
          <.chip
            event="requests_status"
            name="status"
            value=""
            on?={is_nil(@status)}
            count={count(@status_counts, "")}
            testid="trust-status-all"
          >
            {gettext("All")}
          </.chip>
          <.chip
            :for={part <- @parts}
            event="requests_status"
            name="status"
            value={part.key}
            on?={@status == part.key}
            count={count(@status_counts, part.key)}
            title={part.title}
            testid={"trust-status-#{part.key}"}
          >
            <span class={["inline-block h-2 w-2 rounded-full", part.class]}></span>
            {group_words(part.key)}
          </.chip>
          <.chip
            event="requests_status"
            name="status"
            value="closing"
            on?={@status == "closing"}
            count={count(@status_counts, "closing")}
            title={gettext("Close by themselves within 7 days")}
            testid="trust-status-closing"
          >
            <span class="inline-block h-2 w-2 rounded-full border-2 border-[#c8546d]"></span>
            {gettext("close within 7 days")}
          </.chip>
        </div>
        <div
          class="flex flex-wrap items-center gap-1.5"
          role="group"
          aria-label={gettext("Keep the list to one move")}
        >
          <span class="text-[11px] font-bold text-[#8a877f]">{gettext("By move")}</span>
          <.chip
            event="requests_move"
            name="move"
            value=""
            on?={is_nil(@move)}
            count={count(@move_counts, "")}
            testid="trust-by-move-all"
          >
            {gettext("All")}
          </.chip>
          <.chip
            :for={from <- 1..3}
            event="requests_move"
            name="move"
            value={to_string(from)}
            on?={@move == to_string(from)}
            count={count(@move_counts, to_string(from))}
            title={gettext("Keep the list to the requests from level {$n}", n: from)}
            testid={"trust-by-move-#{from}"}
          >
            <Cells.move_chips from={from} to={from + 1} />
          </.chip>
        </div>
      </div>
      <div class="flex flex-wrap items-center gap-2.5">
        <form
          id="trust-requests-find"
          phx-change="requests_find"
          phx-submit="requests_find"
          role="search"
          class="relative max-w-[340px] flex-[1_1_220px]"
        >
          <input
            type="text"
            name="find"
            value={@find || ""}
            placeholder={gettext("Search a workflow…")}
            aria-label={gettext("Search the requests by workflow")}
            phx-debounce="300"
            data-testid="trust-request-search"
            class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[12.5px] font-medium text-[#3a382f] outline-none"
          />
          <span class="pointer-events-none absolute top-2.5 left-[11px] flex text-[#6f6d68]">
            <Components.glyph name="search" size={15} />
          </span>
        </form>
        <PageFilters.site
          table={%{state: @state, static: @static, myself: @myself}}
          class={PageFilters.beside()}
          testid="trust-request-site"
        />
        <button
          :if={@kept?}
          type="button"
          phx-click="requests_clear"
          data-testid="trust-request-clear-all"
          class="inline-flex h-9 cursor-pointer items-center gap-1.5 rounded-[10px] border-0 bg-transparent px-2 text-xs font-extrabold text-[#4f4bcc] hover:bg-[#f2f1fc]"
        >
          <Components.glyph name="x" size={13} stroke="2.2" />
          {gettext("Clear filters")}
        </button>
      </div>
    </div>
    """
  end

  attr(:event, :string, required: true)
  attr(:name, :string, required: true)
  attr(:value, :string, required: true)
  attr(:on?, :boolean, required: true)
  attr(:count, :integer, default: nil)
  attr(:title, :string, default: nil)
  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)

  defp chip(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={@event}
      phx-value-status={@name == "status" && @value}
      phx-value-move={@name == "move" && @value}
      aria-pressed={to_string(@on?)}
      title={@title}
      data-testid={@testid}
      data-count={@count}
      class={[
        "relative inline-flex h-7 flex-none cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[20px] border px-2.5 text-[11.5px] font-semibold transition-[background] duration-150",
        (@on? && "border-[#6d69e6] bg-[#f2f1fc] text-[#3b37a8] shadow-[inset_0_0_0_1px_#6d69e6]") ||
          "border-[#ecebe6] bg-white text-[#3a382f] hover:bg-[#f7f6f3]"
      ]}
    >
      <b :if={@count} class={["font-extrabold", Components.mono_font()]}>
        {Localized.number(@count)}
      </b>
      <span :if={!@count} class="mk-skel inline-block h-3 w-5 rounded-[5px]"></span>
      {render_slot(@inner_block)}
      <span :if={@on? and @value != ""} class="-mr-0.5 flex text-[#6d69e6]" aria-hidden="true">
        <Components.glyph name="x" size={12} stroke="2.4" />
      </span>
    </button>
    """
  end

  defp counted(%{"" => _all} = counts), do: counts
  defp counted(_none), do: nil

  defp count(%{} = counts, key), do: Map.get(counts, key, 0)
  defp count(_none, _key), do: nil

  defp group_name("ready"), do: gettext("Ready to raise")
  defp group_name("checks"), do: gettext("Needs checks")
  defp group_name("runs"), do: gettext("Needs runs")

  defp group_words("ready"), do: gettext("ready")
  defp group_words("checks"), do: gettext("need checks")
  defp group_words("runs"), do: gettext("need runs")

  @impl true
  def render_item(assigns) do
    request = Request.summary(assigns.record)

    assigns =
      assigns
      |> assign(:request, request)
      |> assign(:new?, TableTemplate.just_arrived?(assigns.record))
      |> assign(:open, open(assigns.static, assigns.record, assigns.id))
      |> assign(:at, When.text(request.asked_at, request.site_id))
      |> assign(:at_title, When.title(request.asked_at, request.site_id))
      |> assign(:expires, Request.expires_text(request))
      |> narrow()

    ~H"""
    <div
      id={@id}
      role="row"
      data-role="trust-request-row"
      data-testid="trust-request-row"
      data-status={status_key(@request.status)}
      class={[
        "mk-row group relative grid items-center gap-3.5 border-b border-[#f0efea] px-5 py-3",
        "[&.mk-cur]:bg-[#f6f5fd] [&.mk-cur]:shadow-[inset_3px_0_0_#6d69e6]",
        @grid,
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
    >
      <button
        :if={@open}
        type="button"
        phx-click={@open}
        data-role="gervaz-row-button"
        class="absolute inset-0 z-0 cursor-pointer rounded-[inherit] border-0 bg-transparent p-0 outline-none focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[#5b57d6]"
      >
        <span class="sr-only">{gettext("Open the request of {$name}", name: @request.name)}</span>
      </button>
      <span class={[
        "pointer-events-none relative flex min-w-0 flex-col gap-0.5 min-[641px]:max-[980px]:col-span-full",
        @narrow_name
      ]}>
        <span
          class="truncate text-[13px] font-bold text-[#17161a]"
          data-testid="trust-request-name"
        >
          {@request.name}
        </span>
        <span class="flex min-w-0 flex-wrap items-center gap-x-1.5 text-[11.5px] font-medium text-[#6f6d68]">
          <Components.site_label :if={@request.site} name={@request.site} testid="trust-request-site" />
          <span data-testid="trust-request-asked" class="truncate">
            {@request.asked_by} · <span title={@at_title}>{@at}</span>
          </span>
        </span>
        <span
          :if={@request.reason not in [nil, ""]}
          class="truncate text-[11.5px] text-[#5c5a54] italic"
          data-testid="trust-request-reason"
        >
          {@request.reason}
        </span>
      </span>
      <span class={["pointer-events-none relative", Components.card_mode(:cell), @narrow_move]}>
        <Components.card_label>{gettext("Move")}</Components.card_label>
        <span data-testid="trust-request-move">
          <Cells.move_chips from={@request.from} to={@request.to} />
        </span>
      </span>
      <span
        class={[
          "pointer-events-none relative grid min-w-0 grid-cols-3 gap-2.5",
          Components.card_mode(:wide),
          @narrow_evidence
        ]}
        data-testid="trust-request-evidence"
      >
        <Cells.meter
          label={gettext("Runs")}
          have={@request.runs.have}
          need={@request.runs.need}
          text={Request.of_text(@request.runs, :runs)}
          testid="trust-request-runs"
        />
        <Cells.meter
          label={gettext("In a row")}
          have={@request.in_a_row.have}
          need={@request.in_a_row.need}
          text={Request.of_text(@request.in_a_row, :in_a_row)}
          testid="trust-request-in-a-row"
        />
        <Cells.meter
          label={gettext("Checks")}
          have={@request.checks_done}
          need={length(@request.checks)}
          text={Request.checks_text(@request)}
          testid="trust-request-checks"
        />
      </span>
      <span class={[
        "pointer-events-none relative flex flex-col items-start gap-1",
        Components.card_mode(:cell),
        @narrow_status
      ]}>
        {Cells.request_status(@record)}
        <span
          :if={@expires}
          class="text-[11px] font-medium text-[#8a877f]"
          data-testid="trust-request-expires"
        >
          {@expires}
        </span>
      </span>
    </div>
    """
  end

  # The row's press: it marks the row as the opened one, then sends the table's row event.
  defp open(static, record, id) do
    case Shared.row_event(static, record) do
      {event, values} ->
        "mk-cur"
        |> JS.remove_class(to: "[data-role=trust-request-row].mk-cur")
        |> JS.add_class("mk-cur", to: "##{id}")
        |> JS.push(event, value: values)

      nil ->
        nil
    end
  end

  defp status_key(:ready), do: "ready"
  defp status_key({key, _count}), do: Atom.to_string(key)

  # The classes that place a row's parts on the narrow list's three lines.
  defp narrow(assigns) do
    assign(assigns,
      narrow_name: @narrow_name,
      narrow_move: @narrow_move,
      narrow_evidence: @narrow_evidence,
      narrow_status: @narrow_status
    )
  end

  attr(:grid, :string, required: true)
  attr(:width, :string, required: true)

  defp skeleton_row(assigns) do
    assigns = narrow(assigns)

    ~H"""
    <div class={[
      "grid items-center gap-3.5 border-b border-[#f0efea] px-5 py-3",
      @grid,
      Components.card_mode(:row),
      "max-[980px]:bg-white"
    ]}>
      <span class={["mk-skel h-8 rounded-[7px]", @narrow_name]} style={"width: #{@width}"}></span>
      <span class={["mk-skel h-[22px] w-14 rounded-[7px]", @narrow_move]}></span>
      <span class={["mk-skel h-6 rounded-[7px]", @narrow_evidence]}></span>
      <span class={["mk-skel h-[22px] w-28 rounded-[20px]", @narrow_status]}></span>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:skeleton, @skeleton)
      |> assign(:bar?, bar?(state))
      |> assign(:kept?, bar?(state) and kept?(state))

    ~H"""
    <.filter_bar :if={@bar?} state={@state} static={@static} myself={@myself} kept?={@kept?} />
    <div class="mk-late" data-testid="trust-request-skeleton">
      <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
    </div>
    """
  end

  @doc false
  def empty_text(true),
    do: gettext("Nothing here fits what the list is kept to. Clear filters to see every request.")

  def empty_text(false),
    do:
      gettext(
        "A workflow asks to go up once its runs hold its rule. Its request shows here for a person to decide."
      )
end
