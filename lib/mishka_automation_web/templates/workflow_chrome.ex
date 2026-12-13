# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowChrome do
  @moduledoc """
  The parts of the Workflows page (#28) both of its table templates draw around the rows, from
  the table's state: the view row (Lanes or Board, through the table's own template switcher, Active or Archived with its count, the six state
  chips with their live counts, "Clear the filters", the result text and "All runs"), the dark
  selection bar, the pages under the lanes, and the step segments and results bars a row and a
  card share.

  A control that changes what the list shows sends its event to the page, which writes it into
  the address (#28's parameters); the table reads the address back. The template switcher's press
  goes to the table, whose `on_template_switch` hook hands it to the page the same way
  (`MishkaAutomationWeb.Templates.WorkflowParts.view_picked/2`). A tick and a bulk action go to
  the table itself (`target`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @doc "The value of the table's filter `name`, as the address gave it."
  @spec filter(map(), atom()) :: String.t() | nil
  def filter(state, name) do
    case Map.get(state.filter_values || %{}, name) do
      value when is_binary(value) and value != "" -> value
      _none -> nil
    end
  end

  @doc "Whether the table shows the archived workflows."
  @spec archived?(map()) :: boolean()
  def archived?(state), do: filter(state, :scope) == "archived"

  @doc "Whether any filter of #28 is on: search, project, owner, level, starts from or state."
  @spec any_filter?(map()) :: boolean()
  def any_filter?(state),
    do: Enum.any?([:q, :project, :owner, :level, :trigger, :state], &filter(state, &1))

  @doc "The live count of the shown state `state`, `0` before the counts are read."
  @spec count(map(), atom() | String.t()) :: non_neg_integer()
  def count(state, name) do
    get_in(state.filter_counts || %{}, [:state, to_string(name)]) || 0
  end

  @doc "A whole number with its thousands marked: 1,040."
  @spec number(integer() | nil) :: String.t()
  def number(nil), do: "0"

  def number(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  @doc """
  The view row: the Lanes or Board switch (the table's own template switcher,
  `MishkaGervaz.Table.Templates.Shared.render_template_switcher/1`, drawn by
  `MishkaAutomationWeb.UIAdapter.template_switcher/1`), Active or Archived, the six chips, Clear,
  the result text and All runs.
  """
  attr(:state, :map, required: true)
  attr(:static, :map, required: true)
  attr(:myself, :any, required: true)
  attr(:view, :atom, required: true, values: [:lanes, :board])

  def view_row(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:archived?, archived?(state))
      |> assign(:archived_count, get_in(state.filter_counts || %{}, [:scope, "archived"]) || 0)
      |> assign(:picked, filter(state, :state))
      |> assign(:any_filter?, any_filter?(state))
      |> assign(:result, result(state, assigns.view))

    ~H"""
    <div class="flex flex-wrap items-center gap-2.5" data-testid="workflows-view-row">
      <Shared.render_template_switcher
        switchable_templates={@static.switchable_templates}
        current_template={@state.template}
        ui_adapter={@static.ui_adapter}
        myself={@myself}
      />
      <Components.segmented
        label={gettext("Active or archived")}
        event="scope"
        param="scope"
        value={if @archived?, do: :archived, else: :active}
        testid="workflows-scope"
        options={[
          %{value: :active, label: gettext("Active")},
          %{value: :archived, label: gettext("Archived"), count: @archived_count}
        ]}
      />
      <div
        class="contents max-[640px]:-mx-1 max-[640px]:flex max-[640px]:w-full max-[640px]:gap-2 max-[640px]:overflow-x-auto max-[640px]:ps-1 max-[640px]:pe-7 max-[640px]:pb-1 max-[640px]:[scrollbar-width:none] max-[640px]:[mask-image:linear-gradient(to_right,#000_calc(100%-24px),transparent)]"
        data-testid="workflows-chips"
      >
        <button
          :for={state <- Lanes.states()}
          type="button"
          phx-click="chip"
          phx-value-state={state}
          aria-pressed={to_string(@picked == to_string(state))}
          data-testid={"workflows-chip-#{state}"}
          class={[
            "inline-flex flex-none cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[20px] border px-[11px] py-1 text-[10.5px] font-bold transition-[background] duration-150 max-[640px]:min-h-11",
            chip_class(state, @picked == to_string(state))
          ]}
        >
          <span class={["h-[7px] w-[7px] rounded-[2px]", Design.workflow_state(state).dot]}></span>
          {chip_label(state)}
          <span class={Components.mono_font()}>{number(count(@state, state))}</span>
        </button>
      </div>
      <button
        :if={@any_filter?}
        type="button"
        phx-click="clear"
        data-testid="workflows-clear"
        class="cursor-pointer border-0 bg-transparent px-1 text-xs font-extrabold text-[#4f4bcc]"
      >
        {gettext("Clear the filters")}
      </button>
      <span class="flex-auto"></span>
      <span class="text-xs font-medium text-[#6f6d68]" data-testid="workflows-result">{@result}</span>
      <.link
        navigate="/admin/dashboard/automation/runs"
        class="mk-b2 inline-flex h-9 items-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"
      >
        <span class={[Components.mono_font(), "text-[11px] text-[#5c5a54]"]}>&gt;_</span>
        {gettext("All runs")}
        <Components.glyph name="chevr" size={13} stroke="2" />
      </.link>
    </div>
    """
  end

  defp chip_label(:healthy), do: gettext("Healthy")
  defp chip_label(:failing), do: gettext("Failing")
  defp chip_label(:waiting), do: gettext("Waiting")
  defp chip_label(:running), do: gettext("Running")
  defp chip_label(:paused), do: gettext("Paused")
  defp chip_label(:draft), do: gettext("Draft")

  defp chip_class(state, true) do
    entry = Design.workflow_state(state)
    [entry.bg, entry.fg, entry.border]
  end

  defp chip_class(_state, false), do: "border-[#ecebe6] bg-white text-[#3a382f]"

  defp result(state, :board) do
    total = Enum.reduce(Lanes.states(), 0, &(count(state, &1) + &2))

    gettext(
      ".input {$count :number}\n.match $count\none {{{$count} workflow}}\n* {{{$count} workflows}}",
      count: number(total),
      count: total
    )
  end

  defp result(state, :lanes) do
    total = state.total_count || 0
    shown = Shared.table_counts(state).shown

    cond do
      archived?(state) -> gettext("{$count} archived", count: number(total))
      total == 0 -> gettext("Nothing to show")
      true -> showing(state, total, shown)
    end
  end

  defp showing(state, total, shown) do
    per = state.current_page_size || state.static.page_size || 20
    from = (state.page - 1) * per + 1
    to = min(total, from + max(shown, 1) - 1)

    gettext("Showing {$from} to {$to} of {$total}",
      from: number(from),
      to: number(to),
      total: number(total)
    )
  end

  @doc """
  The dark selection bar, while a row is ticked: how many, "Select all <total> that match", the
  bulk actions, the rule of levels and the close button.
  """
  attr(:state, :map, required: true)
  attr(:static, :map, required: true)
  attr(:myself, :any, required: true)

  def selection_bar(assigns) do
    state = assigns.state
    total = state.total_count || 0
    count = Shared.bulk_selection_count(state) || 0
    page_ticked? = page_ticked?(state)

    assigns =
      assigns
      |> assign(:count, count)
      |> assign(:show?, state.select_all? or MapSet.size(state.selected_ids) > 0)
      |> assign(:all_match?, state.select_all?)
      |> assign(:total, total)
      |> assign(:offer_all?, not state.select_all? and page_ticked? and total > count)

    ~H"""
    <div
      :if={@show?}
      class={[
        Components.dark_block_class(),
        "mk-in flex flex-wrap items-center gap-2.5 rounded-xl px-3.5 py-[9px] text-white"
      ]}
      data-testid="workflows-selection"
    >
      <span class="text-[12.5px] font-bold" data-testid="workflows-selection-count">
        {if @all_match?,
          do: gettext("All {$count} that match are selected", count: number(@count)),
          else: gettext("{$count} selected", count: number(@count))}
      </span>
      <button
        :if={@offer_all?}
        type="button"
        phx-click="toggle_select_all"
        phx-target={@myself}
        data-testid="workflows-select-all-match"
        class="cursor-pointer border-0 bg-transparent p-0 text-xs font-extrabold text-[#b9b6ff] underline"
      >
        {gettext("Select all {$count} that match", count: number(@total))}
      </button>
      <span class="h-[18px] w-px bg-white/20"></span>
      <button
        :for={action <- @static.bulk_actions}
        type="button"
        phx-click="bulk_action"
        phx-value-action={action.name}
        phx-target={@myself}
        data-testid={"workflows-bulk-#{action.name}"}
        class="mk-btn h-7 cursor-pointer rounded-lg border border-white/20 bg-transparent px-[11px] text-[11.5px] font-bold text-white"
      >
        {MishkaGervaz.Helpers.resolve_ui_label(action)}
      </button>
      <span class="flex-auto"></span>
      <span class="text-[11.5px] font-semibold text-[#c9c7d1]">
        {gettext("Raising a level always needs its evidence. Lowering is instant.")}
      </span>
      <button
        type="button"
        phx-click="clear_selection"
        phx-target={@myself}
        aria-label={gettext("Clear the selection")}
        data-testid="workflows-selection-close"
        class="flex h-[26px] w-[26px] cursor-pointer items-center justify-center rounded-[7px] border border-white/20 bg-transparent text-white"
      >
        <Components.glyph name="x" size={12} stroke="2" />
      </button>
    </div>
    """
  end

  @doc "Whether every row on the page is ticked."
  @spec page_ticked?(map()) :: boolean()
  def page_ticked?(%{shown_ids: shown} = state) do
    MapSet.size(shown) > 0 and Enum.all?(shown, &Shared.record_checked?(state, &1))
  end

  @doc """
  What the header tick box sends: a tick for each row of the page not yet ticked, or, when every
  row of the page is ticked, a tick off for each of them.
  """
  @spec tick_page(map(), any()) :: JS.t()
  def tick_page(state, myself) do
    ids =
      case page_ticked?(state) do
        true -> Enum.to_list(state.shown_ids)
        false -> Enum.reject(state.shown_ids, &Shared.record_checked?(state, &1))
      end

    Enum.reduce(ids, %JS{}, &JS.push(&2, "toggle_select", value: %{id: &1}, target: myself))
  end

  @doc "The pages under the lanes: \"Show 20 / 50 a page\" and the page buttons of #28."
  attr(:state, :map, required: true)

  def pages(assigns) do
    state = assigns.state
    per = state.current_page_size || state.static.page_size || 20
    last = max(state.total_pages || 1, 1)

    assigns =
      assigns
      |> assign(:per, per)
      |> assign(:buttons, buttons(state.page, last))

    ~H"""
    <div
      class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3"
      data-testid="workflows-pages"
    >
      <form
        id="workflows-per-form"
        phx-change="per"
        class="flex items-center gap-2 text-xs font-medium text-[#6f6d68]"
      >
        {gettext("Show")}
        <select
          name="per"
          aria-label={gettext("Rows a page")}
          data-testid="workflows-per"
          class="h-7 cursor-pointer rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-1.5 text-[11.5px] font-bold text-[#3a382f] outline-none"
        >
          <option :for={size <- [20, 50]} value={size} selected={size == @per}>{size}</option>
        </select>
        {gettext("a page")}
      </form>
      <span class="flex gap-[5px]">
        <button
          :for={{label, target, on?, off?} <- @buttons}
          type="button"
          phx-click={!on? && !off? && "page"}
          phx-value-page={target}
          aria-current={on? && "page"}
          disabled={off?}
          data-testid={"workflows-page-#{label}"}
          class={[
            "mk-b2 box-border h-[30px] min-w-[30px] rounded-lg border px-2 text-xs font-bold",
            on? && "border-[#17161a] bg-[#17161a] text-white",
            !on? && off? && "cursor-default border-[#ecebe6] bg-white text-[#b8b5ae]",
            !on? && !off? && "cursor-pointer border-[#ecebe6] bg-white text-[#3a382f]"
          ]}
        >
          {label}
        </button>
      </span>
    </div>
    """
  end

  defp buttons(page, last) do
    numbers = Enum.filter([1, 2, 3], &(&1 <= last))
    current = if page > 3 and page < last, do: [page], else: []
    gap = if last > 4, do: [{"…", page, false, true}], else: []
    final = if last > 3, do: [last], else: []

    [{gettext("Previous"), page - 1, false, page == 1}] ++
      Enum.map(numbers ++ current, &{to_string(&1), &1, &1 == page, false}) ++
      gap ++
      Enum.map(final, &{to_string(&1), &1, &1 == page, false}) ++
      [{gettext("Next"), page + 1, false, page >= last}]
  end

  @doc "The segments of a run: one bar per step, the current one striped while it moves."
  attr(:segments, :list, required: true)
  attr(:height, :string, default: "h-[7px]")

  def segments(assigns) do
    ~H"""
    <span class="flex gap-[3px]" data-testid="workflow-segments">
      <span
        :for={segment <- @segments}
        data-segment={segment}
        class={[
          "max-w-6 flex-1 rounded-[4px] transition-[background-color] duration-400",
          @height,
          segment == :done && "bg-[#1f9d6b]",
          segment == :run && "mk-stripes bg-[#6d69e6]",
          segment == :wait && "bg-[#e0a23a]",
          segment == :fail && "bg-[#c8546d]",
          segment == :todo && "bg-[#e4e2dc]"
        ]}
      ></span>
    </span>
    """
  end

  @doc "The last 20 results, oldest first, each square `bar` wide (the Overview draws them at 6px)."
  attr(:history, :list, required: true)
  attr(:bar, :string, default: "w-[5px]")

  def history(assigns) do
    ~H"""
    <span class="flex items-end gap-0.5" data-testid="workflow-history">
      <span
        :for={result <- @history}
        data-result={result}
        class={[
          "h-[18px] rounded-[2px]",
          @bar,
          result == :ok && "bg-[#1f9d6b]",
          result == :asked && "bg-[#e0a23a]",
          result == :fail && "bg-[#c8546d]",
          result == :run && "bg-[#6d69e6]",
          result == :none && "bg-[#e4e2dc]"
        ]}
      ></span>
    </span>
    """
  end

  @doc "Four small bars, each `bar` wide, and `L<n>`: the level of a workflow."
  attr(:level, :integer, required: true)
  attr(:bar, :string, default: "w-2")

  def level(assigns) do
    ~H"""
    <span class="flex items-center gap-1.5">
      <span class="flex gap-0.5">
        <span
          :for={bar <- 1..4}
          class={[
            "h-[14px] rounded-[2px]",
            @bar,
            (bar <= @level and @level == 4) && "bg-[#17161a]",
            (bar <= @level and @level < 4) && "bg-[#5b57d6]",
            bar > @level && "bg-[#e4e2dc]"
          ]}
        ></span>
      </span>
      <span class={[Components.mono_font(), "text-[11px] font-semibold text-[#5c5a54]"]}>
        L{@level}
      </span>
    </span>
    """
  end
end
