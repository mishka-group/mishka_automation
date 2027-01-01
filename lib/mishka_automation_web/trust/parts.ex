# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Parts do
  @moduledoc """
  The blocks of Autonomy levels (#168) that are not tables, on its one page: the ladder (the four
  levels, how many workflows stand on each, how many ask to climb each step, the share strip and
  the site's rule), the jump bar, the head of History (the last 30 days and each kind's count), How levels work (what each level
  lets each kind of step do, this month's calls, and the risk classes that always need a person)
  and its drawer, and a rule's drawer. Requests, History and Never allowed are gervaz tables with
  their own templates (`MishkaAutomationWeb.Templates.TrustRequestRows`, which draws Requests'
  filter bar too, `TrustHistoryRows`, `TrustRuleRows`); a request's panel is `MishkaAutomationWeb.Trust.Decide`'s; the graphs are
  `MishkaAutomationWeb.Trust.Charts`.

  Every number is a link to what it counts: a level to the Workflows kept to it, a move to
  Requests kept to it, a kind to History kept to it. While a part reads for the first
  time it shows one grey shape in place of its numbers, never a word.

  ## Test ids

    * the ladder: `trust-levels`, `trust-level-<n>` (a link to the level's workflows),
      `trust-level-<n>-count`, `trust-move-<n>` (the requests from level n, with `data-count`),
      `trust-share`, `trust-rule-line`, `trust-rule-change`, `trust-asking`,
      `trust-chip-raised`, `trust-chip-dropped`, `trust-levels-skeleton`
    * the jump bar: `trust-tabs`, `trust-tab-<tab>` (with `aria-current` on the one the address
      names); each part is `trust-tab-<tab>-panel`
    * History: `trust-history-30` (`trust-history-30-<raised|dropped|refused>`), `trust-history-chips`
      (each `trust-history-chip-<kind>` with `data-count`), `trust-history-30-skeleton`
    * How levels work: `trust-matrix`, `trust-kind` (each kind's row, with `data-key`),
      `trust-kind-month`, `trust-kind-bar`, `trust-risks`, `trust-risk` (each risk class, with
      `data-key`), `trust-risk-asked`
    * its drawer: `trust-drawer-kind`, `trust-drawer-kind-month`, `trust-drawer-risk`,
      `trust-drawer-risk-asked`
    * a rule's drawer: `trust-drawer-rule`, `trust-rule-hits`, `trust-rule-lift`
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{BlockRule, PlainWords}
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaAutomationWeb.Trust.{Cells, Charts, Page}
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.AsyncResult

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @muted "text-xs font-medium text-[#6f6d68]"
  @text "m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]"
  @pill "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold no-underline"
  @chip "mk-b2 inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] border px-3 py-1.5 text-[11.5px] font-semibold no-underline"

  @tiles %{
    ok: "bg-[#e9f6ef] text-[#177a53]",
    blue: "bg-[#eef1fb] text-[#3d55b8]",
    warn: "bg-[#fbf0e3] text-[#8a5a00]",
    bad: "bg-[#fbeef1] text-[#a23a52]",
    info: "bg-[#eeedfb] text-[#4f4bcc]"
  }

  @cells %{
    run: "bg-[#e8f5ee] text-[#177a53]",
    wait: "bg-[#fdf3dc] text-[#8a5a00]",
    unsure:
      "bg-[#fdf3dc] text-[#8a5a00] bg-[repeating-linear-gradient(135deg,transparent_0_5px,rgba(224,162,58,0.16)_5px_10px)]",
    after: "bg-[#17161a] text-white"
  }

  @heights %{
    1 => "min-[981px]:min-h-[196px]",
    2 => "min-[981px]:min-h-[220px]",
    3 => "min-[981px]:min-h-[244px]",
    4 => "min-[981px]:min-h-[268px]"
  }

  @tabs ~w(requests budgets history levels never)

  defp card, do: @card
  defp title_class, do: @title
  defp muted, do: @muted
  defp text_class, do: @text
  defp pill, do: @pill
  defp chip, do: @chip
  defp tile(tone), do: Map.fetch!(@tiles, tone)
  defp cell_class(cell), do: Map.fetch!(@cells, cell)
  defp height(level), do: Map.fetch!(@heights, level)
  defp dim(4), do: "text-[#b3b0a8]"
  defp dim(_level), do: "text-[#5c5a54]"

  @doc "The parts of the page, in their order: each a section the jump bar and `?tab=` reach."
  @spec tabs() :: [String.t()]
  def tabs, do: @tabs

  @doc "The id of a part's section, the `#hash` its address carries so the browser scrolls to it."
  @spec part_id(String.t()) :: String.t()
  def part_id(tab), do: "trust-tab-#{tab}-panel"

  @doc "The words of one cell of How levels work, true to what the engine does today."
  @spec cell_word(:run | :wait | :unsure | :after) :: String.t()
  def cell_word(:run), do: gettext("Runs")
  def cell_word(:wait), do: gettext("Waits")
  def cell_word(:unsure), do: gettext("Waits, for now")
  def cell_word(:after), do: gettext("Runs, reports after")

  @doc "What a cell's title says when the reader points at it."
  @spec cell_title(:run | :wait | :unsure | :after) :: String.t()
  def cell_title(:unsure),
    do:
      gettext(
        "It would wait only when unsure. Nothing can say how sure a step is yet, so it waits for a person until a confidence plugin answers."
      )

  def cell_title(cell), do: cell_word(cell)

  ## The ladder

  # The head while it is not read yet.
  @unread %{ladder: %{}, bots: %{}, moves: %{}, asking: nil, history: %{counts: %{}}}

  @doc """
  The ladder: the four levels rising, each a link to the Workflows kept to it with how many
  workflows stand on it and their share, how many bots do once the site has one, an arrow between
  two levels with how many ask to climb it (a link to Requests kept to that move), the share strip, this month's
  raises and drops by themselves, and the site's rule to go up, with the button that changes it
  (`MishkaAutomationWeb.Trust.SiteRule`) for a reader who may (`change?`). `head` is the `AsyncResult`
  of `MishkaAutomationWeb.Trust.Page.head/2`, `rule` the site's
  (`MishkaAutomation.Workflow.Trust.rule/1`).
  """
  attr(:head, AsyncResult, required: true)
  attr(:rule, :map, required: true)
  attr(:change?, :boolean, default: false)

  def levels(assigns) do
    head = assigns.head.result || @unread

    assigns =
      assign(assigns,
        ladder: head.ladder,
        total: head.ladder |> Map.values() |> Enum.sum(),
        bots: head.bots,
        all_bots: head.bots |> Map.values() |> Enum.sum(),
        read?: assigns.head.result != nil,
        moves: head.moves,
        asking: head.asking,
        month: head.history.counts
      )

    ~H"""
    <section
      id="trust-tab-levels-head"
      class={[card(), "flex flex-col gap-4 px-5 py-[18px]"]}
      data-testid="trust-levels"
    >
      <div class="flex flex-wrap items-start justify-between gap-3">
        <div class="min-w-0 flex-[1_1_320px]">
          <h2 class={[title_class(), Components.space_font()]}>{gettext("The ladder")}</h2>
          <p :if={!@read?} class={["m-0 mt-[3px]", muted()]}>
            {gettext(
              "Every workflow by the level it holds today. Press a level to see its workflows, an arrow to see who asks to climb."
            )}
          </p>
          <p :if={@read? and @all_bots > 0} class={["m-0 mt-[3px]", muted()]}>
            {gettext(
              "{$workflows} and {$bots}, by the level they hold today. Press a level to see its workflows, an arrow to see who asks to climb.",
              workflows: workflows(@total),
              bots: bots(@all_bots)
            )}
          </p>
          <p :if={@read? and @all_bots == 0} class={["m-0 mt-[3px]", muted()]}>
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 workflow by the level it holds today. Press a level to see its workflows, an arrow to see who asks to climb.}}\n* {{{$count} workflows by the level they hold today. Press a level to see its workflows, an arrow to see who asks to climb.}}",
              count: @total
            )}
          </p>
        </div>
        <div :if={@read?} class="flex flex-wrap gap-1.5">
          <.link
            patch={Routes.trust_path(kind: "raised", tab: "history")}
            class={[chip(), "border-[#c6e6d3] bg-[#e8f5ee] text-[#177a53]"]}
            data-testid="trust-chip-raised"
          >
            <b class="font-extrabold">{Localized.number(Map.get(@month, :raised_month, 0))}</b>
            {gettext("raised this month")}
          </.link>
          <.link
            patch={Routes.trust_path(by_itself: "this_month", kind: "dropped", tab: "history")}
            class={[chip(), "border-[#f0d5dc] bg-[#fbeef1] text-[#a23a52]"]}
            data-testid="trust-chip-dropped"
          >
            <b class="font-extrabold">{Localized.number(Map.get(@month, :dropped_alone_month, 0))}</b>
            {gettext("dropped by themselves this month")}
          </.link>
          <.link
            patch={Routes.trust_path(tab: "requests")}
            class={[chip(), "border-[#f2dfb4] bg-[#fdf3dc] text-[#8a5a00]"]}
            data-testid="trust-asking"
          >
            {asking_text(@asking)}
          </.link>
        </div>
      </div>

      <div
        :if={@head.failed}
        role="alert"
        class="flex flex-wrap items-center justify-between gap-3 rounded-[13px] border border-[#f0d5dc] bg-[#fdf8f8] px-4 py-2.5 text-[12.5px] font-semibold text-[#a23a52]"
        data-testid="panel-head-error"
      >
        {gettext("The levels could not be counted.")}
        <button
          type="button"
          phx-click="panel_retry"
          phx-value-key="head"
          class="h-8 rounded-[9px] border border-[#ecebe6] bg-white px-3 text-[12px] font-bold text-[#3a382f]"
          data-testid="panel-head-retry"
        >
          {gettext("Try again")}
        </button>
      </div>

      <div class="grid grid-cols-4 items-end gap-x-11 gap-y-3 max-[980px]:grid-cols-2 max-[980px]:gap-x-3">
        <div :for={level <- 1..4} class="relative">
          <.link
            navigate={Routes.workflows_path(level: level)}
            title={gettext("Show the workflows at level {$n}", n: level)}
            class={[
              "mk-card flex flex-col rounded-2xl border px-4 py-4 no-underline",
              level_box(level),
              height(level)
            ]}
            data-testid={"trust-level-#{level}"}
          >
            <span class="flex items-center justify-between gap-2">
              <span class={[Components.mono_font(), "text-[11px] font-semibold", dim(level)]}>
                {gettext("LEVEL {$n}", n: level)}
              </span>
              <.stair level={level} />
            </span>
            <span class={["mt-1.5 text-[17px] font-semibold", Components.space_font()]}>
              {Page.level_name(level)}
            </span>
            <span class="mt-0.5 text-xs font-bold">{Design.level(level).rule}</span>
            <span class={["mt-1 text-xs leading-[1.5] font-medium max-[640px]:hidden", dim(level)]}>
              {Page.level_text(level)}
            </span>
            <span
              class="mt-auto flex flex-wrap items-baseline gap-x-2 gap-y-0.5 pt-3"
              data-testid={"trust-level-#{level}-figures"}
            >
              <span
                :if={!@read?}
                class="mk-skel inline-block h-7 w-16 rounded-[8px]"
                data-testid="trust-levels-skeleton"
              ></span>
              <span
                :if={@read?}
                class={["text-[28px] font-semibold tracking-[-0.02em]", Components.space_font()]}
                data-testid={"trust-level-#{level}-count"}
              >
                {Localized.number(Map.get(@ladder, level, 0))}
              </span>
              <span :if={@read?} class={["text-[11.5px] font-semibold", dim(level)]}>
                {gettext(".input {$count :number}\n.match $count\none {{workflow}}\n* {{workflows}}",
                  count: Map.get(@ladder, level, 0)
                )}
                <span
                  :if={@all_bots > 0}
                  class="block"
                  data-testid={"trust-level-#{level}-bots"}
                >
                  {bots(Map.get(@bots, level, 0))}
                </span>
              </span>
              <span :if={@read?} class={["ml-auto text-[11.5px] font-bold", dim(level)]}>
                {share(Map.get(@ladder, level, 0), @total)}
              </span>
            </span>
          </.link>
          <.link
            :if={level < 4 and @read?}
            patch={Routes.trust_path(move: level, tab: "requests")}
            title={
              gettext("Show the requests to go from level {$from} to {$to}",
                from: level,
                to: level + 1
              )
            }
            class="mk-btn absolute top-2 -right-[48px] z-[1] flex w-[52px] flex-col items-center rounded-[11px] border border-[#ecebe6] bg-white px-1 py-1.5 text-center no-underline shadow-[0_3px_10px_rgba(30,28,24,0.08)] max-[980px]:hidden"
            data-testid={"trust-move-#{level}"}
            data-count={Map.get(@moves, level, 0)}
          >
            <svg width="22" height="15" viewBox="0 0 26 18" aria-hidden="true" class="text-[#6d69e6]">
              <path
                d="M2 15 C 9 15, 12 4, 22 4"
                fill="none"
                stroke="currentColor"
                stroke-width="1.8"
                stroke-linecap="round"
              />
              <path
                d="M17 1.5 L22.5 4 L19 8.5"
                fill="none"
                stroke="currentColor"
                stroke-width="1.8"
                stroke-linecap="round"
                stroke-linejoin="round"
              />
            </svg>
            <b class="text-[13px] font-extrabold text-[#17161a]">
              {Localized.number(Map.get(@moves, level, 0))}
            </b>
            <span class="text-[9.5px] font-semibold text-[#8a877f]">
              {gettext("ask {$from}→{$to}", from: level, to: level + 1)}
            </span>
          </.link>
        </div>
      </div>

      <div :if={@read?} class="hidden flex-wrap gap-1.5 max-[980px]:flex">
        <.link
          :for={level <- 1..3}
          patch={Routes.trust_path(move: level, tab: "requests")}
          class={[chip(), "border-[#ecebe6] bg-white text-[#3a382f]"]}
          data-testid={"trust-move-#{level}-phone"}
        >
          <Cells.move_chips from={level} to={level + 1} />
          <b class="font-extrabold">{Localized.number(Map.get(@moves, level, 0))}</b>
        </.link>
      </div>

      <div
        :if={@read?}
        class="flex h-2.5 gap-0.5 overflow-hidden rounded-full bg-[#efede7]"
        role="img"
        aria-label={share_label(@ladder)}
        data-testid="trust-share"
      >
        <span
          :for={level <- 1..4}
          :if={Map.get(@ladder, level, 0) > 0}
          class={["block h-full", Design.level(level).dot]}
          style={"flex: #{Map.get(@ladder, level, 0)} 0 0"}
          title={gettext("Level {$n}: {$count}", n: level, count: Map.get(@ladder, level, 0))}
        ></span>
      </div>

      <div
        class="flex flex-wrap items-center gap-1.5 border-t border-[#f0efea] pt-3.5"
        data-testid="trust-rule-line"
      >
        <span class="mr-1 text-[11.5px] font-bold text-[#3a382f]">{gettext("The rule to go up")}</span>
        <.rule_chip :for={{count, words} <- up_parts(@rule)} count={count} words={words} />
        <span class="mr-1 ml-2 text-[11.5px] font-bold text-[#3a382f] max-[640px]:ml-0">
          {gettext("What drops a level")}
        </span>
        <.rule_chip :for={{count, words} <- drop_parts(@rule)} count={count} words={words} drops />
        <button
          :if={@change?}
          type="button"
          phx-click="rule_settings"
          class="ml-auto cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc] underline-offset-2 hover:underline"
          data-testid="trust-rule-change"
        >
          {gettext("Change the rule")}
        </button>
      </div>
    </section>
    """
  end

  defp level_box(level) do
    entry = Design.level(level)

    case level do
      4 -> ["border-[#17161a] text-white", Components.dark_block_class()]
      _lighter -> [entry.bg, entry.border, "text-[#17161a]"]
    end
  end

  defp share(_count, 0), do: "0%"
  defp share(count, total), do: "#{round(count * 100 / total)}%"

  defp workflows(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  defp bots(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 bot}}\n* {{{$count} bots}}",
        count: count
      )

  defp share_label(ladder) do
    ladder
    |> Enum.sort()
    |> Enum.map_join(", ", fn {level, count} ->
      gettext("level {$n}: {$count}", n: level, count: count)
    end)
  end

  defp asking_text(0), do: gettext("Nobody asks to go up.")

  defp asking_text(count) when is_integer(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow asks to go up.}}\n* {{{$count} workflows ask to go up.}}",
        count: count
      )

  defp asking_text(_unread), do: ""

  defp up_parts(rule) do
    [
      {rule.runs, gettext("runs at the level")},
      {rule.in_a_row, gettext("in a row finished well")},
      {rule.spread_days, gettext("days or more")},
      {0, gettext("failed in {$days} days", days: rule.days)},
      {rule.request_days, gettext("days, then a request closes")}
    ]
  end

  defp drop_parts(rule) do
    [
      {rule.drop_after, gettext("failed runs in a row")},
      {rule.drop_checks, gettext("runs in a row held by a check")}
    ]
  end

  attr(:count, :integer, required: true)
  attr(:words, :string, required: true)
  attr(:drops, :boolean, default: false)

  defp rule_chip(assigns) do
    ~H"""
    <span class={[
      "rounded-[8px] border px-2 py-1 text-[11.5px] font-medium",
      (@drops && "border-[#f0d5dc] bg-[#fdf8f8] text-[#a23a52]") ||
        "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
    ]}>
      <b class="font-extrabold">{Localized.number(@count)}</b> {@words}
    </span>
    """
  end

  attr(:level, :integer, required: true)

  defp stair(assigns) do
    ~H"""
    <svg width="22" height="14" viewBox="0 0 22 14" aria-hidden="true">
      <rect
        :for={step <- 0..3}
        x={step * 6}
        y={14 - (5 + step * 3)}
        width="4"
        height={5 + step * 3}
        rx="1"
        class={stair_class(step < @level, @level)}
      />
    </svg>
    """
  end

  defp stair_class(true, 4), do: "fill-white"
  defp stair_class(false, 4), do: "fill-white/25"
  defp stair_class(true, _level), do: "fill-[#17161a]/70"
  defp stair_class(false, _level), do: "fill-[#17161a]/15"

  ## The jump bar

  @doc """
  The jump bar, sticky under the admin's top bar: each part of the page a patch of its address
  (`?tab=`) with the part's section as its `#hash`, which LiveView scrolls to the top of the
  page. `tab` is the part the address names, if any; Budgets is left out for a person who
  cannot read the spend (`budgets` false).
  """
  attr(:tab, :string, default: nil)
  attr(:asking, :any, default: nil)
  attr(:budgets, :boolean, default: true)

  def tab_bar(assigns) do
    ~H"""
    <nav
      aria-label={gettext("Parts of Autonomy levels")}
      class="sticky top-0 z-30 -mx-1 flex gap-1 overflow-x-auto rounded-[13px] border border-[#ecebe6] bg-white/90 p-1 backdrop-blur [scrollbar-width:none] max-[640px]:pe-6 max-[640px]:[mask-image:linear-gradient(to_right,#000_calc(100%-24px),transparent)] [&::-webkit-scrollbar]:hidden"
      data-testid="trust-tabs"
    >
      <.link
        :for={tab <- tabs()}
        :if={@budgets or tab != "budgets"}
        patch={Routes.trust_path(tab: tab) <> "#" <> part_id(tab)}
        aria-current={@tab == tab && "location"}
        class={[
          "flex min-h-9 flex-none items-center whitespace-nowrap rounded-[10px] px-3 py-2 text-[12.5px] font-bold no-underline max-[640px]:min-h-11",
          (@tab == tab && "bg-[#f2f1fc] text-[#4f4bcc]") ||
            "text-[#5c5a54] hover:bg-[#f7f6f3] hover:text-[#17161a]"
        ]}
        data-testid={"trust-tab-#{tab}"}
      >
        {tab_name(tab)}
        <span
          :if={tab == "requests" and is_integer(@asking) and @asking > 0}
          class="ml-1 rounded-[10px] bg-[#fdf3dc] px-1.5 py-px text-[11px] text-[#8a5a00]"
        >
          {Localized.number(@asking)}
        </span>
      </.link>
    </nav>
    """
  end

  @doc "A part's name."
  @spec tab_name(String.t()) :: String.t()
  def tab_name("requests"), do: gettext("Requests")
  def tab_name("budgets"), do: gettext("Budgets")
  def tab_name("history"), do: gettext("History")
  def tab_name("levels"), do: gettext("How levels work")
  def tab_name("never"), do: gettext("Never allowed")

  ## History

  @doc """
  The head of History: the last 30 days, raises, drops and refusals each a big number with its
  sparkline (a link to History kept to that kind) beside the graph of the days
  (`MishkaAutomationWeb.Trust.Charts.days/1`), then each kind with its count, a link that keeps
  History to it. `head` is the `AsyncResult` of `MishkaAutomationWeb.Trust.Page.head/2`, `kind`
  the kind the address keeps History to.
  """
  attr(:head, AsyncResult, required: true)
  attr(:kind, :string, default: nil)

  def history_head(assigns) do
    history = assigns.head.result && assigns.head.result.history

    assigns =
      assign(assigns,
        history: history,
        sums: history && sums(history.days),
        kinds: MishkaAutomation.Resources.Fragments.LevelChangeTable.kinds()
      )

    ~H"""
    <div class="flex flex-col gap-3.5 px-5">
      <div
        :if={!@history}
        class="grid grid-cols-[220px_1fr] gap-4 max-[980px]:grid-cols-1"
        data-testid="trust-history-30-skeleton"
      >
        <span class="mk-skel block h-[150px] rounded-[12px]"></span>
        <span class="mk-skel block h-[150px] rounded-[12px]"></span>
      </div>
      <div
        :if={@history}
        class="grid grid-cols-[220px_minmax(0,1fr)] items-stretch gap-4 rounded-[14px] border border-[#f0efea] bg-[#fcfbf9] p-3.5 max-[980px]:grid-cols-1"
        data-testid="trust-history-30"
      >
        <div class="flex flex-col gap-2">
          <span class={[Components.mono_font(), "text-[10.5px] font-bold text-[#8a877f]"]}>
            {gettext("LAST 30 DAYS")}
          </span>
          <.link
            :for={
              {key, words, color, text} <- [
                {"raised", gettext("raised"), "#1f9d6b", "text-[#177a53]"},
                {"dropped", gettext("lowered"), "#c8546d", "text-[#a23a52]"},
                {"refused", gettext("refused"), "#e0a23a", "text-[#8a5a00]"}
              ]
            }
            patch={Routes.trust_path(kind: key, tab: "history")}
            class="mk-b2 flex items-center gap-2.5 rounded-[11px] border border-transparent px-2 py-1 no-underline"
            data-testid={"trust-history-30-#{key}"}
          >
            <b class={["w-10 text-[22px] font-semibold", Components.space_font(), text]}>
              {Localized.number(Map.fetch!(@sums, String.to_existing_atom(key)))}
            </b>
            <span class="w-[52px] text-[11.5px] font-semibold text-[#5c5a54]">{words}</span>
            <Charts.spark
              values={Enum.map(@history.days, &Map.fetch!(&1, String.to_existing_atom(key)))}
              color={color}
              width={96}
              height={26}
            />
          </.link>
        </div>
        <div class="min-w-0">
          <Charts.days days={@history.days} />
          <div class="mt-1 flex flex-wrap gap-3 text-[10.5px] font-semibold text-[#6f6d68]">
            <span class="inline-flex items-center gap-1">
              <i class="inline-block h-2 w-2 rounded-[2px] bg-[#1f9d6b]"></i> {gettext(
                "raised, above the line"
              )}
            </span>
            <span class="inline-flex items-center gap-1">
              <i class="inline-block h-2 w-2 rounded-[2px] bg-[#c8546d]"></i> {gettext(
                "lowered, below it"
              )}
            </span>
            <span class="inline-flex items-center gap-1">
              <i class="inline-block h-2 w-2 rounded-full bg-[#e0a23a]"></i> {gettext("refused")}
            </span>
          </div>
        </div>
      </div>
      <div :if={@history} class="flex flex-wrap gap-1.5" data-testid="trust-history-chips">
        <.link
          patch={Routes.trust_path(tab: "history")}
          aria-current={is_nil(@kind) && "true"}
          class={kind_chip(is_nil(@kind))}
          data-testid="trust-history-chip-all"
          data-count={@history.counts.all}
        >
          {gettext("Everything")}
          <em class="not-italic opacity-70">{Localized.number(@history.counts.all)}</em>
        </.link>
        <.link
          :for={kind <- @kinds}
          patch={Routes.trust_path(kind: kind, tab: "history")}
          aria-current={@kind == kind && "true"}
          class={kind_chip(@kind == kind)}
          data-testid={"trust-history-chip-#{kind}"}
          data-count={Map.get(@history.counts, String.to_existing_atom(kind), 0)}
        >
          {MishkaAutomationWeb.Trust.History.kind_name(kind)}
          <em class="not-italic opacity-70">
            {Localized.number(Map.get(@history.counts, String.to_existing_atom(kind), 0))}
          </em>
        </.link>
      </div>
    </div>
    """
  end

  defp sums(days) do
    for key <- [:raised, :dropped, :refused],
        into: %{},
        do: {key, Enum.sum_by(days, &Map.fetch!(&1, key))}
  end

  defp kind_chip(true),
    do:
      "inline-flex items-center gap-1.5 rounded-[20px] border border-[#b9b6f5] bg-[#f2f1fc] px-3 py-1 text-[11.5px] font-bold text-[#3b37a8] no-underline"

  defp kind_chip(false),
    do:
      "mk-b2 inline-flex items-center gap-1.5 rounded-[20px] border border-[#ecebe6] bg-white px-3 py-1 text-[11.5px] font-semibold text-[#3a382f] no-underline"

  ## How levels work

  @doc """
  How levels work: each kind of step at each level as the engine's gate obeys it
  (`MishkaAutomationWeb.Trust.Rules.kinds/0`) with this month's calls under it as a bar (asked a
  person first, refused, the rest), and the risk classes the plugins bring, which always need a
  person (`MishkaAutomationWeb.Trust.Rules.risks/0`). `month` is the `AsyncResult` of this
  month's numbers (`MishkaAutomationWeb.Trust.Rules.month/2`). A row opens its drawer. The last row says what
  a failed check does at every level, with the site's `rule` (`MishkaAutomation.Workflow.Trust.rule/1`).
  """
  attr(:kinds, :list, required: true)
  attr(:risks, :list, required: true)
  attr(:month, AsyncResult, required: true)
  attr(:rule, :map, required: true)

  def matrix(assigns) do
    ~H"""
    <div class="flex flex-col gap-3">
      <div data-testid="trust-matrix">
        <div class="grid grid-cols-[minmax(0,1.5fr)_repeat(4,minmax(0,1fr))] gap-1.5 px-1.5 pb-1.5 text-[11px] font-bold text-[#5c5a54] max-[640px]:grid-cols-4">
          <span class="max-[640px]:hidden">{gettext("Kind of step")}</span>
          <span :for={level <- 1..4} class="flex justify-center" title={Page.level_name(level)}>
            <Cells.level_chip level={level} />
          </span>
        </div>
        <div class="flex flex-col gap-1">
          <button
            :for={kind <- @kinds}
            type="button"
            phx-click="open"
            phx-value-what="kind"
            phx-value-key={kind.key}
            class="mk-row grid w-full cursor-pointer grid-cols-[minmax(0,1.5fr)_repeat(4,minmax(0,1fr))] items-stretch gap-1.5 rounded-xl border-0 bg-transparent px-1.5 py-1 text-left text-[#1b1a18] max-[640px]:grid-cols-4"
            data-testid="trust-kind"
            data-key={kind.key}
          >
            <span class="flex min-w-0 flex-col gap-1 max-[640px]:col-span-4 max-[640px]:pt-1.5">
              <span class="flex min-w-0 items-center gap-2">
                <span class={[
                  "flex h-6 w-6 flex-none items-center justify-center rounded-[7px]",
                  tile(kind.tone)
                ]}>
                  <Components.glyph name={kind.icon} size={12} />
                </span>
                <span class="min-w-0">
                  <span class="block text-[12.5px] leading-[1.3] font-bold text-[#17161a]">
                    {kind.name}
                  </span>
                  <span class="block text-[10.5px] leading-[1.35] font-medium text-[#8a877f]">
                    {kind.eg}
                  </span>
                </span>
              </span>
              <.kind_bar month={@month} key={kind.key} />
              <span
                class="block text-[10.5px] font-medium text-[#8b8983]"
                data-testid="trust-kind-month"
              >
                {month_of(@month, :kinds, kind.key)}
              </span>
            </span>
            <span
              :for={cell <- kind.cells}
              title={cell_title(cell)}
              class={[
                "flex min-h-9 items-center justify-center rounded-[9px] px-1 text-center text-[10.5px] leading-[1.25] font-bold",
                cell_class(cell)
              ]}
            >
              {cell_word(cell)}
            </span>
          </button>
          <div
            class="grid grid-cols-[minmax(0,1.5fr)_repeat(4,minmax(0,1fr))] items-stretch gap-1.5 px-1.5 py-1 max-[640px]:grid-cols-4"
            data-testid="trust-after-check"
          >
            <span class="flex min-w-0 items-center gap-2 max-[640px]:col-span-4 max-[640px]:pt-1.5">
              <span class={[
                "flex h-6 w-6 flex-none items-center justify-center rounded-[7px]",
                tile(:bad)
              ]}>
                <Components.glyph name="shield" size={12} />
              </span>
              <span class="min-w-0">
                <span class="block text-[12.5px] leading-[1.3] font-bold text-[#17161a]">
                  {gettext("After a failed check")}
                </span>
                <span class="block text-[10.5px] font-medium text-[#8a877f]">
                  {gettext(
                    ".input {$n :number}\n.match $n\none {{it drops a level at once}}\n* {{after {$n} runs in a row it drops a level}}",
                    n: @rule.drop_checks
                  )}
                </span>
              </span>
            </span>
            <span
              :for={_level <- 1..4}
              class={[
                "flex min-h-9 items-center justify-center rounded-[9px] px-1 text-center text-[10.5px] leading-[1.25] font-bold",
                cell_class(:wait)
              ]}
            >
              {cell_word(:wait)}
            </span>
          </div>
        </div>
      </div>

      <div
        class="flex flex-col gap-2 border-t border-[#f0efea] pt-3"
        data-testid="trust-risks"
      >
        <span class="flex flex-wrap items-baseline gap-x-2">
          <b class="text-[12.5px] font-bold text-[#17161a]">{gettext("Always needs a person")}</b>
          <span class="text-[11px] font-medium text-[#8a877f]">
            {gettext("risk classes wait for a person at every level · cards this month")}
          </span>
        </span>
        <p :if={@risks == []} class={text_class()}>
          {gettext("No plugin brings a risk class yet.")}
        </p>
        <div class="flex flex-wrap gap-1.5">
          <button
            :for={risk <- @risks}
            type="button"
            phx-click="open"
            phx-value-what="risk"
            phx-value-key={risk.key}
            class={[pill(), "mk-b2 cursor-pointer border border-[#f0d5dc] bg-white text-[#a23a52]"]}
            data-testid="trust-risk"
            data-key={risk.key}
          >
            <Components.glyph name="key" size={11} stroke="2" />
            {risk.name}
            <span class="font-semibold text-[#6f6d68]" data-testid="trust-risk-asked">
              {asked_of(@month, risk.key)}
            </span>
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr(:month, AsyncResult, required: true)
  attr(:key, :string, required: true)

  defp kind_bar(%{month: %AsyncResult{ok?: true, result: %{numbers: numbers}}} = assigns) do
    numbers = Map.get(numbers, assigns.key, %{calls: 0, asked: 0, refused: 0})

    assigns =
      assign(assigns,
        numbers: numbers,
        rest: max(numbers.calls - numbers.asked - numbers.refused, 0)
      )

    ~H"""
    <span
      class="flex h-1.5 gap-px overflow-hidden rounded-full bg-[#efede7]"
      aria-hidden="true"
      data-testid="trust-kind-bar"
    >
      <span
        :if={@numbers.asked > 0}
        class="block h-full bg-[#e0a23a]"
        style={"flex: #{@numbers.asked} 0 0"}
      ></span>
      <span
        :if={@numbers.refused > 0}
        class="block h-full min-w-[3px] bg-[#c8546d]"
        style={"flex: #{@numbers.refused} 0 0"}
      ></span>
      <span :if={@rest > 0} class="block h-full bg-[#8b87ea]" style={"flex: #{@rest} 0 0"}></span>
    </span>
    """
  end

  defp kind_bar(%{month: %AsyncResult{loading: loading}} = assigns)
       when loading not in [nil, false] do
    ~H"""
    <span class="mk-skel block h-1.5 rounded-full"></span>
    """
  end

  defp kind_bar(assigns), do: ~H""

  defp month_of(%AsyncResult{ok?: true, result: %{kinds: kinds}}, :kinds, key),
    do: Map.get(kinds, key, "")

  defp month_of(%AsyncResult{failed: failed}, _part, _key) when failed not in [nil, false],
    do: gettext("This month's numbers could not be read.")

  defp month_of(_month, _part, _key), do: gettext("Counting this month…")

  defp asked_of(%AsyncResult{ok?: true, result: %{risks: risks}}, key),
    do: asked_text(Map.get(risks, key, 0))

  defp asked_of(_month, _key), do: ""

  defp asked_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{asked 1 time this month}}\n* {{asked {$count} times this month}}",
        count: count
      )

  @doc "The body of How levels work's drawer: a kind of step or a risk class."
  attr(:drawer, :map, required: true)
  attr(:month, AsyncResult, required: true)

  def drawer_body(%{drawer: %{what: :kind, kind: kind}} = assigns) do
    assigns = assign(assigns, :kind, kind)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-kind">
      <Components.drawer_section title={gettext("What counts as this kind")}>
        <p class={text_class()}>{@kind.doc}</p>
      </Components.drawer_section>
      <Components.drawer_section
        :if={@kind.steps != []}
        title={gettext("Step types and tools of this kind")}
      >
        <div class="flex flex-wrap gap-1.5">
          <span
            :for={tool <- @kind.steps}
            title={tool}
            class="rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] text-[#3a382f]"
          >
            {PlainWords.rule(tool)}
          </span>
        </div>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What each level does")}>
        <Components.drawer_rows rows={
          for {cell, level} <- Enum.with_index(@kind.cells, 1),
              do:
                {gettext("Level {$n} · {$name}", n: level, name: Page.level_name(level)),
                 cell_word(cell)}
        } />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("This month")}>
        <p class={text_class()} data-testid="trust-drawer-kind-month">
          {month_of(@month, :kinds, @kind.key)}
        </p>
      </Components.drawer_section>
      <Components.drawer_note tone={:info}>
        {gettext(
          "A step can be set stricter in the builder, never looser. A step that needs a person shows up on Decisions."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  def drawer_body(%{drawer: %{what: :risk, risk: risk}} = assigns) do
    assigns = assign(assigns, :risk, risk)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-risk">
      <Components.drawer_section title={gettext("What it covers")}>
        <p class={text_class()}>{@risk.text}</p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("This month")}>
        <p class={text_class()} data-testid="trust-drawer-risk-asked">
          {asked_of(@month, @risk.key)}
        </p>
      </Components.drawer_section>
      <Components.drawer_note tone={:danger}>
        {gettext(
          "No level, budget or prompt can lift this. A tool gets its risk class from the plugin that brings it."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  def drawer_body(assigns), do: ~H""

  @doc "The head of How levels work's drawer: `%{title, sub, icon, tone, chips}`."
  @spec head(map() | nil) :: map()
  def head(%{what: :kind, kind: kind}),
    do: %{
      title: kind.name,
      sub: gettext("A kind of step · {$eg}", eg: kind.eg),
      icon: kind.icon,
      tone: :info,
      chips: []
    }

  def head(%{what: :risk, risk: risk}),
    do: %{
      title: risk.name,
      sub: gettext("A risk class: it always needs a person"),
      icon: "key",
      tone: :danger,
      chips: [{:danger, gettext("Always a person")}]
    }

  def head(_nothing), do: %{title: nil, sub: nil, icon: nil, tone: :info, chips: []}

  ## Never allowed

  @doc "The body of a rule's drawer: why, its refusals this month and the last ones, its site."
  attr(:rule, :map, required: true)

  def rule_body(assigns) do
    assigns = assign(assigns, :beside, BlockRule.beside(assigns.rule.pattern))

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-rule">
      <Components.drawer_section title={gettext("Why it is never allowed")}>
        <p class={text_class()}>{@rule.why}</p>
      </Components.drawer_section>
      <Components.drawer_section :if={@beside != []} title={gettext("What it covers")}>
        <p class={text_class()} data-testid="trust-rule-beside">{Cells.beside_text(@beside)}</p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("As it was written")}>
        <code
          class={[Components.mono_font(), "text-[11.5px] text-[#5c5a54] [overflow-wrap:anywhere]"]}
          data-testid="trust-rule-pattern"
        >{@rule.pattern}</code>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("This month")}>
        <p class={text_class()}>{Cells.refused_text(@rule.refused)}</p>
      </Components.drawer_section>
      <Components.drawer_section :if={@rule.hits != []} title={gettext("The last ones it refused")}>
        <div data-testid="trust-rule-hits">
          <Components.drawer_list items={
            for {title, note} <- @rule.hits, do: %{title: title, note: note, tone: :danger}
          } />
        </div>
      </Components.drawer_section>
      <Components.drawer_note :if={@rule.hits == []} tone={:ok}>
        {gettext("No step has tried it.")}
      </Components.drawer_note>
      <Components.drawer_section :if={@rule.site} title={gettext("Site")}>
        <p class={text_class()}>{@rule.site}</p>
      </Components.drawer_section>
      <Components.drawer_note>
        {gettext(
          "The engine checks these rules before every step and every tool call of an agent, at every level, outside any prompt. The number counts steps; an agent's refused calls are in its run's Turns and in the MCP hub's call log. An agent that connects from outside is not held by them: the MCP hub's rules are for it."
        )}
      </Components.drawer_note>
    </div>
    """
  end
end
