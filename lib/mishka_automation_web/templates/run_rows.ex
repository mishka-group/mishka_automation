# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.RunRows do
  @moduledoc """
  The rows of the Runs page (#29), the template of `MishkaAutomation.Run`'s table, drawn as the
  design's board draws them: one row per run with its number, its workflow and project, its state
  with a dot that pulses while it moves, its steps as segments and the line under them, who started
  it, when, how long it took and what it cost. A row opens One run (#57). A run that arrives over realtime
  glows once (lavender, 2.4 s); a master on All sites sees each row's site. A run of a workflow
  that was archived since keeps its row and says "Archived" beside the project (`run-archived`),
  read from the workflow the row loads already; it shows on the next read, since archiving sends
  the Runs table nothing.

  The page's filter row is drawn above the card (the table's `filter_actions` slot, whose `parts`
  are the page's `MishkaAutomationWeb.Run.Table.parts/2`; the slot is handed the table for its
  filters, `MishkaAutomationWeb.PageFilters`, and the State filter's counts for the tiles), the
  card's heading at its top (`before_table`, handed the table too). One workflow's Runs tab draws
  its own head in the `filter_actions` slot, above its rows. After the table's own cells come the cells of other extensions' `:column`
  parts and their `:row_action` buttons.

  While a read that starts the list afresh runs, the rows fade and after 0.2 s five grey rows take
  their place. A first read that fails draws gervaz's error block with "Try again"; a later one
  (Load older runs) leaves the rows and shows the error bar above the footer, whose "Try again"
  reads the older rows again. The footer says how many rows are shown of how many, and holds
  "Load older runs".

  The Cost column shows what the run's calls cost so far (#266, `MishkaAutomationWeb.Run.Costs`),
  a sum the list loads with its rows.

  ## One workflow

  Drawn by One workflow's Runs tab (its parts' `page` is `"automation.workflow.runs"`), it draws only the rows,
  inside the tab's own card, in the columns of that tab: Run, Result, the step it stopped or stands
  at ("ran to the end"), Started by, When, Time and Cost; the tab draws the heading, and the
  footer in the table's `table_footer` slot, which is handed the table's counts
  (`MishkaGervaz.Table.Templates.Shared.table_counts/1`): a run that starts while the tab is open
  comes in at the top and is counted.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomation.Resources.Calculations.StartedByText
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Costs
  alias MishkaAutomationWeb.Run.Table
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.Live.Admin.PageParts
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaCmsCoreWeb.Templates.SiteCell
  alias MishkaGervaz.Table.Templates.Shared

  @own "96px minmax(0,1.7fr) 190px minmax(0,1.3fr) minmax(0,1fr) 96px 96px 64px"
  @one "90px 190px minmax(0,1.3fr) minmax(0,1fr) 100px 76px 70px"
  @skeleton [{"70%", "80%"}, {"84%", "60%"}, {"58%", "72%"}, {"76%", "66%"}, {"64%", "84%"}]
  @filters [:q, :state, :project, :by, :x]
  @one_page MishkaAutomation.Events.workflow_runs_page()

  @impl true
  def name, do: :run_rows

  @impl true
  def label, do: gettext("Runs")

  @impl true
  def icon, do: "hero-bars-3"

  @impl true
  def description, do: gettext("One row per run, newest first")

  @impl true
  def render(assigns) do
    case parts(assigns) do
      %{page: @one_page} -> render_one(assigns)
      _runs_page -> render_all(assigns)
    end
  end

  defp render_one(assigns) do
    parts = parts(assigns)
    state = assigns.state

    assigns =
      assigns
      |> assign(:parts, parts)
      |> assign_new(:table_footer, fn -> [] end)
      |> assign_new(:filter_actions, fn -> [] end)
      |> assign(:grid, grid(@one, parts))
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:skeleton, @skeleton)

    ~H"""
    <div id={@static.id} data-testid="runs-table">
      {render_slot(@filter_actions, %{state: @state, static: @static, myself: @myself})}
      <div class="overflow-x-auto">
        <div class={["min-w-[860px] max-[980px]:px-4 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <div
            class={[
              "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] ps-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
              @parts.row_action == [] && "pe-5",
              Components.card_mode(:head)
            ]}
            style={"grid-template-columns: #{@grid}"}
          >
            <span>{gettext("Run")}</span>
            <span>{gettext("Result")}</span>
            <span>{gettext("Stopped or stands at")}</span>
            <span>{gettext("Started by")}</span>
            <span>{gettext("When")}</span>
            <span class="text-right">{gettext("Time")}</span>
            <span class="text-right">{gettext("Cost")}</span>
            <span :for={part <- @parts.column} data-testid="runs-column-head">
              {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
            </span>
            <span :if={@parts.row_action != []} class={Components.pinned_actions(:header)}></span>
          </div>

          <div :if={@loading?} class="mk-late" data-testid="runs-skeleton">
            <.skeleton_row :for={{a, b} <- @skeleton} grid={@grid} a={a} b={b} />
          </div>

          <div :if={@failed?}>{render_error(assigns)}</div>

          <div
            id={"#{@static.id}-rows"}
            phx-update="stream"
            class={[@loading? && "mk-stale"]}
            data-testid="runs-rows"
          >
            <.one_row
              :for={{id, record} <- @stream}
              id={id}
              record={record}
              state={@state}
              parts={@parts}
              grid={@grid}
            />
          </div>

          <div
            :if={@empty? and !@failed? and !@loading?}
            class="flex flex-col items-center gap-1 px-5 py-8 text-center"
            data-testid="runs-empty"
          >
            <div class="text-sm font-bold text-[#17161a]">{gettext("No run here")}</div>
            <div class="text-xs font-medium text-[#6f6d68]" data-testid="runs-empty-text">
              {gettext("No run of this workflow ended this way yet.")}
            </div>
          </div>
        </div>
      </div>
      {render_slot(@table_footer, Shared.table_counts(@state))}
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:state, :map, required: true)
  attr(:parts, :map, required: true)
  attr(:grid, :string, required: true)

  defp one_row(assigns) do
    assigns =
      assigns
      |> assign(:path, MishkaAutomationWeb.Routes.run_path(assigns.record.id))
      |> assign(:context, assigns.parts.context)

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="run-row"
      data-state={@record.shown_state}
      class={[
        "mk-row relative grid items-center gap-3 border-b border-[#f0efea] ps-5 py-[11px]",
        @parts.row_action == [] && "pe-5",
        Components.card_mode(:row),
        "max-[980px]:bg-white"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Run")}</Components.card_label>
        <.link
          navigate={@path}
          class={[
            "block text-[11px] font-semibold text-[#17161a] no-underline after:absolute after:inset-0 after:content-['']",
            Components.mono_font()
          ]}
          data-testid="run-number"
        >
          {Words.number(@record)}
        </.link>
        <Components.chip :if={@record.mode == :memory} class="mt-1" testid="run-memory">
          {gettext("memory")}
        </Components.chip>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Result")}</Components.card_label>
        <Components.run_pill
          state={@record.shown_state}
          sandbox={@record.sandbox}
          asked={@record.asked}
        />
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Stopped or stands at")}</Components.card_label>
        <span
          class="block max-w-full truncate text-xs font-medium text-[#6f6d68]"
          data-testid="run-stands-at"
        >
          {stands_at(@record)}
        </span>
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Started by")}</Components.card_label>
        <span
          class="block max-w-full truncate text-xs font-medium text-[#6f6d68]"
          data-testid="run-started-by"
        >
          {started_by(@record, @state.current_user.id)}
        </span>
      </span>
      <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("When")}</Components.card_label>
        {ago(@record.inserted_at)}
      </span>
      <span class={[
        "text-right text-[11px] whitespace-nowrap text-[#5c5a54]",
        Components.mono_font(),
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("Time")}</Components.card_label>
        {time(@record)}
      </span>
      <span
        class={[
          "text-right text-[11px] text-[#5c5a54]",
          Components.mono_font(),
          Components.card_mode(:cell)
        ]}
        title={Costs.title(@record)}
        data-testid="run-cost"
      >
        <Components.card_label>{gettext("Cost")}</Components.card_label>
        {Costs.text(@record)}
      </span>
      <span
        :for={part <- @parts.column}
        class={["relative z-[1] min-w-0", Components.card_mode(:cell)]}
        data-testid="run-column"
      >
        <Components.card_label>
          {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
        </Components.card_label>
        <PageParts.part part={part} id={"#{@id}-#{part.key}"} record={@record} context={@context} />
      </span>
      <span
        :if={@parts.row_action != []}
        class={[Components.pinned_actions(:tight), "gap-1.5"]}
        data-role="run-row-actions"
      >
        <button
          :for={part <- @parts.row_action}
          type="button"
          phx-click="runs_row_action"
          phx-value-key={part.key}
          phx-value-id={@record.id}
          title={Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          data-testid="run-row-action"
          class="mk-b2 inline-flex h-[30px] items-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-2.5 text-[11.5px] font-bold text-[#3a382f]"
        >
          {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
        </button>
      </span>
    </div>
    """
  end

  @doc ~s(Where a run stopped or stands, for One workflow's Runs tab: the step in quotes, or "ran to the end".)
  @spec stands_at(map()) :: String.t()
  def stands_at(%{ended_on: outcome, current_step_name: step})
      when is_binary(outcome) and is_binary(step),
      do: "\"#{step}\""

  def stands_at(%{shown_state: state}) when state in [:ok, :asked, :warned, :sandbox],
    do: gettext("ran to the end")

  def stands_at(%{current_step_name: step}) when is_binary(step), do: "\"#{step}\""
  def stands_at(_run), do: ""

  defp render_all(assigns) do
    parts = parts(assigns)
    state = assigns.state

    assigns =
      assigns
      |> assign_new(:before_table, fn -> [] end)
      |> assign_new(:filter_actions, fn -> [] end)
      |> assign(:parts, parts)
      |> assign(:grid, grid(@own, parts))
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:more_failed?, state.loading == :error and state.has_initial_data?)
      |> assign(:skeleton, @skeleton)
      |> assign(:counts, Shared.table_counts(state))
      |> assign(:q, Helpers.filter_value(state, :q))
      |> assign(:filtered?, Enum.any?(@filters, &Helpers.filter_value(state, &1)))

    ~H"""
    <div id={@static.id} class="flex flex-col gap-4" data-testid="runs-table">
      {render_slot(@filter_actions, %{state: @state, static: @static, myself: @myself})}

      <section class={[
        "overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
        Components.card_mode(:sheet)
      ]}>
        <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3 max-[980px]:px-0">
          <div>
            <h2
              class={[
                "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]",
                Components.space_font()
              ]}
              data-testid="runs-title"
            >
              {title(@filtered?, @counts)}
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]" data-testid="runs-sub">
              {render_slot(@before_table, %{state: @state, static: @static, myself: @myself})}
            </div>
          </div>
          <button
            :if={@filtered?}
            type="button"
            phx-click="clear"
            data-testid="runs-clear"
            class="cursor-pointer border-0 bg-transparent px-1 text-xs font-extrabold text-[#4f4bcc]"
          >
            {gettext("Clear the filters")}
          </button>
        </div>
        <div class="overflow-x-auto">
          <div class={["min-w-[1000px]", Components.card_mode(:frame)]}>
            <div
              class={[
                "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] ps-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
                @parts.row_action == [] && "pe-5",
                Components.card_mode(:head)
              ]}
              style={"grid-template-columns: #{@grid}"}
            >
              <span>{gettext("Run")}</span>
              <span>{gettext("Workflow")}</span>
              <span>{gettext("State")}</span>
              <span>{gettext("Progress")}</span>
              <span>{gettext("Started by")}</span>
              <span>{gettext("Started")}</span>
              <span class="text-right">{gettext("Time")}</span>
              <span class="text-right">{gettext("Cost")}</span>
              <span :for={part <- @parts.column} data-testid="runs-column-head">
                {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
              </span>
              <span :if={@parts.row_action != []} class={Components.pinned_actions(:header)}></span>
            </div>

            <div :if={@loading?} class="mk-late" data-testid="runs-skeleton">
              <.skeleton_row :for={{a, b} <- @skeleton} grid={@grid} a={a} b={b} />
            </div>

            <div :if={@failed?}>{render_error(assigns)}</div>

            <div
              id={"#{@static.id}-rows"}
              phx-update="stream"
              class={[@loading? && "mk-stale"]}
              data-testid="runs-rows"
            >
              <.render_item
                :for={{id, record} <- @stream}
                id={id}
                record={record}
                static={@static}
                state={@state}
                parts={@parts}
                grid={@grid}
              />
            </div>

            <div
              :if={@empty? and !@failed? and !@loading?}
              class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
              data-testid="runs-empty"
            >
              <span class="flex h-11 w-11 items-center justify-center rounded-[13px] bg-[#f2f1ec] text-[#5c5a54]">
                <Components.glyph name="search" size={20} />
              </span>
              <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("No run matches")}
              </div>
              <div
                class="max-w-[420px] text-xs font-medium text-[#6f6d68]"
                data-testid="runs-empty-text"
              >
                {empty_text(@q)}
              </div>
              <button
                type="button"
                phx-click="clear"
                data-testid="runs-empty-clear"
                class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
              >
                {gettext("Clear the filters")}
              </button>
            </div>
          </div>
        </div>

        <div
          :if={@more_failed?}
          role="alert"
          class="mk-in mx-5 mt-3 max-[980px]:mx-0 flex flex-wrap items-center gap-3 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-2.5"
          data-testid="runs-more-error"
        >
          <span class="h-2 w-2 rounded-full bg-[#c8546d]"></span>
          <span class="flex-auto text-[12.5px] font-semibold text-[#a23a52]">
            {gettext(
              "Older runs could not be loaded: the server took too long. What you see is still correct."
            )}
          </span>
          <button
            type="button"
            phx-click="load_more"
            phx-target={@myself}
            data-testid="runs-more-retry"
            class="mk-b2 inline-flex h-[30px] cursor-pointer items-center rounded-[10px] border border-[#f0d5dc] bg-white px-[13px] text-xs font-bold text-[#a23a52]"
          >
            {gettext("Try again")}
          </button>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3 max-[980px]:px-0">
          <span class="text-xs font-medium text-[#6f6d68]" data-testid="runs-foot">
            {foot(@counts, @state)}
          </span>
          <Shared.render_load_more
            :if={!@more_failed?}
            static={@static}
            state={@state}
            myself={@myself}
            label={gettext("Load older runs")}
            class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
          />
        </div>
      </section>

      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    record = assigns.record
    shown = record.shown_state

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(record))
      |> assign(:path, MishkaAutomationWeb.Routes.run_path(record.id))
      |> assign(:shown, shown)
      |> assign(
        :segments,
        Components.run_segments(Map.take(record, [:steps_total, :steps_done, :shown_state]))
      )
      |> assign(:line, Words.progress(record))
      |> assign(:workflow, record.workflow)
      |> assign(:context, assigns.parts.context)

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="run-row"
      data-state={@shown}
      class={[
        "mk-row relative grid items-center gap-3 border-b border-[#f0efea] ps-5 py-[11px]",
        @parts.row_action == [] && "pe-5",
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Run")}</Components.card_label>
        <.link
          navigate={@path}
          class={[
            "block text-[11px] font-semibold text-[#17161a] no-underline after:absolute after:inset-0 after:content-['']",
            Components.mono_font()
          ]}
          data-testid="run-number"
        >
          {Words.number(@record)}
        </.link>
        <Components.chip :if={@record.mode == :memory} class="mt-1" testid="run-memory">
          {gettext("memory")}
        </Components.chip>
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Workflow")}</Components.card_label>
        <span
          class="block max-w-full truncate text-[13px] font-bold text-[#17161a]"
          data-testid="run-workflow"
        >
          {@workflow && @workflow.name}
        </span>
        <span class="block truncate text-[11px] font-medium text-[#6f6d68]">
          <Components.site_label
            :if={SiteCell.shown?(@state)}
            name={SiteCell.name(@record)}
            testid="run-site"
            class="mr-1.5"
          />
          <Components.chip
            :if={@workflow && @workflow.state == :archived}
            class="mr-1.5"
            testid="run-archived"
          >
            {gettext("Archived")}
          </Components.chip>
          {@workflow && @workflow.project && @workflow.project.name}
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("State")}</Components.card_label>
        <Components.run_pill
          state={@record.shown_state}
          sandbox={@record.sandbox}
          asked={@record.asked}
        />
      </span>
      <span class={["min-w-0", Components.card_mode(:cell), Components.card_mode(:wide)]}>
        <Components.card_label>{gettext("Progress")}</Components.card_label>
        <Components.step_bar steps={@segments} />
        <span
          class={[
            "mt-1 block text-[11px] leading-[1.35] font-semibold break-words",
            line_class(@shown)
          ]}
          data-testid="run-progress-line"
        >
          {@line}
        </span>
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Started by")}</Components.card_label>
        <span
          class="block max-w-full truncate text-xs font-medium text-[#6f6d68]"
          data-testid="run-started-by"
        >
          {started_by(@record, @state.current_user.id)}
        </span>
      </span>
      <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Started")}</Components.card_label>
        {ago(@record.inserted_at)}
      </span>
      <span class={[
        "text-right text-[11px] whitespace-nowrap text-[#5c5a54]",
        Components.mono_font(),
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("Time")}</Components.card_label>
        {time(@record)}
      </span>
      <span
        class={[
          "text-right text-[11px] text-[#5c5a54]",
          Components.mono_font(),
          Components.card_mode(:cell)
        ]}
        title={Costs.title(@record)}
        data-testid="run-cost"
      >
        <Components.card_label>{gettext("Cost")}</Components.card_label>
        {Costs.text(@record)}
      </span>
      <span
        :for={part <- @parts.column}
        class={["relative z-[1] min-w-0", Components.card_mode(:cell)]}
        data-testid="run-column"
      >
        <Components.card_label>
          {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
        </Components.card_label>
        <PageParts.part part={part} id={"#{@id}-#{part.key}"} record={@record} context={@context} />
      </span>
      <span
        :if={@parts.row_action != []}
        class={[Components.pinned_actions(:tight), "gap-1.5"]}
        data-role="run-row-actions"
      >
        <button
          :for={part <- @parts.row_action}
          type="button"
          phx-click="runs_row_action"
          phx-value-key={part.key}
          phx-value-id={@record.id}
          title={Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          data-testid="run-row-action"
          class="mk-b2 inline-flex h-[30px] items-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-2.5 text-[11.5px] font-bold text-[#3a382f]"
        >
          {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
        </button>
      </span>
    </div>
    """
  end

  attr(:grid, :string, required: true)
  attr(:a, :string, required: true)
  attr(:b, :string, required: true)

  defp skeleton_row(assigns) do
    ~H"""
    <div
      class={[
        "grid items-center gap-3 border-b border-[#f0efea] px-5 py-[13px]",
        Components.card_mode(:row),
        "max-[980px]:bg-white"
      ]}
      style={"grid-template-columns: #{@grid}"}
    >
      <span class="mk-skel h-3.5 rounded-[7px]"></span>
      <span class="mk-skel h-7 rounded-[7px]" style={"width: #{@a}"}></span>
      <span class="mk-skel h-[22px] rounded-[20px]"></span>
      <span class="mk-skel h-2 rounded-[7px]"></span>
      <span class="mk-skel h-3.5 rounded-[7px]" style={"width: #{@b}"}></span>
      <span class="mk-skel h-3.5 rounded-[7px]"></span>
      <span class="mk-skel h-3.5 rounded-[7px]"></span>
      <span class="mk-skel h-3.5 rounded-[7px]"></span>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    assigns =
      assigns
      |> assign(:grid, @own)
      |> assign(:skeleton, @skeleton)

    ~H"""
    <section
      class="mk-late overflow-hidden rounded-2xl border border-[#ecebe6] bg-white"
      data-testid="runs-skeleton"
    >
      <.skeleton_row :for={{a, b} <- @skeleton} grid={@grid} a={a} b={b} />
    </section>
    """
  end

  defp parts(%{filter_actions: [%{parts: %{} = parts} | _]}), do: parts
  defp parts(_assigns), do: Table.none()

  defp grid(own, parts) do
    extra = Enum.map(parts.column, fn _part -> " minmax(0,1fr)" end)
    actions = if parts.row_action == [], do: [], else: [" auto"]
    IO.iodata_to_binary([own, extra, actions])
  end

  @doc false
  def empty_text(nil),
    do: gettext("No run has this mix of state, project and starter in this time range.")

  def empty_text(q),
    do:
      gettext(
        "Nothing fits \"{$search}\". Try a workflow name, or a run number such as 48214.",
        search: q
      )

  defp title(false, _counts), do: gettext("All runs")

  defp title(true, %{total: total, shown: shown}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} run matches}}\n* {{{$count} runs match}}",
        count: total || shown
      )

  defp foot(%{shown: shown, total: total}, state) do
    total = total || shown

    case Enum.any?(@filters, &Helpers.filter_value(state, &1)) do
      true ->
        gettext("Showing the newest {$shown} of {$total} that match.", shown: shown, total: total)

      false ->
        foot_in_range(Helpers.filter_value(state, :range), shown, total)
    end <> " " <> kept(state)
  end

  # The site's "Keep the journal for" (an ETS read, no query); a master on All sites reads the value
  # set for every site.
  defp kept(state) do
    days = state.current_user |> Map.get(:site_id) |> SiteLimits.journal_days()

    gettext(
      ".input {$count :number}\n.match $count\none {{Run records are kept for 1 day.}}\n* {{Run records are kept for {$count} days.}}",
      count: days
    )
  end

  defp foot_in_range("week", shown, total),
    do:
      gettext("Showing the newest {$shown} of {$total} in the last 7 days.",
        shown: shown,
        total: total
      )

  defp foot_in_range("month", shown, total),
    do:
      gettext("Showing the newest {$shown} of {$total} in the last 30 days.",
        shown: shown,
        total: total
      )

  defp foot_in_range(_today, shown, total),
    do: gettext("Showing the newest {$shown} of {$total} today.", shown: shown, total: total)

  defp line_class(:fail), do: "text-[#a23a52]"
  defp line_class(state) when state in [:wait, :budget, :needs], do: "text-[#a5691a]"
  defp line_class(state) when state in [:run, :timer], do: "text-[#4f4bcc]"
  defp line_class(_ended), do: "text-[#6f6d68]"

  @doc false
  def ago(%DateTime{} = at, now \\ DateTime.utc_now()) do
    case DateTime.diff(now, at) do
      seconds when seconds < 60 ->
        gettext("now")

      seconds when seconds < 3600 ->
        gettext("{$count} min ago", count: div(seconds, 60))

      seconds when seconds < 86_400 ->
        gettext("{$count} h ago", count: div(seconds, 3600))

      seconds ->
        gettext(
          ".input {$count :number}\n.match $count\none {{1 day ago}}\n* {{{$count} days ago}}",
          count: div(seconds, 86_400)
        )
    end
  end

  @doc false
  def started_by(%{started_by_text: text}, _me) when is_binary(text), do: text
  def started_by(record, me), do: StartedByText.text(record, me)

  @doc false
  def time(%{shown_state: :run}), do: gettext("running")

  def time(%{shown_state: state, updated_at: %DateTime{} = since})
      when state in [:wait, :budget, :needs, :timer],
      do:
        gettext("waits {$time}",
          time:
            MishkaAutomationWeb.Decisions.Parts.waited(DateTime.diff(DateTime.utc_now(), since))
        )

  def time(run), do: Words.duration(run)
end
