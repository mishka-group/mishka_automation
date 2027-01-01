# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Budgets.Parts do
  @moduledoc """
  The Budgets part of Trust and budgets (#267, #37), as the board draws it: "Checked before every
  model call. A run that would pass its budget stops before it spends.", and three views, each one
  read (`MishkaAutomation.Spend.Budgets`):

    * **This month**: the site's spend so far (it moves), of its month budget, where the month
      is heading by its last day, "Change the site budget", and one bar a day against the daily
      limit (a day over it rose, today blinking, purple while under it and rose past it, the days
      to come grey); then the chips All, Workflows, Teams, Projects and People and the budget rows (a gervaz table,
      `MishkaAutomationWeb.Templates.TrustBudgetRows`), and the foot note on overlapping budgets;
    * **Today**: today so far, of the daily limit, its share with the hours to go, one bar an
      hour (rose from the hour the day passed its limit, the current one blinking and purple while
      under it), and "Where it went today": the workflows that spent most, each with its runs,
      and everything else;
    * **By model**: one wide bar split by share, then a row for each model, for the tools that
      cost money and for the coding agents; a row opens its drawer (where it went by project).
      Above them, while the last refresh of the price list failed, a rose note with its date and
      Try again (`prices_note/1`).

  A master on All sites reads every site together, with a line that says budgets are set for each
  site. While a view reads for the first time it shows one wide block and five grey rows. With
  Budget switched off (Settings, Plugins) a line under the head says so and opens its page.

  ## Test ids

  `trust-tab-budgets-panel` (the part), `trust-budget-view` (the segmented control, each
  `trust-budget-view-<month|today|model>`), `trust-budget-skeleton-view`, `trust-budget-error`,
  `trust-budget-off` (its link `trust-budget-off-open`);
  This month: `trust-budget-site`, `trust-budget-spent`, `trust-budget-cap`,
  `trust-budget-projection`, `trust-budget-site-change`, `trust-budget-every-site`,
  `trust-budget-uncounted` (with `trust-budget-prices`; Today has it too), `trust-budget-days` (each `trust-budget-day` with `data-tone`), `trust-budget-limit`,
  `trust-budget-chips` (each `trust-budget-chip-<all|workflow|project|person>`),
  `trust-budgets` (the table); Today: `trust-today-spent`, `trust-today-cap`, `trust-today-note`,
  `trust-today-hours` (each `trust-today-hour`), `trust-today-spenders` (each
  `trust-today-spender`, the last `trust-today-rest`); By model: `trust-models-bar`,
  `trust-models` (each `trust-model` with `data-key`), `trust-models-settings`,
  `trust-prices` (in the drawer `trust-model-prices`), its button the same with `-again`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Spend.Page, as: Money
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Trust.Budgets.Cells
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.AsyncResult

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @label "text-[10.5px] font-bold uppercase tracking-[0.06em] text-[#6f6d68]"
  @sub "text-xs font-medium text-[#6f6d68]"
  @num "text-[34px] font-semibold leading-10 tracking-[-0.02em] text-[#17161a]"
  @views ~w(month today model)
  @chips [
    {"all", :all},
    {"workflow", :workflows},
    {"project", :projects},
    {"person", :people}
  ]
  @colors ~w(#5b57d6 #8b87ea #b9b6f2 #3d55b8 #7a8fd6 #a8a5a0 #c3c1f0 #dcdbf5)

  @doc "The views of the part: `month`, `today`, `model`."
  @spec views() :: [String.t()]
  def views, do: @views

  @doc "The chips of This month: `all` and each kind of budget."
  @spec chips() :: [String.t()]
  def chips, do: Enum.map(@chips, &elem(&1, 0))

  @doc """
  The part: its head with the views, then the view's body. `block` is the `AsyncResult` of the
  view's read, `view` and `scope` what the address names, `table` the budget table's `url_state`.
  """
  attr(:view, :string, required: true)
  attr(:scope, :string, required: true)
  attr(:block, AsyncResult, required: true)
  attr(:table, :any, default: nil)
  attr(:user, :map, required: true)
  attr(:site_name, :string, default: nil)
  attr(:every_site?, :boolean, default: false)
  attr(:prices, :map, required: true, doc: "`MishkaAutomation.Spend.Prices.state/0`")
  attr(:prices_trying?, :boolean, default: false)

  attr(:on?, :boolean,
    default: true,
    doc: "whether Budget is on for the site (Settings, Plugins)"
  )

  def card(assigns) do
    ~H"""
    <section
      id="trust-tab-budgets-panel"
      tabindex="-1"
      aria-labelledby="trust-budgets-title"
      class={[card_class(), "flex min-w-0 flex-col px-5 py-5 outline-none scroll-mt-16"]}
      data-testid="trust-tab-budgets-panel"
    >
      <div class="flex flex-wrap items-end justify-between gap-3">
        <div class="min-w-0">
          <h2
            id="trust-budgets-title"
            class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
          >
            {gettext("Budgets")}
          </h2>
          <p class={["m-0 mt-[3px]", sub()]}>
            {gettext(
              "Checked before every model call. A run that would pass its budget stops before it spends."
            )}
          </p>
        </div>
        <Components.segmented
          options={[
            %{value: "month", label: gettext("This month")},
            %{value: "today", label: gettext("Today")},
            %{value: "model", label: gettext("By model")}
          ]}
          value={@view}
          event="budget_view"
          param="view"
          label={gettext("The budget view")}
          testid="trust-budget-view"
        />
      </div>

      <div
        :if={!@on?}
        role="status"
        class="mt-4 flex flex-wrap items-center gap-2.5 rounded-xl border border-[#f0e1b8] bg-[#fdf9ee] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#8a5a00]"
        data-testid="trust-budget-off"
      >
        <span class="min-w-0 flex-[1_1_240px]">
          {(@every_site? &&
              gettext("Budget is switched off for every site, so no budget holds a model call.")) ||
            gettext("Budget is switched off for this site, so no budget here holds a model call.")}
        </span>
        <.link
          navigate={Routes.plugin_path(Installed.budget())}
          class="font-bold text-[#4f4bcc] no-underline"
          data-testid="trust-budget-off-open"
        >
          {gettext("Open Budget in Settings")}
        </.link>
      </div>

      <.skeleton :if={@block.loading && !@block.ok?} />
      <div
        :if={@block.failed && !@block.ok?}
        role="alert"
        class="mt-4 flex flex-wrap items-center gap-2.5 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#a23a52]"
        data-testid="trust-budget-error"
      >
        {gettext("The spend could not be read.")}
        <button
          type="button"
          phx-click="panel_retry"
          phx-value-key="budget_block"
          class="mk-b2 h-8 rounded-[10px] border border-[#f0d5dc] bg-white px-3 text-xs font-bold text-[#a23a52]"
        >
          {gettext("Try again")}
        </button>
      </div>

      <.month
        :if={@view == "month" and @block.ok?}
        month={@block.result}
        scope={@scope}
        table={@table}
        user={@user}
        site_name={@site_name}
        every_site?={@every_site?}
      />
      <.today :if={@view == "today" and @block.ok?} today={@block.result} />
      <.prices_note
        :if={@view == "model"}
        prices={@prices}
        trying?={@prices_trying?}
        site_id={@user.site_id}
        class="mt-4"
      />
      <.models :if={@view == "model" and @block.ok?} models={@block.result} user={@user} />
    </section>
    """
  end

  defp card_class, do: @card
  defp sub, do: @sub
  defp label_class, do: @label
  defp num_class, do: @num

  defp skeleton(assigns) do
    assigns = assign(assigns, :widths, ~w(46% 38% 52% 34% 44%))

    ~H"""
    <div class="mk-late mt-[18px] flex flex-col gap-3" data-testid="trust-budget-skeleton-view">
      <div class="mk-skel h-[84px] rounded-xl"></div>
      <div :for={width <- @widths} class="flex items-center gap-2.5">
        <span class="mk-skel h-[26px] w-[26px] rounded-lg"></span>
        <span class="mk-skel h-3.5 rounded" style={"width: #{width}"}></span>
        <span class="flex-auto"></span>
        <span class="mk-skel h-3.5 w-[90px] rounded"></span>
      </div>
    </div>
    """
  end

  ## This month

  attr(:month, :map, required: true)
  attr(:scope, :string, required: true)
  attr(:table, :any, default: nil)
  attr(:user, :map, required: true)
  attr(:site_name, :string, default: nil)
  attr(:every_site?, :boolean, default: false)

  defp month(assigns) do
    month = assigns.month

    assigns =
      assigns
      |> assign(:bars, day_bars(month))
      |> assign(:limit_top, limit_top(month))
      |> assign(:projection, projection(month))

    ~H"""
    <div class="mk-in">
      <div class="mt-4 grid grid-cols-[200px_minmax(0,1fr)] items-end gap-[18px] max-[640px]:grid-cols-1">
        <div data-testid="trust-budget-site">
          <div class={label_class()}>
            {(@every_site? && gettext("Every site")) ||
              gettext("Site · {$site}", site: @site_name || gettext("this site"))}
          </div>
          <div class="mt-[5px] flex items-baseline gap-[7px]">
            <span class={[num_class(), Components.space_font(), "h-10 overflow-hidden"]}>
              <span
                class="mk-tick"
                id={"trust-budget-spent-#{:erlang.phash2(@month.spent)}"}
                data-testid="trust-budget-spent"
              >
                {Words.cost(@month.spent, @month.unpriced_calls)}
              </span>
            </span>
            <span class={sub()} data-testid="trust-budget-cap">
              {(@month.cap && gettext("of {$cap}", cap: Money.dollars(@month.cap))) ||
                gettext("no limit set")}
            </span>
          </div>
          <div
            class={["mt-1 text-[11.5px] font-bold", @projection.class]}
            data-testid="trust-budget-projection"
          >
            {@projection.text}
          </div>
          <.uncounted calls={@month.unpriced_calls} />
          <button
            :if={!@every_site?}
            type="button"
            phx-click="budget_site"
            class="mk-b2 mt-[9px] inline-flex h-[30px] cursor-pointer items-center gap-1.5 rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[11.5px] font-bold text-[#3a382f]"
            data-testid="trust-budget-site-change"
          >
            <Components.glyph name="edit" size={12} />
            {gettext("Change the site budget")}
          </button>
          <p
            :if={@every_site?}
            class={["m-0 mt-[9px] max-w-[320px]", sub()]}
            data-testid="trust-budget-every-site"
          >
            {gettext(
              "Budgets are set for each site. This shows every site together this month: {$spent}. Pick a site in the top bar to change one site's budgets.",
              spent: every_site(@month)
            )}
          </p>
        </div>
        <div>
          <div class="relative flex h-[84px] items-end gap-[3px]" data-testid="trust-budget-days">
            <span
              :if={@month.day_cap}
              class="absolute inset-x-0 border-t border-dashed border-[#c8546d]"
              style={"top: #{@limit_top}px"}
            ></span>
            <span
              :if={@month.day_cap}
              class={[
                Components.mono_font(),
                "absolute right-0 top-0 text-[10px] text-[#a23a52]"
              ]}
              data-testid="trust-budget-limit"
            >
              {gettext("daily limit {$cap}", cap: Cells.cap(@month.day_cap))}
            </span>
            <span
              :for={bar <- @bars}
              title={bar.tip}
              class={["flex-[1_1_0] rounded-t-[3px] transition-[height] duration-[600ms]", bar.class]}
              style={"height: #{bar.h}px"}
              data-testid="trust-budget-day"
              data-tone={bar.tone}
            ></span>
          </div>
          <div class={[
            Components.mono_font(),
            "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]"
          ]}>
            <span>{day(@month.first)}</span>
            <span>{gettext("today, {$day}", day: day(@month.today))}</span>
            <span>{day(@month.last)}</span>
          </div>
        </div>
      </div>

      <div class="mt-4 flex flex-wrap items-center gap-2" data-testid="trust-budget-chips">
        <span class={label_class()}>{gettext("Show")}</span>
        <button
          :for={{value, name} <- chip_list()}
          type="button"
          phx-click="budget_scope"
          phx-value-scope={value}
          aria-pressed={to_string(@scope == value)}
          class={[
            "inline-flex cursor-pointer items-center whitespace-nowrap rounded-[20px] border px-3 py-1.5 text-[11.5px] font-semibold",
            (@scope == value && "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]") ||
              "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
          ]}
          data-testid={"trust-budget-chip-#{value}"}
        >
          {chip_name(name)}
        </button>
      </div>

      <div class="mt-2.5">
        <.live_component
          :if={@table}
          module={MishkaGervaz.Table.Web.Live}
          id="trust-budgets"
          resource={MishkaAutomation.Budget}
          current_user={@user}
          url_state={@table}
        />
      </div>

      <p class={["m-0 mt-3.5 text-[11.5px] leading-[1.6]", sub()]}>
        <span class="mr-[7px] inline-block h-[11px] w-0.5 bg-[#a8a5a0] align-[-1px]"></span>
        {gettext(
          "The mark is where the owner is warned. Every loop has a cap. Budgets overlap: a run counts against its workflow, its project, its person and the site. A budget is raised by the owner of the level above it: the project owner for a workflow, the site owner for a project and the site."
        )}
      </p>
    </div>
    """
  end

  attr(:calls, :integer, required: true)

  # What no budget can count, with where a price is typed for the model.
  defp uncounted(assigns) do
    ~H"""
    <p
      :if={@calls > 0}
      class="m-0 mt-1.5 max-w-[320px] text-[11.5px] font-semibold text-[#8a5a00]"
      data-testid="trust-budget-uncounted"
    >
      {Cells.uncounted(@calls)}
      <.link
        navigate={Routes.settings_path("models")}
        class="font-bold text-[#4f4bcc] no-underline hover:underline"
        data-testid="trust-budget-prices"
      >
        {gettext("Set its price")}
      </.link>
    </p>
    """
  end

  defp chip_list, do: @chips

  defp chip_name(:all), do: gettext("All")
  defp chip_name(:workflows), do: gettext("Workflows")
  defp chip_name(:projects), do: gettext("Projects")
  defp chip_name(:people), do: gettext("People")

  # The day bars: a past day light purple, rose when it passed the daily limit, today blinking,
  # purple while under the limit and rose past it, a day to come grey. The tallest day (or the
  # limit, whichever is higher) is 70 of the 84 pixels, so the limit's line sits 14 pixels from
  # the top when no day passed it.
  defp day_bars(%{days: days, day_cap: day_cap, first: first, today: today} = month) do
    scale = scale(Enum.reject(days, &is_nil/1), day_cap)

    days
    |> Enum.zip(month.unpriced_days)
    |> Enum.with_index()
    |> Enum.map(fn {{cost, unpriced}, index} ->
      date = Date.add(first, index)
      bar(date, {cost, unpriced}, day_cap, scale, Date.compare(date, today))
    end)
  end

  defp every_site(%{spent: spent, unpriced_calls: unpriced, cap: nil}),
    do: gettext("{$spent}, no limit", spent: Words.cost(spent, unpriced))

  defp every_site(%{spent: spent, unpriced_calls: unpriced, cap: cap}),
    do: Words.of(spent, unpriced, Money.dollars(cap))

  defp bar(date, {nil, _unpriced}, _cap, _scale, _ahead),
    do: %{h: 6, class: "bg-[#ecebe6]", tone: "ahead", tip: day(date)}

  defp bar(_date, {cost, unpriced}, cap, scale, :eq),
    do: %{
      h: height(cost, scale),
      class: [(over?(cost, cap) && "bg-[#c8546d]") || "bg-[#5b57d6]", "mk-blink"],
      tone: (over?(cost, cap) && "today over") || "today",
      tip: gettext("Today, so far: {$spent}", spent: Words.cost(cost, unpriced))
    }

  defp bar(date, {cost, unpriced}, cap, scale, _past) do
    over? = over?(cost, cap)

    %{
      h: height(cost, scale),
      class: (over? && "bg-[#c8546d]") || "bg-[#b9b6f2]",
      tone: (over? && "over") || "past",
      tip:
        (over? &&
           gettext("{$day}: {$spent}, over the daily limit",
             day: day(date),
             spent: Words.cost(cost, unpriced)
           )) ||
          gettext("{$day}: {$spent}", day: day(date), spent: Words.cost(cost, unpriced))
    }
  end

  defp scale(costs, cap) do
    [cap | costs]
    |> Enum.reject(&is_nil/1)
    |> Enum.max(Decimal, fn -> Decimal.new(0) end)
  end

  defp height(cost, scale) do
    case Decimal.compare(scale, 0) do
      :gt ->
        cost
        |> Decimal.mult(70)
        |> Decimal.div(scale)
        |> Decimal.round(0)
        |> Decimal.to_integer()
        |> max(4)

      _nothing ->
        4
    end
  end

  defp limit_top(%{day_cap: nil}), do: 14

  defp limit_top(%{days: days, day_cap: cap}) do
    scale = scale(Enum.reject(days, &is_nil/1), cap)
    84 - height(cap, scale)
  end

  defp projection(month) do
    case Words.unknown?(month.spent, month.unpriced_calls) do
      true ->
        %{
          text: gettext("Without a price the month cannot be projected"),
          class: "text-[#6f6d68]"
        }

      false ->
        projected(month)
    end
  end

  defp projected(%{projected: projected, cap: cap, last: last}) do
    by = day(last)

    case cap && Decimal.compare(projected, cap) do
      nil ->
        %{
          text:
            gettext("On pace for {$amount} by {$day}", amount: Money.dollars(projected), day: by),
          class: "text-[#6f6d68]"
        }

      :gt ->
        %{
          text:
            gettext("On pace for {$amount} by {$day}, over its budget",
              amount: Money.dollars(projected),
              day: by
            ),
          class: "text-[#a23a52]"
        }

      _within ->
        %{
          text:
            gettext("On track for {$amount} by {$day}", amount: Money.dollars(projected), day: by),
          class: "text-[#177a53]"
        }
    end
  end

  ## Today

  attr(:today, :map, required: true)

  defp today(assigns) do
    today = assigns.today

    assigns =
      assigns
      |> assign(:hours, hour_bars(today))
      |> assign(:rows, spender_rows(today))

    ~H"""
    <div class="mk-in">
      <div class="mt-4 grid grid-cols-[200px_minmax(0,1fr)] items-end gap-[18px] max-[640px]:grid-cols-1">
        <div>
          <div class={label_class()}>{gettext("Today, so far")}</div>
          <div class="mt-[5px] flex items-baseline gap-[7px]">
            <span class={[num_class(), Components.space_font(), "h-10 overflow-hidden"]}>
              <span
                class="mk-tick"
                id={"trust-today-spent-#{:erlang.phash2(@today.spent)}"}
                data-testid="trust-today-spent"
              >
                {Words.cost(@today.spent, @today.unpriced_calls)}
              </span>
            </span>
            <span class={sub()} data-testid="trust-today-cap">
              {(@today.day_cap && gettext("of {$cap}", cap: Money.money(@today.day_cap))) ||
                gettext("no daily limit")}
            </span>
          </div>
          <div
            class={["mt-1 text-[11.5px] font-bold", today_tone(@today)]}
            data-testid="trust-today-note"
          >
            {today_note(@today)}
          </div>
          <.uncounted calls={@today.unpriced_calls} />
        </div>
        <div>
          <div class="relative flex h-[84px] items-end gap-[3px]" data-testid="trust-today-hours">
            <span
              :for={hour <- @hours}
              title={hour.tip}
              class={["flex-[1_1_0] rounded-t-[3px] transition-[height] duration-[600ms]", hour.class]}
              style={"height: #{hour.h}px"}
              data-testid="trust-today-hour"
              data-tone={hour.tone}
            ></span>
          </div>
          <div class={[
            Components.mono_font(),
            "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]"
          ]}>
            <span>00:00</span><span>06:00</span><span>12:00</span><span>18:00</span><span>24:00</span>
          </div>
        </div>
      </div>

      <div class={["mt-4", label_class()]}>{gettext("Where it went today")}</div>
      <div class="mt-2 flex flex-col gap-1" data-testid="trust-today-spenders">
        <.link
          :for={row <- @rows}
          navigate={row.href}
          class="mk-row grid grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)_70px] items-center gap-3 rounded-[10px] px-2 py-[7px] text-inherit no-underline"
          data-testid={row.testid}
        >
          <span class="min-w-0">
            <span class="block truncate text-[12.5px] font-bold text-[#17161a]">{row.name}</span>
            <span class={["block text-[11px]", sub()]}>{row.note}</span>
          </span>
          <span class="h-2 rounded bg-[#f0efea]">
            <span
              class="block h-2 rounded bg-[#5b57d6] transition-[width] duration-[400ms]"
              style={"width: #{row.pct}%"}
            ></span>
          </span>
          <span class={[
            Components.mono_font(),
            "text-right text-[11.5px] font-semibold text-[#17161a]"
          ]}>
            {row.amount}
          </span>
        </.link>
        <p
          :if={@rows == []}
          class={["m-0 px-2 py-3", sub()]}
          data-testid="trust-today-none"
        >
          {(@today.unpriced_calls > 0 && gettext("No price is known for what was called today.")) ||
            gettext("Nothing was spent today yet.")}
        </p>
      </div>
      <p class={["m-0 mt-3.5 text-[11.5px]", sub()]}>
        {gettext(
          "The day ends at midnight in {$zone}. A day that passes its limit holds every run that needs a model until the next day, or until the owner raises it.",
          zone: SiteClock.zone_name(@today.zone)
        )}
      </p>
    </div>
    """
  end

  defp today_note(%{day_cap: nil, hours_left: left}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{No daily limit is set, with 1 hour to go}}\n* {{No daily limit is set, with {$count} hours to go}}",
        count: left
      )

  defp today_note(%{pct: pct, hours_left: left}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$pct}% of the daily limit, with 1 hour to go}}\n* {{{$pct}% of the daily limit, with {$count} hours to go}}",
        count: left,
        pct: round(pct)
      )

  defp today_tone(%{day_cap: nil}), do: "text-[#6f6d68]"
  defp today_tone(%{pct: pct}) when pct >= 100, do: "text-[#a23a52]"
  defp today_tone(%{pct: pct}) when pct >= 80, do: "text-[#8a5a00]"
  defp today_tone(_today), do: "text-[#177a53]"

  # The hour bars: light purple, rose from the hour the day's total passed the daily limit, the
  # current hour blinking (purple while under the limit), an hour to come grey.
  defp hour_bars(%{hours: hours, unpriced_hours: unpriced, hour: now, day_cap: cap}) do
    scale = hours |> Enum.reject(&is_nil/1) |> scale(nil)

    hours
    |> Enum.zip(unpriced)
    |> Enum.with_index()
    |> Enum.map_reduce(Decimal.new(0), fn
      {{nil, _unpriced}, index}, total ->
        {%{h: 5, class: "bg-[#ecebe6]", tone: "ahead", tip: hour_name(index)}, total}

      {{cost, unpriced}, index}, total ->
        total = Decimal.add(total, cost)
        {hour_bar({cost, unpriced}, index, index == now, over?(total, cap), scale), total}
    end)
    |> elem(0)
  end

  defp hour_bar({cost, unpriced}, index, now?, over?, scale) do
    %{
      h: height(cost, scale),
      class: [
        (over? && "bg-[#c8546d]") || (now? && "bg-[#5b57d6]") || "bg-[#b9b6f2]",
        now? && "mk-blink"
      ],
      tone: hour_tone(now?, over?),
      tip: hour_name(index) <> ": " <> Words.cost(cost, unpriced)
    }
  end

  defp hour_tone(true, true), do: "now over"
  defp hour_tone(true, false), do: "now"
  defp hour_tone(false, true), do: "over"
  defp hour_tone(false, false), do: "past"

  defp over?(_cost, nil), do: false
  defp over?(cost, cap), do: Decimal.compare(cost, cap) == :gt

  defp hour_name(index), do: String.pad_leading(Integer.to_string(index), 2, "0") <> ":00"

  defp spender_rows(%{spenders: spenders, rest: rest, spent: spent}) do
    rows =
      Enum.map(spenders, fn spender ->
        %{
          name: spender.name,
          note: runs(spender.runs),
          amount: Money.money(spender.cost),
          pct: Money.pct(spender.cost, positive(spent)),
          href: Routes.workflow_path(spender.id, "trust"),
          testid: "trust-today-spender"
        }
      end)

    case Decimal.compare(rest.cost, 0) do
      :gt ->
        rows ++
          [
            %{
              name: gettext("Everything else"),
              note: runs(rest.runs),
              amount: Money.money(rest.cost),
              pct: Money.pct(rest.cost, positive(spent)),
              href: Routes.workflows_path(),
              testid: "trust-today-rest"
            }
          ]

      _none ->
        rows
    end
  end

  defp runs(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run}}\n* {{{$count} runs}}",
        count: count
      )

  defp positive(value) do
    case Decimal.compare(value, 0) do
      :gt -> value
      _none -> nil
    end
  end

  ## By model

  @doc """
  The note that the models' price list could not be refreshed, with when, whose prices hold until
  then and **Try again**; nothing while its last refresh went well (`MishkaAutomation.Spend.Prices.state/0`).
  """
  attr(:prices, :map, required: true)
  attr(:trying?, :boolean, required: true)
  attr(:site_id, :string, required: true)
  attr(:testid, :string, default: "trust-prices")
  attr(:class, :string, default: "mb-3")

  @spec prices_note(map()) :: Phoenix.LiveView.Rendered.t()
  def prices_note(assigns) do
    ~H"""
    <div
      :if={@prices.failed_at}
      role="status"
      title={When.title(@prices.failed_at, @site_id)}
      class={[
        "flex flex-wrap items-center gap-2.5 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#a23a52]",
        @class
      ]}
      data-testid={@testid}
    >
      <span class="min-w-0 flex-1 basis-60">
        {gettext("The price list could not be refreshed ({$when}).",
          when: When.text(@prices.failed_at, @site_id)
        )}
        {prices_meanwhile(@prices.at, @site_id)}
      </span>
      <button
        type="button"
        phx-click="prices_refresh"
        disabled={@trying?}
        class="mk-b2 h-8 rounded-[10px] border border-[#f0d5dc] bg-white px-3 text-xs font-bold text-[#a23a52] disabled:cursor-default disabled:opacity-60"
        data-testid={@testid <> "-again"}
      >
        {(@trying? && gettext("Trying…")) || gettext("Try again")}
      </button>
    </div>
    """
  end

  defp prices_meanwhile(nil, _site_id),
    do:
      gettext(
        "Until it works, spend uses the prices this version came with, so it can be a little off."
      )

  defp prices_meanwhile(at, site_id),
    do:
      gettext(
        "Until it works, spend uses the prices of the last refresh ({$when}), so it can be a little off.",
        when: When.text(at, site_id)
      )

  attr(:models, :map, required: true)
  attr(:user, :map, required: true)

  defp models(assigns) do
    assigns = assign(assigns, :rows, model_rows(assigns.models))

    ~H"""
    <div class="mk-in">
      <div
        class="mt-4 flex h-3.5 gap-0.5 overflow-hidden rounded-[7px] bg-[#f0efea]"
        data-testid="trust-models-bar"
      >
        <span
          :for={row <- @rows}
          :if={row.flex > 0}
          title={row.name}
          class="block"
          style={"flex: #{row.flex} 1 0; background: #{row.color}"}
        ></span>
      </div>
      <div class="mt-3 flex flex-col gap-1" data-testid="trust-models">
        <button
          :for={row <- @rows}
          type="button"
          phx-click="budget_model"
          phx-value-key={row.key}
          class="mk-row grid w-full cursor-pointer grid-cols-[12px_minmax(0,1.3fr)_minmax(0,1fr)_62px_76px] items-center gap-3 rounded-[10px] max-[640px]:grid-cols-[12px_minmax(0,1fr)_62px_76px] max-[640px]:gap-y-1 border-0 bg-transparent p-2 text-left text-[#1b1a18]"
          data-testid="trust-model"
          data-key={row.key}
        >
          <span class="h-3 w-3 rounded-[3px]" style={"background: #{row.color}"}></span>
          <span class="min-w-0 max-[640px]:col-span-3" data-testid="trust-model-name">
            <span class="block truncate text-[12.5px] font-bold text-[#17161a] max-[640px]:whitespace-normal max-[640px]:[overflow-wrap:anywhere]">
              {row.name}
            </span>
            <span class={["block truncate text-[11px] max-[640px]:whitespace-normal", sub()]}>
              {row.note}
            </span>
          </span>
          <span class={["text-[11.5px] max-[640px]:col-start-2", sub()]}>{row.used}</span>
          <span class={[Components.mono_font(), "text-right text-[11.5px]"]}>{row.share}</span>
          <span class={[
            Components.mono_font(),
            "text-right text-[11.5px] font-semibold text-[#17161a]"
          ]}>
            {row.amount}
          </span>
        </button>
      </div>
      <div class="mt-3.5 flex flex-wrap gap-3.5">
        <.link
          navigate={Routes.settings_path("models")}
          class="text-xs font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="trust-models-settings"
        >
          {gettext("Models and prices")}
        </.link>
        <.link
          :if={SidebarMenu.opens?(@user, "automation.agents")}
          navigate={Routes.agents_path()}
          class="text-xs font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="trust-models-agents"
        >
          {gettext("Coding agents")}
        </.link>
      </div>
    </div>
    """
  end

  @doc """
  What a model's drawer leads to: the coding agents for their part, the models and prices for any
  other. Nothing for a reader who may not open that page.
  """
  attr(:part, :any, required: true, doc: "the pressed part, `part_key/1`")
  attr(:user, :map, required: true)

  def model_action(assigns) do
    {key, path, label} =
      case assigns.part do
        :agent ->
          {"automation.agents", Routes.agents_path(), gettext("Open coding agents")}

        _model ->
          {"automation.settings", Routes.settings_path("models"), gettext("Models and prices")}
      end

    assigns = assign(assigns, key: key, path: path, label: label)

    ~H"""
    <Components.action_button
      :if={@part && SidebarMenu.opens?(@user, @key)}
      variant={:primary}
      navigate={@path}
      data-testid="trust-model-open"
    >
      {@label}
    </Components.action_button>
    """
  end

  @doc """
  The body of a model's drawer: where its spend went this month, by project (the five that spent
  most, then the rest), as `MishkaAutomation.Spend.Budgets.model/4` answers it.
  """
  attr(:model, :map, required: true)

  def model_body(assigns) do
    total =
      Enum.reduce(assigns.model.projects, assigns.model.rest, &Decimal.add(&1.cost, &2))

    assigns = assign(assigns, :total, positive(total))

    ~H"""
    <div class="flex flex-col gap-1" data-testid="trust-model-projects">
      <.link
        :for={project <- @model.projects}
        navigate={Routes.workflows_path(project: project.id)}
        class="mk-row grid grid-cols-[minmax(0,1fr)_minmax(0,1fr)_76px] items-center gap-3 rounded-[10px] px-2 py-[7px] text-inherit no-underline"
        data-testid="trust-model-project"
      >
        <span class="truncate text-[12.5px] font-bold text-[#17161a]">
          {project.name || gettext("A project")}
        </span>
        <span class="h-2 rounded bg-[#f0efea]">
          <span
            class="block h-2 rounded bg-[#5b57d6]"
            style={"width: #{Money.pct(project.cost, @total)}%"}
          ></span>
        </span>
        <span class={[Components.mono_font(), "text-right text-[11.5px] font-semibold"]}>
          {Money.money(project.cost)}
        </span>
      </.link>
      <div
        :if={Decimal.compare(@model.rest, 0) == :gt}
        class="grid grid-cols-[minmax(0,1fr)_76px] items-center gap-3 px-2 py-[7px]"
        data-testid="trust-model-rest"
      >
        <span class={["text-[12.5px] font-semibold", sub()]}>
          {gettext("Not in a project, or the other projects")}
        </span>
        <span class={[Components.mono_font(), "text-right text-[11.5px] font-semibold"]}>
          {Money.money(@model.rest)}
        </span>
      </div>
      <p :if={@total == nil} class={["m-0 px-2 py-3", sub()]} data-testid="trust-model-none">
        {(@model.unpriced_calls > 0 && Words.title(@model.unpriced_calls)) ||
          gettext("Nothing was spent on it this month.")}
      </p>
    </div>
    """
  end

  @doc "The rows of By model, as `MishkaAutomation.Spend.Budgets.models/3` answers its parts."
  @spec model_rows(map()) :: [map()]
  def model_rows(%{parts: parts}) do
    parts
    |> Enum.with_index()
    |> Enum.map(fn {part, index} ->
      %{
        key: key(part.key),
        name: part_name(part),
        note: part_note(part),
        used: used(part),
        share: share(part),
        amount: Words.cost(part.cost, part.unpriced_calls),
        flex: part.cost |> Decimal.round(0) |> Decimal.to_integer() |> max(min_flex(part)),
        color: color(part.kind, index)
      }
    end)
  end

  defp share(part) do
    case Words.unknown?(part.cost, part.unpriced_calls) do
      true -> "—"
      false -> "#{round(part.share)}%"
    end
  end

  defp min_flex(%{cost: cost}) do
    case Decimal.compare(cost, 0) do
      :gt -> 1
      _none -> 0
    end
  end

  defp color(:knowledge, _index), do: "#b7791f"
  defp color(:tool, _index), do: "#1f9d6b"
  defp color(:agent, _index), do: "#17161a"
  defp color(:eval, _index), do: "#3f7cc4"
  defp color(_model, index), do: Enum.at(@colors, rem(index, length(@colors)))

  @doc "The key a model row sends when pressed: `model:<kind>:<provider's id or any>:<model>`, `knowledge`, `tool`, `agent`, `eval` or `other`."
  @spec key(MishkaAutomation.Spend.Budgets.part_key()) :: String.t()
  def key({:model, kind, provider_id, model}), do: "model:#{kind}:#{provider_id}:#{model}"
  def key(kind), do: Atom.to_string(kind)

  @doc "The part a pressed row's key names, or nil for one it does not know."
  @spec part_key(String.t()) :: MishkaAutomation.Spend.Budgets.part_key() | nil
  def part_key("knowledge"), do: :knowledge
  def part_key("tool"), do: :tool
  def part_key("agent"), do: :agent
  def part_key("eval"), do: :eval
  def part_key("other"), do: :other

  def part_key("model:" <> rest) do
    with [kind, provider_id, model] <- String.split(rest, ":", parts: 3),
         {:ok, provider_id} <- provider_id(blank(provider_id)) do
      {:model, blank(kind), provider_id, blank(model)}
    else
      _not_a_model -> nil
    end
  end

  def part_key(_unknown), do: nil

  defp provider_id(nil), do: {:ok, nil}
  defp provider_id("any"), do: {:ok, :any}
  defp provider_id(id), do: Ecto.UUID.cast(id)

  defp blank(""), do: nil
  defp blank(value), do: value

  @doc ~s(What a part of By model is called: the model's name in the price list, "Knowledge", "Tools that cost money", "Coding agents", "Evals".)
  @spec part_name(map()) :: String.t()
  def part_name(%{kind: :knowledge}), do: gettext("Knowledge")
  def part_name(%{kind: :tool}), do: gettext("Tools that cost money")
  def part_name(%{kind: :agent}), do: gettext("Coding agents")
  def part_name(%{kind: :eval}), do: gettext("Evals")
  def part_name(%{kind: :other}), do: gettext("Other models")

  def part_name(%{provider: provider, model: model}) do
    case model && LLMDB.model({provider, model}) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _unknown -> model || gettext("A model")
    end
  end

  defp part_note(%{kind: :knowledge}), do: gettext("Embedding its notes and ranking its hits")
  defp part_note(%{kind: :tool}), do: gettext("Search, fetch and outside services")
  defp part_note(%{kind: :agent}), do: gettext("Coding agents on the server")
  defp part_note(%{kind: :eval}), do: gettext("Trying the examples of the workflows")
  defp part_note(%{kind: :other}), do: gettext("The models with less spend")

  # A model's line says whose it is first: two providers of one kind may serve the same model.
  defp part_note(%{provider_id: id} = part) when is_binary(id),
    do: [provider_name(part), part |> Map.delete(:provider_id) |> part_note()] |> Enum.join(" · ")

  defp part_note(%{jobs: [_job | _more] = jobs, fallback_of: [_other | _others] = others}),
    do:
      gettext("{$jobs} · the fallback of {$others}",
        jobs: job_names(jobs),
        others: job_names(others)
      )

  defp part_note(%{jobs: [_job | _more] = jobs}), do: job_names(jobs)

  defp part_note(%{fallback_of: [_job | _more] = jobs}),
    do: gettext("The fallback of {$jobs}", jobs: job_names(jobs))

  defp part_note(_model), do: gettext("No job uses it now")

  defp provider_name(%{provider_name: name}) when is_binary(name), do: name
  defp provider_name(_gone), do: gettext("A provider that was removed")

  # The jobs in the order Settings lists them, by their names; one whose plugin is gone, by its key.
  defp job_names(keys) do
    known = for module <- Plugins.all(:model_jobs), do: {Plugins.key(module), module.info().label}
    gone = keys -- Enum.map(known, &elem(&1, 0))

    known
    |> Enum.filter(fn {key, _label} -> key in keys end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.concat(gone)
    |> Enum.join(", ")
  end

  defp used(%{kind: :agent, calls: calls}),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 job}}\n* {{{$count} jobs}}",
        count: calls
      )

  defp used(%{calls: calls}),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 call}}\n* {{{$count} calls}}",
        count: calls
      )

  defp day(date), do: Localized.date(date, :MMMd)
end
