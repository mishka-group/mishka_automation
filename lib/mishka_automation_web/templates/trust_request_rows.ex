# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.TrustRequestRows do
  @moduledoc """
  The rows of Autonomy levels' Requests (#168), the template of
  `MishkaAutomation.Resources.Fragments.LevelRequestTable`: a search box (the table's `find`
  filter), then one row a request with its workflow (a master on All sites sees its site), who
  asked when, why, its move as two level squares, three meters (runs at the level, good runs in a
  row and the checks this move needs, each against the site's rule) and its status, with the day
  it closes by itself. Pressing a row marks it and sends `trust_open`
  (`MishkaAutomationWeb.Trust.Decide`), which opens its panel beside the list.

  While a read that starts the list afresh runs, the rows fade and four grey rows take their place
  after 0.2 s; the first read shows only those grey rows. An empty list says nobody asks; one a
  search or the page's status emptied says so and offers "Clear the search". More than a page
  ends with "Load more requests".

  ## Test ids

  `trust-request-search`, `trust-request-row` (with `data-status`), `trust-request-skeleton`,
  `trust-request-empty`, `trust-request-clear`; the cells' own in `MishkaAutomationWeb.Trust.Cells`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Trust.{Cells, Request, When}
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @grid "minmax(0,1.7fr) 76px minmax(0,1.6fr) 158px"
  @skeleton ["62%", "48%", "70%", "54%"]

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
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:skeleton, @skeleton)
      |> assign(:find, Helpers.filter_value(state, :find))
      |> assign(:kept?, kept?(state))

    ~H"""
    <div id={@static.id} data-testid="trust-request-table">
      <form
        id={"#{@static.id}-filter"}
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
        role="search"
        class="flex flex-wrap items-center gap-2.5 px-5 pb-3"
      >
        <div class="relative max-w-[340px] flex-[1_1_220px]">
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
        </div>
      </form>

      <div class={Components.card_mode(:frame)}>
        <div
          class={[
            "grid items-center gap-3.5 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
            Components.card_mode(:head)
          ]}
          style={"grid-template-columns: #{@grid}"}
        >
          <span>{gettext("Workflow")}</span>
          <span>{gettext("Move")}</span>
          <span>{gettext("Evidence")}</span>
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
            :if={@find}
            type="button"
            phx-click="clear_filters"
            phx-target={@myself}
            data-testid="trust-request-clear"
            class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          >
            {gettext("Clear the search")}
          </button>
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center px-5 pt-3">
        <Shared.render_load_more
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
    Enum.any?([:find, :status, :move], &Helpers.filter_value(state, &1))
  end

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
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <button
        :if={@open}
        type="button"
        phx-click={@open}
        data-role="gervaz-row-button"
        class="absolute inset-0 z-0 cursor-pointer rounded-[inherit] border-0 bg-transparent p-0 outline-none focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[#5b57d6]"
      >
        <span class="sr-only">{gettext("Open the request of %{name}", name: @request.name)}</span>
      </button>
      <span class="pointer-events-none relative flex min-w-0 flex-col gap-0.5 min-[641px]:max-[980px]:col-span-full">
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
      <span class={["pointer-events-none relative", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Move")}</Components.card_label>
        <span data-testid="trust-request-move">
          <Cells.move_chips from={@request.from} to={@request.to} />
        </span>
      </span>
      <span
        class={[
          "pointer-events-none relative grid min-w-0 grid-cols-3 gap-2.5",
          Components.card_mode(:wide)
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
        Components.card_mode(:cell)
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

  attr(:grid, :string, required: true)
  attr(:width, :string, required: true)

  defp skeleton_row(assigns) do
    ~H"""
    <div
      class={[
        "grid items-center gap-3.5 border-b border-[#f0efea] px-5 py-3",
        Components.card_mode(:row),
        "max-[980px]:bg-white"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class="mk-skel h-8 rounded-[7px]" style={"width: #{@width}"}></span>
      <span class="mk-skel h-[22px] w-14 rounded-[7px]"></span>
      <span class="mk-skel h-6 rounded-[7px]"></span>
      <span class="mk-skel h-[22px] w-28 rounded-[20px]"></span>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:skeleton, @skeleton)

    ~H"""
    <div class="mk-late" data-testid="trust-request-skeleton">
      <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
    </div>
    """
  end

  @doc false
  def empty_text(true),
    do: gettext("Nothing here fits what the list is kept to. Clear the search or pick All.")

  def empty_text(false),
    do:
      gettext(
        "A workflow asks to go up once its runs hold the site's rule. Its request shows here for a person to decide."
      )
end
