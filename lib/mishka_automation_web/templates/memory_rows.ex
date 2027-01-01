# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.MemoryRows do
  @moduledoc """
  The rows of the Control room's Memory runs part (#142), the template of
  `MishkaAutomation.MemoryWorkflow`'s table: a search box, then one row a memory workflow with its
  name (a master on All sites sees its site), its memory state, its runs in flight against its
  cap and the last minute's numbers (`MishkaAutomationWeb.Control.MemoryNumbers`, which every node's
  numbers reach each second), and its controls: Pause and Move to durable while it runs in
  memory, Turn on again while it does not, Stop what is in flight, and its cap, which opens the
  workflow's Settings. Each control asks why first (`MishkaAutomationWeb.Control.Memory`).

  While a read that starts the list afresh runs, the rows fade and four grey rows take their place
  after 0.2 s. An empty list says how a workflow comes to run in memory; one the search emptied
  offers "Clear the search". More than a page ends with "Load more workflows".
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, Design, PageFilters, Routes}
  alias MishkaAutomationWeb.Control.MemoryNumbers
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "minmax(0,1.4fr) 128px 112px minmax(0,1.1fr) 292px"
  @skeleton ["58%", "44%", "66%", "50%"]

  @impl true
  def name, do: :memory_rows

  @impl true
  def label, do: gettext("Memory workflows")

  @impl true
  def icon, do: "hero-bolt"

  @impl true
  def description, do: gettext("One row a workflow that runs in memory, with its live numbers")

  @doc "A memory state as a pill: its tone and its words."
  @spec state(atom()) :: map()
  def state(:paused), do: Design.tone(:mute) |> Map.merge(%{label: gettext("Paused"), pulse: nil})

  def state(:durable),
    do: Design.tone(:blue) |> Map.merge(%{label: gettext("Runs durable"), pulse: nil})

  def state(_on),
    do: Design.tone(:ok) |> Map.merge(%{label: gettext("In memory"), pulse: nil})

  @doc """
  A row's pill: its own state, or its site's when the site paused its memory runs or moved them to
  durable and the workflow's own is not stricter (`MishkaAutomation.Memory.Control.state/2`);
  `:off` for a site a master has not turned memory runs on for, whose starts run durable.
  """
  @spec row_state(atom() | nil, atom() | nil) :: map()
  def row_state(:off, _own),
    do:
      Design.tone(:blue)
      |> Map.merge(%{label: gettext("Runs durable: memory is off for this site"), pulse: nil})

  def row_state(site, own) do
    case {site, MishkaAutomation.Memory.Control.state(site || :on, own)} do
      {:paused, :paused} when own != :paused ->
        Design.tone(:mute) |> Map.merge(%{label: gettext("Paused by the site"), pulse: nil})

      {:durable, :durable} when own != :durable ->
        Design.tone(:blue) |> Map.merge(%{label: gettext("Durable by the site"), pulse: nil})

      {_site, held} ->
        state(held)
    end
  end

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:skeleton, @skeleton)
      |> assign(:q, Helpers.filter_value(state, :q))

    ~H"""
    <div id={@static.id} data-testid="memory-table">
      <form
        id={"#{@static.id}-filter"}
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
        role="search"
        class="flex flex-wrap items-center gap-2.5 px-5 pb-3"
      >
        <div class="relative max-w-[320px] flex-[1_1_220px]">
          <input
            type="text"
            name="q"
            value={@q || ""}
            placeholder={gettext("Search by workflow…")}
            aria-label={gettext("Search memory workflows")}
            phx-debounce="300"
            data-testid="memory-search"
            class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[12.5px] font-medium text-[#3a382f] outline-none"
          />
          <span class="pointer-events-none absolute top-2.5 left-[11px] flex text-[#6f6d68]">
            <Components.glyph name="search" size={15} />
          </span>
        </div>
        <PageFilters.site
          table={%{state: @state, static: @static, myself: @myself}}
          class={PageFilters.beside()}
          testid="memory-site-filter"
        />
      </form>

      <div class="overflow-x-auto">
        <div class={["min-w-[900px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <div
            class={[
              "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
              Components.card_mode(:head)
            ]}
            style={"grid-template-columns: #{@grid}"}
          >
            <span>{gettext("Workflow")}</span>
            <span>{gettext("State")}</span>
            <span>{gettext("In flight / cap")}</span>
            <span>{gettext("Last minute")}</span>
            <span class="text-right">{gettext("Controls")}</span>
          </div>

          <div :if={@loading?} class="mk-late" data-testid="memory-skeleton">
            <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
          </div>

          <div :if={@failed?}>{render_error(assigns)}</div>

          <div
            id={"#{@static.id}-rows"}
            phx-update="stream"
            class={[@loading? && "mk-stale"]}
            data-testid="memory-rows"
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

          <div
            :if={@empty? and !@failed? and !@loading?}
            class="flex flex-col items-center gap-1.5 px-5 py-[34px] text-center"
            data-testid="memory-empty"
          >
            <span class="flex h-11 w-11 items-center justify-center rounded-[13px] bg-[#f2f1ec] text-[#5c5a54]">
              <Components.glyph name={(@q && "search") || "bolt"} size={20} />
            </span>
            <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {(@q && gettext("No workflow matches")) || gettext("No workflow runs in memory")}
            </div>
            <div class="max-w-[440px] text-xs font-medium text-[#6f6d68]">
              {empty_text(@q)}
            </div>
            <button
              :if={@q}
              type="button"
              phx-click="clear_filters"
              phx-target={@myself}
              data-testid="memory-clear"
              class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
            >
              {gettext("Clear the search")}
            </button>
          </div>
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center px-5 pt-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Load more workflows")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    record = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(record))
      |> assign(:path, Routes.workflow_path(record.id))
      |> assign(:settings, Routes.workflow_path(record.id, "settings"))
      |> assign(:pill, row_state(record.site_state, record.memory_state))
      |> assign(:on?, record.memory_state in [nil, :on])
      |> assign(:site_held?, record.site_state not in [nil, :on])

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="memory-row"
      data-state={@record.memory_state}
      class={[
        "mk-row relative grid items-center gap-3 border-b border-[#f0efea] px-5 py-[11px]",
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class="flex min-w-0 items-center gap-2.5 min-[641px]:max-[980px]:col-span-full">
        <span class="flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
          <Components.glyph name="bolt" size={15} />
        </span>
        <span class="min-w-0">
          <.link
            navigate={@path}
            class="block truncate text-[13px] font-bold text-[#17161a] no-underline"
            data-testid={"memory-workflow-#{@record.id}"}
          >
            {@record.name}
          </.link>
          <span
            :if={@record.site_name not in [nil, ""]}
            title={gettext("Site: {$name}", name: @record.site_name)}
            class="mt-0.5 block truncate"
          >
            <Components.site_label name={@record.site_name} testid="memory-site" />
          </span>
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("State")}</Components.card_label>
        <Components.pill
          entry={@pill}
          class="px-[9px]! py-[3px]!"
          testid={"memory-state-#{@record.id}"}
        />
      </span>
      <.live_component
        module={MemoryNumbers}
        id={"memory-numbers-#{@record.id}"}
        workflow_id={@record.id}
        cap={@record.memory_at_once}
        in_flight={@record.in_flight}
        counts={@record.counts}
      />
      <span class={[
        "flex flex-wrap items-center justify-end gap-1.5",
        Components.card_mode(:cell)
      ]}>
        <Components.action_button
          :if={@on? and not @site_held?}
          icon="pause"
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@record.id}
          phx-value-do="paused"
          data-testid={"memory-pause-#{@record.id}"}
        >
          {gettext("Pause")}
        </Components.action_button>
        <Components.action_button
          :if={@on? and not @site_held?}
          icon="swap"
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@record.id}
          phx-value-do="durable"
          data-testid={"memory-durable-#{@record.id}"}
        >
          {gettext("Durable")}
        </Components.action_button>
        <Components.action_button
          :if={!@on? and not @site_held?}
          icon="play"
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@record.id}
          phx-value-do="on"
          data-testid={"memory-on-#{@record.id}"}
        >
          {gettext("Turn on")}
        </Components.action_button>
        <Components.action_button
          variant={:danger_outline}
          icon="stop"
          class="h-8! px-2.5! text-[11.5px]!"
          phx-click="memory_press"
          phx-value-id={@record.id}
          phx-value-do="cancelled"
          data-testid={"memory-cancel-#{@record.id}"}
        >
          {gettext("Stop")}
        </Components.action_button>
        <Components.action_button
          variant={:icon}
          icon="sliders"
          label={gettext("Change its cap, in its Settings")}
          navigate={@settings}
          class="h-8! w-8!"
          data-testid={"memory-cap-#{@record.id}"}
        />
      </span>
    </div>
    """
  end

  attr(:grid, :string, required: true)
  attr(:width, :string, required: true)

  defp skeleton_row(assigns) do
    ~H"""
    <div
      class={[
        "grid items-center gap-3 border-b border-[#f0efea] px-5 py-[11px]",
        Components.card_mode(:row),
        "max-[980px]:bg-white"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class="mk-skel h-7 rounded-[7px]" style={"width: #{@width}"}></span>
      <span class="mk-skel h-[22px] rounded-[20px]"></span>
      <span class="mk-skel h-3.5 rounded-[7px]"></span>
      <span class="mk-skel h-3.5 rounded-[7px]"></span>
      <span class="mk-skel h-8 rounded-[10px]"></span>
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
    <div class="mk-late" data-testid="memory-skeleton">
      <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
    </div>
    """
  end

  @doc false
  def empty_text(nil),
    do:
      gettext(
        "A workflow runs in memory when its Settings say so and memory runs are on for this site: no journal, an answer in milliseconds."
      )

  def empty_text(q),
    do: gettext("Nothing fits \"{$search}\". Try another workflow name.", search: q)
end
