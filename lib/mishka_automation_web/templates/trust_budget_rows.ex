# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.TrustBudgetRows do
  @moduledoc """
  The budget rows of Trust and budgets (#267), the template of `MishkaAutomation.Budget`'s
  `:trust_budgets` table: one row a budget, the newest first, as the board draws them (an icon,
  the name, "a month" or "a day", "$38.20 / $60", the state pill, and a bar with a mark where the owner is warned,
  `MishkaAutomationWeb.Trust.Budgets.Cells.row/1`), its site for a master on All sites, and the
  small arrow that opens what the budget is for. Pressing a row sends `budget_open`, which opens
  the form "Budget of <name>". A new row is washed with a soft colour once.

  While a read that starts the list afresh runs, the rows fade and five grey rows take their
  place after 0.2 s; the first read shows only those grey rows. No budget of the kind the chips
  keep it to shows "No budget of this kind" with **New budget**. More than a page ends with
  "Show more budgets".

  ## Test ids

  `trust-budget-row` (with `data-state` and `data-kind`), `trust-budget-skeleton`,
  `trust-budget-empty`, `trust-budget-new-empty`, and in each row `trust-budget-name`,
  `trust-budget-period`,
  `trust-budget-amount`, `trust-budget-state`, `trust-budget-bar`, `trust-budget-site` and
  `trust-budget-go`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Trust.Budgets.Cells
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :trust_budget_rows

  @impl true
  def label, do: gettext("Budgets")

  @impl true
  def icon, do: "hero-banknotes"

  @impl true
  def description, do: gettext("One row a budget, with what it spent and where it stands")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="trust-budget-table">
      <PageFilters.site
        table={%{state: @state, static: @static, myself: @myself}}
        class={["mb-2.5", PageFilters.beside()]}
        testid="trust-budget-site-filter"
      />

      <div :if={@loading?} class="mk-late flex flex-col gap-3" data-testid="trust-budget-skeleton">
        <.skeleton />
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-1", @loading? && "mk-stale"]}
        data-testid="trust-budget-rows"
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>

      <div
        :if={@empty? and !@failed? and !@loading?}
        class="flex flex-col items-center gap-1.5 rounded-xl border border-dashed border-[#e2e0da] px-3 py-6 text-center"
        data-testid="trust-budget-empty"
      >
        <span class="text-[13px] font-bold text-[#17161a]">{gettext("No budget of this kind")}</span>
        <span class="text-xs font-medium text-[#6f6d68]">
          {gettext("The site budget still covers everything.")}
        </span>
        <button
          type="button"
          phx-click="budget_new"
          class="mk-b2 mt-1.5 inline-flex h-9 cursor-pointer items-center rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
          data-testid="trust-budget-new-empty"
        >
          {gettext("New budget")}
        </button>
      </div>

      <div :if={@state.has_more?} class="flex justify-end pt-2.5">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more budgets")}
          class="inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    budget = assigns.record

    assigns =
      assigns
      |> assign(:row, Cells.row(budget, assigns.state.current_user))
      |> assign(:new?, TableTemplate.just_arrived?(budget))
      |> assign(:open, open(assigns.static, budget))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(budget, assigns.state))

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="trust-budget-row"
      data-state={@row.state}
      data-kind={@row.kind}
      class={["flex items-center gap-1.5 rounded-[10px]", @new? && "mk-new"]}
    >
      <button
        type="button"
        phx-click={@open}
        title={gettext("Change this budget")}
        data-role="gervaz-row-button"
        class="mk-row grid min-w-0 flex-auto cursor-pointer grid-cols-[minmax(0,1fr)_auto_auto] items-center gap-x-2.5 gap-y-1.5 rounded-[10px] border-0 bg-transparent px-2 py-1.5 text-left text-[#1b1a18] hover:bg-[#faf9f6]"
      >
        <span class="flex min-w-0 items-center gap-[9px] max-[640px]:col-span-full">
          <span class={[
            "flex h-[26px] w-[26px] flex-none items-center justify-center rounded-lg",
            @row.tile
          ]}>
            <Components.glyph name={@row.icon} size={13} />
          </span>
          <span
            class="min-w-0 truncate text-[12.5px] font-bold text-[#17161a] max-[640px]:whitespace-normal max-[640px]:[overflow-wrap:anywhere]"
            title={@row.name}
            data-testid="trust-budget-name"
          >
            {@row.name}
          </span>
          <span
            class="flex-none rounded-[6px] bg-[#f2f1ec] px-1.5 py-0.5 text-[10.5px] font-bold text-[#5c5a54]"
            data-testid="trust-budget-period"
          >
            {@row.period}
          </span>
          <span
            :if={@site}
            class="flex-none rounded-[6px] bg-[#f2f1ec] px-1.5 py-0.5 text-[10.5px] font-bold text-[#5c5a54]"
            data-testid="trust-budget-site"
          >
            {@site}
          </span>
        </span>
        <span
          class="relative order-3 col-span-full block h-2 rounded bg-[#f0efea]"
          data-testid="trust-budget-bar"
          data-pct={@row.pct}
          data-warn={@row.warn_at}
        >
          <span
            class={["block h-2 rounded transition-[width] duration-[400ms]", @row.bar]}
            style={"width: #{@row.pct}%"}
          ></span>
          <span
            class="absolute -top-[3px] -bottom-[3px] w-0.5 bg-[#a8a5a0]"
            style={"left: #{@row.warn_at}%"}
            title={gettext("The owner is warned here")}
          ></span>
        </span>
        <span
          :if={@row.uncounted}
          class="order-4 col-span-full text-[11px] font-semibold text-[#8a5a00]"
          data-testid="trust-budget-row-uncounted"
        >
          {@row.uncounted}
        </span>
        <span
          class={[
            Components.mono_font(),
            "text-right text-[11.5px] font-semibold text-[#3a382f] max-[640px]:ps-[35px] max-[640px]:text-left"
          ]}
          data-testid="trust-budget-amount"
        >
          {@row.text}
        </span>
        <span
          class={[
            "inline-flex justify-center whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
            @row.pill
          ]}
          data-testid="trust-budget-state"
        >
          {@row.word}
        </span>
      </button>
      <.link
        :if={@row.link}
        navigate={@row.link.href}
        title={@row.link.tip}
        aria-label={@row.link.tip}
        class="mk-b2 flex h-8 w-8 flex-none items-center justify-center rounded-[10px] border border-[#ecebe6] bg-white text-[#3a382f] no-underline hover:bg-[#faf9f6]"
        data-testid="trust-budget-go"
      >
        <Components.glyph name="chevr" size={13} stroke="2" />
      </.link>
    </div>
    """
  end

  defp open(static, record) do
    case Shared.row_event(static, record) do
      {event, values} -> JS.push(event, value: values)
      nil -> nil
    end
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-3" data-testid="trust-budget-skeleton">
      <.skeleton />
    </div>
    """
  end

  defp skeleton(assigns) do
    assigns = assign(assigns, :widths, ~w(46% 38% 52% 34% 44%))

    ~H"""
    <div :for={width <- @widths} class="flex items-center gap-2.5">
      <span class="h-[26px] w-[26px] rounded-lg bg-[#f0efea]"></span>
      <span class="h-3.5 rounded bg-[#f0efea]" style={"width: #{width}"}></span>
      <span class="flex-auto"></span>
      <span class="h-3.5 w-[90px] rounded bg-[#f0efea]"></span>
    </div>
    """
  end
end
