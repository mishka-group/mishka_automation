# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowBoard do
  @moduledoc """
  The Board of the Workflows page (#28), the second template of `MishkaAutomation.Workflow`'s
  table: five columns on a grey ground (Failing, Waiting for you, Running, Healthy, Paused and
  drafts), each with its colour square, its name and its live count, its newest four cards, and
  "<n> more", which loads the column's next cards under them, in place, until none is left.

  It reads with the table's own read: the table asks for the newest four of each column
  (`per_state`, `first/0`), so its rows are a stream like the Lanes'. "<n> more" is gervaz's
  `"load_more_group"` with the column's key: the table reads the next page of that column's
  cards (`column_query/2`, the resource's `on_load_group` hook), one read a press, and adds them
  to the stream; `state.groups` says how many each column added and whether it has more. A card
  it added stays when its workflow changes: the table reads a changed row by its id, and the
  first-of-each-column read keeps the ids it is asked for.

  Each card sits in its column's cell of one grid (`col-start-*`, dense), on its column's grey,
  and each column's foot, with "<n> more", is the cell under its last card: a column is as tall
  as its cards. A state chip keeps the Board and leaves only the columns it names counting.

  On a phone (below 640px) the columns give way to one list of cards, each with its state's pill,
  under the page's search and its state chips, which scroll sideways
  (`MishkaAutomationWeb.Templates.WorkflowChrome.view_row/1`); each "<n> more" names its column.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  require Ash.Query

  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Templates.WorkflowChrome, as: Chrome
  alias MishkaAutomationWeb.Templates.WorkflowLanes
  alias MishkaAutomationWeb.Templates.WorkflowParts, as: Parts
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Table.Templates.Shared

  @first 4

  @columns [
    {:failing, [:failing], "col-start-1"},
    {:waiting, [:waiting], "col-start-2"},
    {:running, [:running], "col-start-3"},
    {:healthy, [:healthy], "col-start-4"},
    {:paused, [:paused, :draft], "col-start-5"}
  ]

  @impl true
  def name, do: :workflow_board

  @impl true
  def label, do: gettext("Board")

  @impl true
  def icon, do: "hero-view-columns"

  @impl true
  def description, do: gettext("Five columns, by state")

  @doc "How many cards of each column the Board's first read draws."
  @spec first() :: pos_integer()
  def first, do: @first

  @doc """
  The table's read narrowed to the column `column` (its key as text), for its "<n> more": every
  workflow of the column's states, not only the newest few. A key the Board has no column of
  reads nothing.
  """
  @spec column_query(Ash.Query.t(), String.t()) :: Ash.Query.t()
  def column_query(query, column) do
    states =
      Enum.find_value(@columns, [], fn {key, states, _place} ->
        to_string(key) == column && states
      end)

    query
    |> Ash.Query.set_argument(:per_state, nil)
    |> Ash.Query.filter(shown_state in ^states)
  end

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign_new(:filter_actions, fn -> [] end)
      |> assign(:columns, columns(assigns.state))

    ~H"""
    <div id={@static.id} class="flex flex-col gap-4" data-testid="workflows-board">
      {render_slot(@filter_actions, %{state: @state, static: @static, myself: @myself})}
      <Chrome.view_row state={@state} static={@static} myself={@myself} view={:board} />

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div class="mk-in overflow-x-auto max-[640px]:overflow-visible">
        <div class="min-w-[900px] max-[640px]:min-w-0">
          <div class="grid grid-cols-5 gap-x-3 max-[640px]:hidden">
            <div
              :for={column <- @columns}
              class="flex items-center justify-between gap-2 rounded-t-[14px] bg-[#eceae4] px-3 pt-3 pb-2.5"
              data-testid={"board-column-#{column.key}"}
            >
              <span class="flex min-w-0 items-center gap-[7px] truncate text-xs font-extrabold text-[#17161a]">
                <span class={["h-2 w-2 flex-none rounded-[2px]", column.dot]}></span>
                {column.name}
              </span>
              <Components.count_loading :if={is_nil(column.count)} />
              <span :if={column.count} class={[Components.mono_font(), "text-[11px] text-[#5c5a54]"]}>
                {Localized.number(column.count)}
              </span>
            </div>
          </div>
          <div
            id={"#{@static.id}-cards"}
            phx-update="stream"
            class={[
              "grid grid-flow-row-dense grid-cols-5 gap-x-3 max-[640px]:grid-cols-1 max-[640px]:gap-y-2",
              @state.loading == :loading && "opacity-60"
            ]}
          >
            <.render_item
              :for={{id, record} <- @stream}
              id={id}
              record={record}
              static={@static}
              state={@state}
            />
            <div
              :for={column <- @columns}
              id={"#{@static.id}-foot-#{column.key}"}
              data-testid={"board-foot-#{column.key}"}
              class={[
                "self-start rounded-b-[14px] bg-[#eceae4] px-2.5 pb-2.5 max-[640px]:col-start-1 max-[640px]:bg-transparent max-[640px]:p-0",
                column.place,
                column.left == 0 && "max-[640px]:hidden"
              ]}
            >
              <button
                :if={column.left > 0}
                type="button"
                phx-click="load_more_group"
                phx-value-group={column.key}
                phx-target={@myself}
                disabled={column.reading?}
                data-testid={"board-more-#{column.key}"}
                class="block min-h-8 w-full cursor-pointer rounded-[10px] border-0 bg-white/60 px-2 py-1.5 text-center text-xs font-bold text-[#4f4bcc] hover:bg-white disabled:cursor-default disabled:opacity-60 max-[640px]:border max-[640px]:border-[#ecebe6] max-[640px]:bg-white max-[640px]:py-2.5"
              >
                <span :if={column.reading?}>{gettext("Loading…")}</span>
                <span :if={!column.reading?} class="max-[640px]:hidden">
                  {gettext("{$count} more", count: Localized.number(column.left))}
                </span>
                <span
                  :if={!column.reading?}
                  class="hidden max-[640px]:inline"
                  data-testid={"board-more-phone-#{column.key}"}
                >
                  {gettext("{$count} more: {$column}",
                    count: Localized.number(column.left),
                    column: column.name
                  )}
                </span>
              </button>
              <span
                :if={column.left == 0 and column.count == 0}
                class="block py-1.5 text-center text-[11.5px] font-semibold text-[#8a877f]"
              >
                {gettext("None")}
              </span>
            </div>
          </div>
        </div>
      </div>

      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp columns(state) do
    picked = Chrome.filter(state, :state)
    groups = state.groups || %{}

    for {key, states, place} <- @columns do
      count =
        states
        |> Enum.filter(&(picked in [nil, to_string(&1)]))
        |> then(&Chrome.count_all(state, &1))

      group = Map.get(groups, to_string(key), %{rows: 0, more?: true, reading: nil})
      left = if count && group.more?, do: max(count - min(count, @first) - group.rows, 0), else: 0

      %{
        key: key,
        name: column_name(key),
        dot: (key == :paused && "bg-[#a8a5a0]") || Design.workflow_state(key).dot,
        place: place,
        count: count,
        left: left,
        reading?: group.reading != nil
      }
    end
  end

  defp column_of(%{shown_state: state}) do
    Enum.find_value(@columns, :healthy, fn {key, states, _place} -> state in states && key end)
  end

  defp column_name(:failing), do: gettext("Failing")
  defp column_name(:waiting), do: gettext("Waiting for you")
  defp column_name(:running), do: gettext("Running")
  defp column_name(:healthy), do: gettext("Healthy")
  defp column_name(:paused), do: gettext("Paused and drafts")

  @impl true
  def render_item(assigns) do
    record = assigns.record
    key = column_of(record)
    {_key, _states, place} = List.keyfind(@columns, key, 0)

    sub =
      [
        record.project && record.project.name,
        "L#{record.level}",
        key == :paused && String.downcase(Parts.state(record).label)
      ]
      |> Enum.filter(& &1)
      |> Enum.join(" · ")

    assigns =
      assigns
      |> assign(:place, place)
      |> assign(:sub, sub)
      |> assign(:pill, Parts.state(record))

    ~H"""
    <div
      id={@id}
      data-testid="board-cell"
      data-column={column_of(@record)}
      class={[
        "min-w-0 bg-[#eceae4] px-2.5 pb-2 max-[640px]:col-start-1 max-[640px]:bg-transparent max-[640px]:p-0",
        @place
      ]}
    >
      <.link
        navigate={"/admin/dashboard/automation/workflows/#{@record.id}"}
        data-testid="board-card"
        data-state={@record.shown_state}
        class="mk-card block rounded-xl border border-[#ecebe6] bg-white px-3 py-2.5 text-inherit no-underline shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[640px]:px-3.5 max-[640px]:py-3"
      >
        <span class="flex items-center gap-2">
          <span
            class="min-w-0 flex-auto truncate text-[12.5px] font-bold text-[#17161a] max-[640px]:text-[13.5px]"
            data-testid="board-card-name"
          >
            {@record.name}
          </span>
          <span
            class={[
              "hidden flex-none items-center gap-1 rounded-[20px] px-2 py-px text-[10.5px] font-bold max-[640px]:inline-flex",
              @pill.bg,
              @pill.fg
            ]}
            data-testid="board-card-state"
          >
            <span class={["h-1.5 w-1.5 rounded-full", @pill.dot]}></span>
            {@pill.label}
          </span>
        </span>
        <span class="mt-0.5 block truncate text-[11px] font-medium text-[#6f6d68]">{@sub}</span>
        <span
          :if={Parts.unpublished?(@record)}
          class={[
            "mt-1 inline-flex items-center rounded-[7px] border px-[7px] py-px text-[10.5px] font-semibold",
            Parts.unpublished_class()
          ]}
          data-testid="board-card-unpublished"
        >
          {Parts.unpublished_words()}
        </span>
        <span class="mt-2 block">
          <Chrome.segments segments={Parts.segments(@record)} height="h-[5px]" />
        </span>
        <span class={[
          "mt-[5px] block truncate text-[10.5px] font-semibold",
          Parts.line_class(@record)
        ]}>
          {Parts.latest_line(@record, @state.current_user)}
        </span>
        <WorkflowLanes.waiting_line line={Parts.waiting_line(@record)} />
      </.link>
    </div>
    """
  end
end
