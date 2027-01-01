# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.TrustHistoryRows do
  @moduledoc """
  The rows of Autonomy levels' History (#168), the template of
  `MishkaAutomation.Resources.Fragments.LevelChangeTable`: Search and the kind filter (the
  table's `q` and `kind`), then one row an entry, the newest first: the level it left the workflow
  at on a badge tinted by its kind (green raised, rose lowered, amber refused, grey the rest),
  what happened and to which workflow (a master on All sites sees its site), why and by whom, and
  when in the site's time zone with Undo under an answer the reader gave a moment ago
  (`MishkaAutomationWeb.Trust.Cells.history_when/2`). One workflow's Trust tab, a narrow column,
  draws the same rows with why and by whom on a line of their own under what happened. Every text is
  there in full, on as many lines as it takes.

  While a read that starts the list afresh runs, the rows fade and four grey rows take their place
  after 0.2 s; the first read shows only those grey rows. More than a page ends with "Load more
  entries".

  ## Test ids

  `trust-history-search`, `trust-history-row` (with `data-kind`), `trust-history-skeleton`,
  `trust-history-empty`; the cells' own in `MishkaAutomationWeb.Trust.Cells`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Trust.{Cells, History}
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "36px minmax(0,1.6fr) minmax(0,1.4fr) 112px"
  @narrow "36px minmax(0,1fr) auto"
  @skeleton ["64%", "52%", "70%", "46%"]

  @badges %{
    raised: "bg-[#e8f5ee] text-[#177a53] ring-[#c6e6d3]",
    dropped: "bg-[#fbeef1] text-[#a23a52] ring-[#f0d5dc]",
    refused: "bg-[#fdf3dc] text-[#8a5a00] ring-[#f2dfb4]"
  }

  @impl true
  def name, do: :trust_history_rows

  @impl true
  def label, do: gettext("Level history")

  @impl true
  def icon, do: "hero-clock"

  @impl true
  def description, do: gettext("One row a level change, the newest first")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(grid: @grid, narrow: @narrow)
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:skeleton, @skeleton)
      |> assign(:q, Helpers.filter_value(state, :q))
      |> assign(:kind, Helpers.filter_value(state, :kind))
      |> assign(
        :kept?,
        Enum.any?([:q, :site, :kind, :by_itself], &Helpers.filter_value(state, &1))
      )
      |> assign(:kinds, Cells.kind_options())
      |> assign(:fixed?, fixed?(state))

    ~H"""
    <div id={@static.id} data-testid="trust-history-table">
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
            placeholder={gettext("A workflow, a reason or a person…")}
            aria-label={gettext("Search the history")}
            phx-debounce="300"
            data-testid="trust-history-search"
            class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[12.5px] font-medium text-[#3a382f] outline-none"
          />
          <span class="pointer-events-none absolute top-2.5 left-[11px] flex text-[#6f6d68]">
            <Components.glyph name="search" size={15} />
          </span>
        </div>
        <select
          name="kind"
          aria-label={gettext("What happened")}
          data-testid="trust-history-kind"
          class="mk-field h-9 cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-semibold text-[#3a382f] outline-none"
        >
          <option value="">{gettext("Everything")}</option>
          <option :for={{label, value} <- @kinds} value={value} selected={@kind == value}>
            {label}
          </option>
        </select>
        <PageFilters.site
          table={%{state: @state, static: @static, myself: @myself}}
          class={PageFilters.beside()}
          testid="trust-history-site"
        />
      </form>

      <div class={Components.card_mode(:frame)}>
        <div :if={@loading?} class="mk-late" data-testid="trust-history-skeleton">
          <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
        </div>

        <div :if={@failed?}>{render_error(assigns)}</div>

        <div
          id={"#{@static.id}-rows"}
          phx-update="stream"
          class={["border-t border-[#f0efea]", @loading? && "mk-stale"]}
          data-testid="trust-history-rows"
        >
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
            grid={if @fixed?, do: @narrow, else: @grid}
            fixed?={@fixed?}
          />
        </div>

        <div
          :if={@empty? and !@failed? and !@loading?}
          class="flex flex-col items-center gap-1.5 px-5 py-[34px] text-center"
          data-testid="trust-history-empty"
        >
          <span class="flex h-11 w-11 items-center justify-center rounded-[13px] bg-[#f2f1ec] text-[#5c5a54]">
            <Components.glyph name={(@kept? && "search") || "clock"} size={20} />
          </span>
          <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {(@kept? && gettext("Nothing in the history matches")) ||
              gettext("No level changed yet")}
          </div>
          <div class="max-w-[440px] text-xs font-medium text-[#6f6d68]">
            {empty_text(@kept?, @fixed?)}
          </div>
          <button
            :if={@q || @kind}
            type="button"
            phx-click="clear_filters"
            phx-target={@myself}
            data-testid="trust-history-clear"
            class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          >
            {gettext("Clear the filter")}
          </button>
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center px-5 pt-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Load more entries")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    entry = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(entry))
      |> assign(
        :badge,
        Map.get(@badges, entry.kind, "bg-[#f2f1ec] text-[#5c5a54] ring-[#e6e4de]")
      )
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(entry))
      |> assign(:history_kind, History.kind_name(entry.kind))

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="trust-history-row"
      data-kind={@record.kind}
      class={[
        "mk-row grid items-start gap-3.5 border-b border-[#f0efea] px-5 py-3",
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span
        class={[
          "flex h-9 w-9 items-center justify-center rounded-full text-[13px] font-extrabold ring-1 max-[640px]:hidden",
          @badge
        ]}
        title={@history_kind}
        aria-hidden="true"
      >
        {@record.level}
        <Components.glyph :if={is_nil(@record.level)} name="sliders" size={15} />
      </span>
      <span class="flex min-w-0 flex-col gap-1">
        {Cells.history_what(@record)}
        <Components.site_label :if={@site} name={@site} testid="trust-history-site" />
      </span>
      <span class={[
        Components.card_mode(:cell),
        @fixed? && "min-[981px]:col-span-2 min-[981px]:col-start-2 min-[981px]:row-start-2"
      ]}>
        <Components.card_label>{gettext("Why, and who")}</Components.card_label>
        {Cells.history_why(@record, @state)}
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("When")}</Components.card_label>
        {Cells.history_when(@record, @state)}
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
        "grid items-center gap-3.5 border-b border-[#f0efea] px-5 py-3",
        Components.card_mode(:row),
        "max-[980px]:bg-white"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class="mk-skel h-9 w-9 rounded-full"></span>
      <span class="mk-skel h-8 rounded-[7px]" style={"width: #{@width}"}></span>
      <span class="mk-skel h-4 rounded-[7px]"></span>
      <span class="mk-skel h-4 w-20 rounded-[7px]"></span>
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
    <div class="mk-late" data-testid="trust-history-skeleton">
      <.skeleton_row :for={width <- @skeleton} grid={@grid} width={width} />
    </div>
    """
  end

  # One workflow's own table, on its Trust tab.
  defp fixed?(state), do: Map.has_key?(state.filter_values, :workflow)

  @doc false
  def empty_text(true, _fixed?),
    do: gettext("Nothing fits what the history is kept to. Try other words or every kind.")

  def empty_text(false, true),
    do: gettext("This workflow's level has not changed since it was made.")

  def empty_text(false, false),
    do:
      gettext(
        "Each raise, drop and refusal is kept here with its reason and who, from the first one on."
      )
end
