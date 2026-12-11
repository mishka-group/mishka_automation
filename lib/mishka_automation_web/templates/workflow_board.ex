# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.WorkflowBoard do
  @moduledoc """
  The Board of the Workflows page (#28), the second template of `MishkaAutomation.Workflow`'s
  table: five columns on a grey ground (Failing, Waiting for you, Running, Healthy, Paused and
  drafts), each with its colour square, its name and its live count, up to four cards, and
  "<n> more", which opens the Lanes with that state.

  It reads with the table's own read: the table asks for the newest four of each column
  (`per_state`), so its rows are a stream like the Lanes', and a column shows its count less the
  four it draws as "<n> more". Each card is placed in its column by the
  grid (`col-start-*`, dense), over the five grey columns drawn behind them.

  On a phone (below 640px) the columns give way to one list of cards, each with its state's pill,
  under the page's search and its state chips, which scroll sideways
  (`MishkaAutomationWeb.Templates.WorkflowChrome.view_row/1`); each "<n> more" names its column.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Templates.WorkflowChrome, as: Chrome
  alias MishkaAutomationWeb.Templates.WorkflowParts, as: Parts
  alias MishkaGervaz.Table.Templates.Shared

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

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign_new(:filter_actions, fn -> [] end)
      |> assign(:columns, columns(assigns.state))

    ~H"""
    <div id={@static.id} class="flex flex-col gap-4" data-testid="workflows-board">
      {render_slot(@filter_actions, %{state: @state, static: @static, myself: @myself})}
      <Chrome.view_row state={@state} view={:board} />

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div class="mk-in relative overflow-x-auto">
        <div class="relative min-w-[900px] max-[640px]:min-w-0">
          <div class="absolute inset-0 grid grid-cols-5 gap-3 max-[640px]:hidden" aria-hidden="true">
            <div :for={_column <- @columns} class="rounded-[14px] bg-[#eceae4]"></div>
          </div>
          <div class="relative grid grid-cols-5 gap-x-3 px-2.5 pt-2.5 max-[640px]:hidden">
            <div
              :for={column <- @columns}
              class="mb-2 flex items-center justify-between"
              data-testid={"board-column-#{column.key}"}
            >
              <span class="flex items-center gap-[7px] text-xs font-extrabold text-[#17161a]">
                <span class={["h-2 w-2 rounded-[2px]", column.dot]}></span>
                {column.name}
              </span>
              <span class={[MishkaAutomationWeb.Components.mono_font(), "text-[11px] text-[#5c5a54]"]}>
                {Chrome.number(column.count)}
              </span>
            </div>
          </div>
          <div
            id={"#{@static.id}-cards"}
            phx-update="stream"
            class={[
              "relative grid grid-flow-row-dense grid-cols-5 gap-x-3 gap-y-[7px] px-2.5 max-[640px]:grid-cols-1 max-[640px]:px-0",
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
          </div>
          <div class="relative grid grid-cols-5 gap-x-3 px-2.5 pb-2.5 max-[640px]:grid-cols-1 max-[640px]:px-0 max-[640px]:pb-0">
            <div :for={column <- @columns}>
              <button
                :if={column.left > 0}
                type="button"
                phx-click="more"
                phx-value-state={column.more}
                data-testid={"board-more-#{column.key}"}
                class="mt-2 block w-full cursor-pointer border-0 bg-transparent text-center text-xs font-bold text-[#4f4bcc]"
              >
                <span class="max-[640px]:hidden">
                  {gettext("%{count} more", count: Chrome.number(column.left))}
                </span>
                <span class="hidden max-[640px]:inline" data-testid={"board-more-phone-#{column.key}"}>
                  {gettext("%{count} more: %{column}",
                    count: Chrome.number(column.left),
                    column: column.name
                  )}
                </span>
              </button>
            </div>
          </div>
        </div>
      </div>

      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp columns(state) do
    for {key, states, _place} <- @columns do
      count = Enum.reduce(states, 0, &(Chrome.count(state, &1) + &2))

      %{
        key: key,
        name: column_name(key),
        dot: (key == :paused && "bg-[#a8a5a0]") || Design.workflow_state(key).dot,
        count: count,
        left: max(count - 4, 0),
        more: key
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
    <.link
      id={@id}
      navigate={"/admin/dashboard/automation/workflows/#{@record.id}"}
      data-testid="board-card"
      data-state={@record.shown_state}
      class={[
        "mk-card block rounded-xl border border-[#ecebe6] bg-white px-[11px] py-2.5 text-inherit no-underline shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[640px]:col-start-1 max-[640px]:px-3.5 max-[640px]:py-3",
        @place
      ]}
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
      <span class="mt-2 block">
        <Chrome.segments segments={Parts.segments(@record)} height="h-[5px]" />
      </span>
      <span class={["mt-[5px] block truncate text-[10.5px] font-semibold", Parts.line_class(@record)]}>
        {Parts.latest_line(@record, @state.current_user)}
      </span>
    </.link>
    """
  end
end
