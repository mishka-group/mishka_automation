# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowLanes do
  @moduledoc """
  The Lanes of the Workflows page (#28), the default template of `MishkaAutomation.Workflow`'s
  table, drawn as the design's board draws them: a lane row of two lines per workflow (its owner,
  name, project, how it starts, its steps), its level, its state with a dot that pulses while it
  moves, its newest run as step segments and a line, its last 20 results, the share that finished
  well, what a run costs and four square actions. A ticked row is tinted, a new one glows once, and the pages are
  under the rows. In the table's archived view it draws the Archived view instead: who archived each
  workflow, when and why, Restore and Delete. Delete is greyed, with why on hover and for a screen
  reader, while the reader may not delete it yet
  (`MishkaAutomation.Resources.Validations.MayDelete.check/2`, from the row's loaded `run_count`
  and its site's wait, an ETS read: no query per row); a master may delete an archived one at once.

  Above the rows it draws the page's filter row (the table's `filter_actions` slot, handed the
  table for its filters, `MishkaAutomationWeb.PageFilters`), the view row
  and the selection bar (`MishkaAutomationWeb.Templates.WorkflowChrome`). While a read runs the
  rows stay; after 0.2 s six grey rows take their place. A read that fails draws the error block
  with "Try again".

  The Cost column shows `WorkflowParts.cost/1`, the average of its last 20 finished runs.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :select, :bulk_actions, :paginate]
  end

  alias MishkaAutomation.Resources.Validations.MayDelete
  alias MishkaAutomationWeb.{Components, Pickers}
  alias MishkaAutomationWeb.Templates.WorkflowChrome, as: Chrome
  alias MishkaAutomationWeb.Templates.WorkflowParts, as: Parts
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaCmsCoreWeb.Templates.SiteCell
  alias MishkaGervaz.Table.Templates.Shared

  # The nine columns of the board, while the card is 1040px wide or more. Below that the Cost and
  # the Last 20 runs go (a phone's cards still show both), and below 760px the Level goes too, so
  # the name and the latest run keep the room the board gives them and the table never scrolls
  # sideways at the widths of a laptop. The card is its own container: the sidebar and the window
  # decide its width, not the screen.
  @grid "grid-cols-[22px_minmax(0,1.5fr)_62px_132px_minmax(0,1fr)_122px_52px_58px_154px] " <>
          "@max-[1039px]:grid-cols-[22px_minmax(0,1.5fr)_62px_132px_minmax(0,1fr)_52px_154px] " <>
          "@max-[759px]:grid-cols-[22px_minmax(0,1.5fr)_132px_minmax(0,1fr)_52px_154px]"
  @narrow_hidden "min-[981px]:@max-[1039px]:hidden"
  @tight_hidden "min-[981px]:@max-[759px]:hidden"
  @archived_grid "grid-cols-[minmax(0,2fr)_minmax(0,1fr)_minmax(0,1.4fr)_200px]"
  @skeleton [
    {"78%", "70%"},
    {"62%", "88%"},
    {"84%", "60%"},
    {"58%", "76%"},
    {"72%", "66%"},
    {"66%", "82%"}
  ]

  @impl true
  def name, do: :workflow_lanes

  @impl true
  def label, do: gettext("Lanes")

  @impl true
  def icon, do: "hero-bars-3"

  @impl true
  def description, do: gettext("One lane of two lines per workflow")

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign_new(:filter_actions, fn -> [] end)
      |> assign(:grid, @grid)
      |> assign(:narrow_hidden, @narrow_hidden)
      |> assign(:tight_hidden, @tight_hidden)
      |> assign(:archived_grid, @archived_grid)
      |> assign(:archived?, Chrome.archived?(assigns.state))
      |> assign(:loading?, assigns.state.loading == :loading)
      |> assign(:skeleton, @skeleton)
      |> assign(:q, Chrome.filter(assigns.state, :q))
      |> assign(:past_last, past_last(assigns.state))

    ~H"""
    <div id={@static.id} class="flex flex-col gap-4" data-testid="workflows-lanes">
      {render_slot(@filter_actions, %{state: @state, static: @static, myself: @myself})}
      <Chrome.view_row state={@state} static={@static} myself={@myself} view={:lanes} />
      <Chrome.selection_bar :if={!@archived?} state={@state} static={@static} myself={@myself} />

      <section
        :if={!@archived?}
        class={[
          "@container overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
          Components.card_mode(:sheet)
        ]}
      >
        <div class="overflow-x-auto">
          <div class={["min-w-[560px]", Components.card_mode(:frame)]}>
            <div class={[
              "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] ps-5 pe-0 py-2.5 text-xs font-semibold text-[#5c5a54]",
              @grid,
              Components.card_mode(:head)
            ]}>
              <button
                type="button"
                phx-click="toggle_select_page"
                phx-target={@myself}
                aria-label={gettext("Select every row on this page")}
                data-testid="workflows-tick-page"
                class={[
                  "box-border h-4 w-4 cursor-pointer rounded-[5px] border-[1.5px] p-0",
                  Chrome.page_ticked?(@state) && "border-[#5b57d6] bg-[#5b57d6]",
                  !Chrome.page_ticked?(@state) && "border-[#cfcdc6] bg-white"
                ]}
              ></button>
              <span>{gettext("Workflow")}</span>
              <span class={@tight_hidden}>{gettext("Level")}</span>
              <span>{gettext("State")}</span>
              <span>{gettext("Latest run")}</span>
              <span class={@narrow_hidden}>{gettext("Last 20 runs")}</span>
              <span class="text-right">{gettext("Well")}</span>
              <span class={["text-right", @narrow_hidden]}>{gettext("Cost")}</span>
              <span class={Components.pinned_actions(:header)}>{gettext("Actions")}</span>
            </div>

            <div :if={@loading?} class="mk-late" data-testid="workflows-skeleton">
              <.skeleton_row :for={{a, b} <- @skeleton} grid={@grid} a={a} b={b} />
            </div>

            <div :if={@failed?}>{render_error(assigns)}</div>

            <div
              id={"#{@static.id}-rows"}
              phx-update="stream"
              class={[@loading? && "mk-stale"]}
              data-testid="workflows-rows"
            >
              <.render_item
                :for={{id, record} <- @stream}
                id={id}
                record={record}
                static={@static}
                state={@state}
                myself={@myself}
                grid={@grid}
              />
            </div>

            <div
              :if={@empty? and !@failed? and @past_last != nil}
              class="flex flex-col items-center gap-2 px-6 py-12 text-center"
              data-testid="workflows-past-last"
            >
              <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("This page is empty")}
              </div>
              <div class="max-w-[420px] text-xs font-medium text-[#6f6d68]">
                {gettext("The list ends at page {$last}.", last: @past_last)}
              </div>
              <button
                type="button"
                phx-click="page"
                phx-value-page={@past_last}
                class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
              >
                {gettext("Go to the last page")}
              </button>
            </div>

            <div
              :if={@empty? and !@failed? and @past_last == nil}
              class="flex flex-col items-center gap-2 px-6 py-12 text-center"
              data-testid="workflows-empty"
            >
              <span class="flex h-11 w-11 items-center justify-center rounded-[13px] bg-[#f2f1ec] text-[#5c5a54]">
                <Components.glyph name="search" size={20} />
              </span>
              <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("No workflow matches")}
              </div>
              <div class="max-w-[420px] text-xs font-medium text-[#6f6d68]">
                {empty_text(@q)}
              </div>
              <button
                type="button"
                phx-click="clear"
                class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
              >
                {gettext("Clear the filters")}
              </button>
            </div>
          </div>
        </div>
        <Chrome.pages state={@state} static={@static} />
      </section>

      <section
        :if={@archived?}
        class={[
          "mk-in overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
          Components.card_mode(:sheet)
        ]}
        data-testid="workflows-archived"
      >
        <div class="px-5 pt-4 pb-3 max-[980px]:px-0">
          <h2 class={[
            "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]",
            Components.space_font()
          ]}>
            {gettext("Archived")}
          </h2>
          <div class="mt-[3px] text-xs font-medium text-[#6f6d68]" data-testid="archived-sub">
            {archived_sub(@state.current_user)}
          </div>
        </div>
        <div class={[
          "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          @archived_grid,
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Workflow")}</span>
          <span>{gettext("Archived")}</span>
          <span>{gettext("Why")}</span>
          <span class="text-right">{gettext("Actions")}</span>
        </div>
        <div :if={@failed?}>{render_error(assigns)}</div>
        <div id={"#{@static.id}-archived"} phx-update="stream" class={[@loading? && "mk-stale"]}>
          <.archived_row
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            state={@state}
            grid={@archived_grid}
          />
        </div>
        <div
          :if={@empty? and !@failed?}
          class="flex flex-col items-center gap-1 px-6 py-12 text-center"
        >
          <div class="text-sm font-bold text-[#17161a]">{gettext("Nothing is archived")}</div>
          <div class="text-xs font-medium text-[#6f6d68]">
            {gettext("Archive a workflow from its row or from its page.")}
          </div>
        </div>
        <Chrome.pages :if={(@state.total_pages || 1) > 1} state={@state} static={@static} />
      </section>

      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  # The last page of a list whose address asks for a later one; nil on a page it has.
  defp past_last(%{page: page, total_pages: last})
       when is_integer(page) and is_integer(last) and last > 0 and page > last,
       do: last

  defp past_last(_state), do: nil

  defp empty_text(nil),
    do: gettext("No workflow has this mix of project, owner, level, trigger and state.")

  defp empty_text(q),
    do:
      gettext(
        "Nothing fits \"{$word}\" with these filters. Try fewer words or clear the filters.",
        word: q
      )

  @impl true
  def render_item(assigns) do
    record = assigns.record
    state = assigns.state
    owner = Parts.owner_name(record)
    checked? = Shared.record_checked?(state, record.id)
    ran? = not is_nil(record.latest_run)

    assigns =
      assigns
      |> assign(:checked?, checked?)
      |> assign(:new?, TableTemplate.just_arrived?(record))
      |> assign(:owner, owner)
      |> assign(:time, Parts.time(record, state))
      |> assign(:about, Parts.where(record) <> " · " <> Parts.owner_short(record))
      |> assign(:entry, Parts.state(record))
      |> assign(:moving?, Parts.moving?(record))
      |> assign(:path, "/admin/dashboard/automation/workflows/#{record.id}")
      |> assign(:run_path, ran? && "/admin/dashboard/automation/runs/#{record.latest_run.id}")
      |> assign(:ran?, ran?)
      |> assign(:narrow_hidden, @narrow_hidden)
      |> assign(:tight_hidden, @tight_hidden)
      |> assign(:row_actions, assigns.static.row_actions)

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="workflow-row"
      data-state={@record.shown_state}
      title={@record.state == :paused && @record.paused_reason}
      class={[
        "mk-row relative grid items-center gap-3 border-b border-[#f0efea] ps-5 pe-0 py-[13px]",
        @grid,
        Components.card_mode(:row),
        @checked? && "bg-[#faf9ff]",
        !@checked? && "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
    >
      <button
        type="button"
        phx-click="toggle_select"
        phx-value-id={@record.id}
        phx-target={@myself}
        aria-pressed={to_string(@checked?)}
        aria-label={gettext("Select this workflow")}
        data-testid="workflow-tick"
        class={[
          "box-border flex h-4 w-4 cursor-pointer items-center justify-center rounded-[5px] border-[1.5px] p-0 text-white",
          Components.card_mode(:tick),
          @checked? && "border-[#5b57d6] bg-[#5b57d6]",
          !@checked? && "border-[#cfcdc6] bg-white"
        ]}
      >
        <Components.glyph :if={@checked?} name="check" size={10} stroke="3.2" />
      </button>

      <span class={["min-w-0", Components.card_mode(:cell), Components.card_mode(:wide)]}>
        <Components.card_label>{gettext("Workflow")}</Components.card_label>
        <span class="flex w-full min-w-0 items-center gap-[9px]">
          <span
            title={gettext("Owner: {$name}", name: @owner)}
            class={[
              "inline-flex h-6 w-6 flex-none items-center justify-center rounded-full text-[9.5px] font-extrabold",
              Parts.avatar_class(@owner)
            ]}
          >
            {MishkaAutomation.People.initials(@owner)}
          </span>
          <span class="min-w-0 flex-1">
            <.link
              navigate={@path}
              class="block truncate text-[13.5px] font-bold text-[#17161a] no-underline after:absolute after:inset-0 after:content-['']"
              data-testid="workflow-name"
            >
              {@record.name}
            </.link>
            <span class="mt-0.5 flex flex-wrap items-center gap-x-1.5 gap-y-1 whitespace-nowrap text-[11.5px] font-medium text-[#6f6d68]">
              <span class="max-w-full truncate rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-[7px] py-px text-[10.5px] font-semibold text-[#3a382f]">
                {@record.project && Pickers.project_name(@record.project)}
              </span>
              <Components.site_label
                :if={SiteCell.shown?(@state)}
                name={SiteCell.name(@record)}
                testid="workflow-site"
              />
              <span class="min-w-0 flex-[1_1_200px] truncate">
                <span data-testid="workflow-time">{@time}</span> · {@about}
              </span>
            </span>
            <span
              :if={Parts.unpublished?(@record)}
              class={[
                "mt-1 inline-flex max-w-full items-center truncate rounded-[7px] border px-[7px] py-px text-[10.5px] font-semibold",
                Parts.unpublished_class()
              ]}
              data-testid="workflow-unpublished"
            >
              {Parts.unpublished_words()}
            </span>
          </span>
        </span>
      </span>

      <span class={[Components.card_mode(:cell), @tight_hidden]}>
        <Components.card_label>{gettext("Level")}</Components.card_label>
        <.link
          navigate={@path <> "?tab=trust"}
          title={gettext("Open its level and its runs")}
          class="relative z-[1] text-inherit no-underline"
        >
          <Chrome.level level={@record.level} />
        </.link>
      </span>

      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("State")}</Components.card_label>
        <span
          class={[
            "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
            @entry.bg,
            @entry.fg
          ]}
          data-testid="workflow-state"
        >
          <span class={["h-1.5 w-1.5 rounded-full", @entry.dot, @moving? && @entry.pulse]}></span>
          {@entry.label}
        </span>
      </span>

      <span class={["min-w-0", Components.card_mode(:cell), Components.card_mode(:wide)]}>
        <Components.card_label>{gettext("Latest run")}</Components.card_label>
        <.link
          navigate={if @ran?, do: @run_path, else: @path}
          title={
            if @ran?,
              do: gettext("Open its latest run"),
              else: gettext("It has never run. Open the workflow")
          }
          class="relative z-[1] block min-w-0 text-inherit no-underline"
          data-testid="workflow-latest"
        >
          <Chrome.segments segments={Parts.segments(@record)} />
          <span class={[
            "mt-[5px] block truncate text-[11px] font-semibold",
            Parts.line_class(@record)
          ]}>
            {Parts.latest_line(@record, @state.current_user)}
          </span>
          <.waiting_line line={Parts.waiting_line(@record)} />
        </.link>
      </span>

      <span class={["min-w-0", Components.card_mode(:cell), @narrow_hidden]}>
        <Components.card_label>{gettext("Last 20 runs")}</Components.card_label>
        <Chrome.history history={Parts.history(@record)} />
      </span>

      <span class={[
        "text-right text-[13.5px] font-semibold tracking-[-0.02em]",
        Components.space_font(),
        Components.card_mode(:cell),
        (@record.shown_state == :failing && "text-[#a23a52]") || "text-[#17161a]"
      ]}>
        <Components.card_label>{gettext("Well")}</Components.card_label>
        {Parts.well(@record)}
      </span>

      <span
        class={[
          Components.mono_font(),
          "text-right text-[11px] text-[#5c5a54]",
          Components.card_mode(:cell),
          @narrow_hidden
        ]}
        title={Parts.cost_title(@record)}
        data-testid="workflow-cost"
      >
        <Components.card_label>{gettext("Cost")}</Components.card_label>
        {Parts.cost(@record)}
      </span>

      <span class={Components.pinned_actions(:row)} data-role="workflow-row-actions">
        {Shared.render_row_actions(assigns)}
      </span>
    </div>
    """
  end

  @doc "The line of a workflow whose triggers' starts wait or are turned away, under its latest run."
  @spec waiting_line(map()) :: Phoenix.LiveView.Rendered.t()
  def waiting_line(assigns) do
    ~H"""
    <span
      :if={@line}
      title={@line}
      class="mt-[3px] block truncate text-[11px] font-semibold text-[#8a6414]"
      data-testid="workflow-waiting"
    >
      {@line}
    </span>
    """
  end

  # The site's wait (an ETS read, no query); a master on All sites reads the value set for every site.
  defp archived_sub(actor) do
    lead =
      gettext("An archived workflow starts nothing and keeps its runs. Restore it at any time.")

    days = actor |> Map.get(:site_id) |> MayDelete.days()

    rest =
      case MayDelete.skips_wait?(actor) do
        true ->
          gettext(
            ".input {$count :number}\n.match $count\none {{One with runs can be deleted 1 day later; you can delete it at once, with its runs.}}\n* {{One with runs can be deleted {$count} days later; you can delete it at once, with its runs.}}",
            count: days
          )

        false ->
          gettext(
            ".input {$count :number}\n.match $count\none {{One with runs can be deleted 1 day later; one that never ran, at once.}}\n* {{One with runs can be deleted {$count} days later; one that never ran, at once.}}",
            count: days
          )
      end

    lead <> " " <> rest
  end

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:state, :map, required: true)
  attr(:grid, :string, required: true)

  defp archived_row(assigns) do
    record = assigns.record
    who = Parts.archived_by(record, assigns.state.current_user)

    assigns =
      assigns
      |> assign(
        :archived_line,
        gettext("{$when} by {$who}", when: Parts.ago(record.archived_at), who: who)
      )
      |> assign(
        :sub,
        ((record.project && record.project.name) || "") <>
          " · " <>
          Parts.time(record, assigns.state) <>
          " · " <> MishkaAutomationWeb.Design.trigger_text(record.trigger)
      )
      |> assign(:not_yet, not_yet(MayDelete.check(record, assigns.state.current_user)))

    ~H"""
    <div
      id={@id}
      class={[
        "mk-row grid items-center gap-3 border-b border-[#f0efea] px-5 py-[13px]",
        @grid,
        Components.card_mode(:row),
        "max-[980px]:bg-white"
      ]}
      data-testid="archived-row"
    >
      <span class={[Components.card_mode(:cell), Components.card_mode(:wide)]}>
        <Components.card_label>{gettext("Workflow")}</Components.card_label>
        <.link
          navigate={"/admin/dashboard/automation/workflows/" <> @record.id}
          class="block text-[13.5px] font-bold text-[#17161a] no-underline hover:underline"
          data-testid="archived-name"
        >
          {@record.name}
        </.link>
        <span class="block text-[11.5px] font-medium text-[#6f6d68]">{@sub}</span>
      </span>
      <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Archived")}</Components.card_label>
        {@archived_line}
      </span>
      <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Why")}</Components.card_label>
        {@record.archived_reason}
      </span>
      <span class="flex justify-end gap-2 min-[641px]:max-[980px]:col-span-full">
        <button
          type="button"
          phx-click="restore"
          phx-value-id={@record.id}
          data-testid="workflow-restore"
          class="mk-b2 inline-flex h-8 cursor-pointer items-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        >
          <Components.glyph name="undo" size={13} />
          {gettext("Restore")}
        </button>
        <button
          type="button"
          phx-click="delete"
          phx-value-id={@record.id}
          title={@not_yet}
          aria-disabled={@not_yet && "true"}
          data-testid="workflow-delete"
          data-may={if @not_yet, do: "later", else: "now"}
          class={[
            "mk-b2 inline-flex h-8 items-center gap-[7px] rounded-[10px] border px-[13px] text-xs font-bold",
            @not_yet && "cursor-not-allowed border-[#ecebe6] bg-[#faf9f6] text-[#a3a09a]",
            !@not_yet && "cursor-pointer border-[#f0dcd8] bg-white text-[#b3445c]"
          ]}
        >
          <Components.glyph name="trash" size={13} />
          {gettext("Delete")}
          <span :if={@not_yet} class="sr-only">{@not_yet}</span>
        </button>
      </span>
    </div>
    """
  end

  defp not_yet(:ok), do: nil
  defp not_yet({:error, error}), do: error[:message]

  attr(:grid, :string, required: true)
  attr(:a, :string, required: true)
  attr(:b, :string, required: true)

  defp skeleton_row(assigns) do
    assigns =
      assigns |> assign(:narrow_hidden, @narrow_hidden) |> assign(:tight_hidden, @tight_hidden)

    ~H"""
    <div class={[
      "grid items-center gap-3 border-b border-[#f0efea] ps-5 pe-0 py-[13px]",
      @grid,
      Components.card_mode(:row),
      "max-[980px]:bg-white"
    ]}>
      <span class="mk-skel h-4 w-4 rounded-[5px]"></span>
      <span class="mk-skel h-[30px] rounded-lg" style={"width: #{@a}"}></span>
      <span class={["mk-skel h-3.5 rounded-md", @tight_hidden]}></span>
      <span class="mk-skel h-[22px] rounded-[20px]"></span>
      <span class="mk-skel h-5 rounded-md" style={"width: #{@b}"}></span>
      <span class={["mk-skel h-[18px] rounded-md", @narrow_hidden]}></span>
      <span class="mk-skel h-3.5 rounded-md"></span>
      <span class={["mk-skel h-3.5 rounded-md", @narrow_hidden]}></span>
      <span class="mk-skel me-5 h-7 rounded-lg"></span>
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
    <section
      class="mk-late @container overflow-hidden rounded-2xl border border-[#ecebe6] bg-white"
      data-testid="workflows-skeleton"
    >
      <.skeleton_row :for={{a, b} <- @skeleton} grid={@grid} a={a} b={b} />
    </section>
    """
  end
end
