# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Parts do
  @moduledoc """
  The blocks of the Trust page (#168, layout C) that are not tables: the head's four level tiles,
  the tabs, How levels work (what each level lets each kind of step do, and the risk classes that
  always need a person) and its drawer. Requests, History and Never allowed are gervaz tables
  (`MishkaAutomationWeb.Trust.Cells`); a request's panel is `MishkaAutomationWeb.Trust.Decide`'s.

  ## Test ids

    * the head: `trust-level-<n>` (a link to the level's workflows), `trust-level-<n>-count`,
      `trust-asking`
    * the tabs: `trust-tabs`, `trust-tab-<tab>` (with `aria-selected`), `trust-tab-<tab>-panel`
    * How levels work: `trust-matrix`, `trust-kind` (each kind's row, with `data-key`),
      `trust-kind-month`, `trust-risk` (each risk class, with `data-key`), `trust-risk-asked`
    * its drawer: `trust-drawer-kind`, `trust-drawer-kind-month`, `trust-drawer-risk`,
      `trust-drawer-risk-asked`
    * a rule's drawer: `trust-drawer-rule`, `trust-rule-hits`, `trust-rule-lift`
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Trust.{Cells, Page}
  alias Phoenix.LiveView.AsyncResult

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @muted "text-xs font-medium text-[#6f6d68]"
  @text "m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]"
  @pill "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold no-underline"

  @tiles %{
    ok: "bg-[#e9f6ef] text-[#177a53]",
    blue: "bg-[#eef1fb] text-[#3d55b8]",
    warn: "bg-[#fbf0e3] text-[#8a5a00]",
    bad: "bg-[#fbeef1] text-[#a23a52]",
    info: "bg-[#eeedfb] text-[#4f4bcc]"
  }

  @cells %{
    run: "bg-[#edf7f1] text-[#177a53]",
    wait: "bg-[#fdf3dc] text-[#8a5a00]",
    unsure: "bg-[#fdf3dc] text-[#8a5a00]",
    after: "bg-[#17161a] text-white"
  }

  @steps %{
    1 => %{box: "border-[#ecebe6] bg-[#faf9f6] text-[#17161a]", dim: "text-[#5c5a54]"},
    2 => %{box: "border-[#e4e2f7] bg-[#f6f5fd] text-[#17161a]", dim: "text-[#5c5a54]"},
    3 => %{box: "border-[#d3d1f3] bg-[#eeedfb] text-[#17161a]", dim: "text-[#5c5a54]"},
    4 => %{box: "border-[#17161a] bg-[#17161a] text-white", dim: "text-[#b3b0a8]"}
  }

  @tabs ~w(requests history levels never)

  defp card, do: @card
  defp title_class, do: @title
  defp muted, do: @muted
  defp text_class, do: @text
  defp pill, do: @pill
  defp tile(tone), do: Map.fetch!(@tiles, tone)
  defp cell_class(cell), do: Map.fetch!(@cells, cell)
  defp step(level), do: Map.fetch!(@steps, level)

  @doc "The tabs of the page, in their order."
  @spec tabs() :: [String.t()]
  def tabs, do: @tabs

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

  ## The head

  @doc """
  The four level tiles: how many workflows stand on each level, each a link to the Workflows list
  kept to that level, and how many ask to go up. `head` is the `AsyncResult` of
  `MishkaAutomationWeb.Trust.Page.head/1`; while it reads, the tiles show their last counts.
  """
  attr(:head, AsyncResult, required: true)

  def levels(assigns) do
    assigns =
      assign(assigns,
        ladder: (assigns.head.result && assigns.head.result.ladder) || %{},
        asking: assigns.head.result && assigns.head.result.asking
      )

    ~H"""
    <section class="flex flex-col gap-3" data-testid="trust-levels">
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
      <div class="grid grid-cols-4 gap-3 max-[980px]:grid-cols-2">
        <.link
          :for={level <- 1..4}
          navigate={Routes.workflows_path(level: level)}
          title={gettext("Show the workflows at level %{n}", n: level)}
          class={["mk-btn flex flex-col rounded-2xl border px-4 py-4 no-underline", step(level).box]}
          data-testid={"trust-level-#{level}"}
        >
          <span class={[Components.mono_font(), "text-[11px] font-semibold", step(level).dim]}>
            {gettext("LEVEL %{n}", n: level)}
          </span>
          <span class={["mt-1.5 text-[17px] font-semibold", Components.space_font()]}>
            {Page.level_name(level)}
          </span>
          <span class="mt-0.5 text-xs font-bold">{Page.level_rule(level)}</span>
          <span class={["mt-1 text-xs leading-[1.5] font-medium", step(level).dim]}>
            {Page.level_text(level)}
          </span>
          <span class="mt-auto flex items-baseline gap-2 pt-3">
            <span
              class={[
                "text-[28px] font-semibold tracking-[-0.02em]",
                Components.space_font(),
                !@head.ok? && "opacity-40"
              ]}
              data-testid={"trust-level-#{level}-count"}
            >
              {Map.get(@ladder, level, 0)}
            </span>
            <span class={["text-[11.5px] font-semibold", step(level).dim]}>
              {ngettext("workflow", "workflows", Map.get(@ladder, level, 0))}
            </span>
          </span>
        </.link>
      </div>
      <div :if={is_integer(@asking)} class={muted()} data-testid="trust-asking">
        {(@asking == 0 && gettext("Nobody asks to go up.")) ||
          ngettext("1 workflow asks to go up.", "%{count} workflows ask to go up.", @asking)}
      </div>
    </section>
    """
  end

  ## The tabs

  @doc "The tab bar: each tab a patch of the page's address (`?tab=`)."
  attr(:tab, :string, required: true)
  attr(:asking, :any, default: nil)
  attr(:query, :map, default: %{})

  def tab_bar(assigns) do
    ~H"""
    <nav
      role="tablist"
      aria-label={gettext("Parts of the Trust page")}
      class="flex gap-1.5 overflow-x-auto border-b border-[#e6e4de] [scrollbar-width:none]"
      data-testid="trust-tabs"
    >
      <.link
        :for={tab <- tabs()}
        patch={tab_path(tab, @query)}
        role="tab"
        aria-selected={to_string(@tab == tab)}
        class={[
          "-mb-px flex-none whitespace-nowrap border-b-2 px-3 py-2.5 text-[13px] font-bold no-underline",
          (@tab == tab && "border-[#4f4bcc] text-[#17161a]") ||
            "border-transparent text-[#6f6d68] hover:text-[#17161a]"
        ]}
        data-testid={"trust-tab-#{tab}"}
      >
        {tab_name(tab)}
        <span
          :if={tab == "requests" and is_integer(@asking) and @asking > 0}
          class="ml-1 rounded-[10px] bg-[#fdf3dc] px-1.5 py-px text-[11px] text-[#8a5a00]"
        >
          {@asking}
        </span>
      </.link>
    </nav>
    """
  end

  defp tab_path("requests", _query), do: Routes.trust_path()
  defp tab_path(tab, query), do: Routes.trust_path(Enum.sort(Map.put(query, "tab", tab)))

  @doc "A tab's name."
  @spec tab_name(String.t()) :: String.t()
  def tab_name("requests"), do: gettext("Requests")
  def tab_name("history"), do: gettext("History")
  def tab_name("levels"), do: gettext("How levels work")
  def tab_name("never"), do: gettext("Never allowed")

  ## How levels work

  @doc """
  How levels work: each kind of step at each level as the engine's gate obeys it
  (`MishkaAutomationWeb.Trust.Rules.kinds/0`), and the risk classes the plugins bring, which
  always need a person (`MishkaAutomationWeb.Trust.Rules.risks/0`). `month` is the
  `AsyncResult` of this month's numbers (`MishkaAutomationWeb.Trust.Rules.month/2`), read when
  the tab opens.
  """
  attr(:kinds, :list, required: true)
  attr(:risks, :list, required: true)
  attr(:month, AsyncResult, required: true)

  def matrix(assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <section class={[card(), "overflow-hidden"]} data-testid="trust-matrix">
        <div class="px-5 pt-[18px] pb-3.5">
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("What runs alone, and what waits")}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext(
              "The engine decides this when a step runs, from what the step does. A prompt cannot change it. Press a row to see which steps count."
            )}
          </div>
        </div>
        <div class="overflow-x-auto">
          <div class="min-w-[560px] max-[640px]:min-w-0">
            <div class="grid grid-cols-[minmax(0,1.5fr)_repeat(4,minmax(0,1fr))] gap-1.5 px-5 pb-2 text-[11px] font-bold text-[#5c5a54] max-[640px]:grid-cols-4">
              <span class="max-[640px]:hidden">{gettext("Kind of step")}</span>
              <span :for={level <- 1..4} class="text-center">
                {gettext("Level %{n}", n: level)} · {Page.level_name(level)}
              </span>
            </div>
            <div class="flex flex-col gap-1.5 px-3.5 pb-3.5">
              <button
                :for={kind <- @kinds}
                type="button"
                phx-click="open"
                phx-value-what="kind"
                phx-value-key={kind.key}
                class="mk-row grid w-full cursor-pointer grid-cols-[minmax(0,1.5fr)_repeat(4,minmax(0,1fr))] items-stretch gap-1.5 rounded-xl border-0 bg-transparent px-1.5 py-[3px] text-left text-[#1b1a18] max-[640px]:grid-cols-4"
                data-testid="trust-kind"
                data-key={kind.key}
              >
                <span class="flex min-w-0 items-center gap-[9px] max-[640px]:col-span-4 max-[640px]:pt-1.5">
                  <span class={[
                    "flex h-7 w-7 flex-none items-center justify-center rounded-lg",
                    tile(kind.tone)
                  ]}>
                    <Components.glyph name={kind.icon} size={14} />
                  </span>
                  <span class="min-w-0">
                    <span class="block text-[12.5px] font-bold text-[#17161a]">{kind.name}</span>
                    <span class="block text-[11px] font-medium text-[#6f6d68]">{kind.eg}</span>
                    <span
                      class="block text-[11px] font-medium text-[#8b8983]"
                      data-testid="trust-kind-month"
                    >
                      {month_of(@month, :kinds, kind.key)}
                    </span>
                  </span>
                </span>
                <span
                  :for={cell <- kind.cells}
                  title={cell_title(cell)}
                  class={[
                    "flex min-h-10 items-center justify-center rounded-[10px] text-center text-[11.5px] font-bold",
                    cell_class(cell)
                  ]}
                >
                  {cell_word(cell)}
                </span>
              </button>
            </div>
          </div>
        </div>
        <div class="border-t border-[#f0efea] bg-[#faf9f6] px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "\"Waits, for now\": at level 3 an outside or permanent step would run when the step is sure of itself. Nothing can say how sure a step is yet, so it waits for a person until a confidence plugin answers."
          )}
        </div>
      </section>

      <section class={[card(), "px-5 py-[18px]"]} data-testid="trust-risks">
        <h2 class={[title_class(), Components.space_font()]}>{gettext("Always needs a person")}</h2>
        <div class={["mt-[3px]", muted()]}>
          {gettext(
            "A step of one of these risk classes waits for a person at every level. No level, budget or prompt can lift it."
          )}
        </div>
        <p :if={@risks == []} class={[text_class(), "mt-3"]}>
          {gettext("No plugin brings a risk class yet.")}
        </p>
        <div class="mt-3 flex flex-wrap gap-1.5">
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
      </section>
    </div>
    """
  end

  defp month_of(%AsyncResult{ok?: true, result: %{kinds: kinds}}, :kinds, key),
    do: Map.get(kinds, key, "")

  defp month_of(%AsyncResult{failed: failed}, _part, _key) when failed not in [nil, false],
    do: gettext("This month's numbers could not be read.")

  defp month_of(_month, _part, _key), do: gettext("Counting this month…")

  defp asked_of(%AsyncResult{ok?: true, result: %{risks: risks}}, key),
    do: asked_text(Map.get(risks, key, 0))

  defp asked_of(_month, _key), do: ""

  defp asked_text(count),
    do: ngettext("asked 1 time this month", "asked %{count} times this month", count)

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
            class={[
              Components.mono_font(),
              "rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] text-[#3a382f]"
            ]}
          >
            {tool}
          </span>
        </div>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What each level does")}>
        <Components.drawer_rows rows={
          for {cell, level} <- Enum.with_index(@kind.cells, 1),
              do:
                {gettext("Level %{n} · %{name}", n: level, name: Page.level_name(level)),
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
      sub: gettext("A kind of step · %{eg}", eg: kind.eg),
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
    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-rule">
      <Components.drawer_section title={gettext("Why it is never allowed")}>
        <p class={text_class()}>{@rule.why}</p>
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
        {gettext("Nothing has tried it.")}
      </Components.drawer_note>
      <Components.drawer_section :if={@rule.site} title={gettext("Site")}>
        <p class={text_class()}>{@rule.site}</p>
      </Components.drawer_section>
      <Components.drawer_note>
        {gettext(
          "The engine checks these rules before every step, at every level, outside any prompt."
        )}
      </Components.drawer_note>
    </div>
    """
  end
end
