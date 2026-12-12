# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Parts do
  @moduledoc """
  The blocks of Trust and budgets (#37), drawn as the design draws them (the board Trust): the
  ladder, what runs alone and what waits, the requests to go up and the gate of the chosen one,
  the budgets, the ledger and the rules blocked at run time. Each press is an event of the page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index`) or a link to a page that exists.

  Below 980px the two columns are one, every block a card under the sections strip
  (`sections/1`), as Settings is on a phone.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Trust.{Page, Sample}

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @muted "text-xs font-medium text-[#6f6d68]"
  @b2 "mk-b2 inline-flex cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] font-bold text-[#3a382f] no-underline"
  @arrow "mk-b2 flex flex-none cursor-pointer items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54] no-underline"
  @pill "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold no-underline"
  @link "whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
  @text "m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]"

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
    unsure: "bg-[#f2f1fc] text-[#4f4bcc]",
    after: "bg-[#17161a] text-white"
  }

  @steps %{
    1 => %{
      box: "min-h-[176px] border-[#ecebe6] bg-[#faf9f6] text-[#17161a]",
      dim: "text-[#5c5a54]"
    },
    2 => %{
      box: "min-h-[212px] border-[#e4e2f7] bg-[#f6f5fd] text-[#17161a]",
      dim: "text-[#5c5a54]"
    },
    3 => %{
      box: "min-h-[248px] border-[#d3d1f3] bg-[#eeedfb] text-[#17161a]",
      dim: "text-[#5c5a54]"
    },
    4 => %{box: "min-h-[284px] border-[#17161a] bg-[#17161a] text-white", dim: "text-[#b3b0a8]"}
  }

  defp card, do: @card
  defp title_class, do: @title
  defp muted, do: @muted
  defp b2(size \\ "h-9 text-xs"), do: @b2 <> " " <> size
  defp arrow(size \\ "w-9"), do: @arrow <> " " <> size
  defp pill, do: @pill
  defp link_class, do: @link
  defp text_class, do: @text
  defp cell_class(cell), do: Map.fetch!(@cells, cell)

  @doc "The words of one cell of what runs alone and what waits."
  @spec cell_word(:run | :wait | :unsure | :after) :: String.t()
  def cell_word(:run), do: gettext("Runs")
  def cell_word(:wait), do: gettext("Waits")
  def cell_word(:unsure), do: gettext("Waits if unsure")
  def cell_word(:after), do: gettext("Runs, reports after")

  ## The sections strip

  @doc "The strip of the page's blocks at the top of a phone or tablet, as Settings has; hidden from 981px."
  def sections(assigns) do
    assigns =
      assign(assigns, :items, [
        {"trust-ladder", gettext("The ladder")},
        {"trust-matrix", gettext("What runs alone")},
        {"trust-asks", gettext("Asking to go up")},
        {"gate", gettext("The gate")},
        {"trust-budgets", gettext("Budgets")},
        {"ledger", gettext("The ledger")},
        {"trust-blocked", gettext("Blocked")}
      ])

    ~H"""
    <nav
      aria-label={gettext("Parts of Trust and budgets")}
      class="sticky top-0 z-30 -mx-[15px] -mt-2 flex gap-2 overflow-x-auto overflow-y-hidden border-b border-[#e6e4de] bg-[#f6f5f2] px-[15px] py-2.5 [scrollbar-width:none] min-[981px]:hidden [&::-webkit-scrollbar]:hidden"
      data-testid="trust-sections"
    >
      <a
        :for={{id, label} <- @items}
        href={"#" <> id}
        class="flex-none whitespace-nowrap rounded-xl border border-[#ecebe6] bg-white px-[14px] py-2.5 text-[13px] font-bold text-[#3a382f] no-underline shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      >
        {label}
      </a>
    </nav>
    """
  end

  ## The ladder

  @doc """
  The ladder: how many workflows (and, from the sample, bots) stand on each level, and the three
  pills: raised this month, dropped by themselves this month, asking to go up. A pill of the month
  opens the ledger kept to what it counts.
  """
  attr(:ladder, :map, required: true)
  attr(:counts, :map, required: true)
  attr(:asking, :integer, required: true)

  def ladder(assigns) do
    bots = Sample.bots()

    assigns =
      assigns
      |> assign(:total, assigns.ladder |> Map.values() |> Enum.sum())
      |> assign(:bots, bots)
      |> assign(:bot_total, bots |> Map.values() |> Enum.sum())

    ~H"""
    <section
      id="trust-ladder"
      class={[card(), "scroll-mt-20 overflow-hidden px-[22px] pt-[22px]"]}
      data-testid="trust-ladder"
    >
      <div class="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>{gettext("The ladder")}</h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext(
              "%{workflows} workflows and %{bots} sample bots, by the level they hold today. Press a level to see its workflows.",
              workflows: @total,
              bots: @bot_total
            )}
            <Components.sample_chip
              title={bots_note()}
              class="ml-1"
              testid="trust-ladder-sample"
            />
          </div>
        </div>
        <div class="flex flex-wrap gap-2">
          <.link
            patch={Routes.trust_path(kind: "raised", period: "month") <> "#ledger"}
            class={[pill(), "bg-[#edf7f1] text-[#177a53]"]}
            data-testid="trust-raised"
          >
            {ngettext(
              "1 raised this month",
              "%{count} raised this month",
              @counts[:raised_since] || 0
            )}
          </.link>
          <.link
            patch={Routes.trust_path(alone: "true", kind: "dropped", period: "month") <> "#ledger"}
            class={[pill(), "bg-[#fbeef1] text-[#a23a52]"]}
            data-testid="trust-dropped"
          >
            {ngettext(
              "1 dropped by itself this month",
              "%{count} dropped by themselves this month",
              @counts[:dropped_alone] || 0
            )}
          </.link>
          <a href="#gate" class={[pill(), "bg-[#fdf3dc] text-[#8a5a00]"]} data-testid="trust-asking">
            {(@asking == 0 && gettext("nobody asks to go up")) ||
              ngettext("1 asks to go up", "%{count} ask to go up", @asking)}
          </a>
        </div>
      </div>
      <div class="mt-[18px] grid grid-cols-4 items-end gap-3 max-[980px]:grid-cols-2 max-[980px]:items-stretch">
        <.link
          :for={level <- 1..4}
          navigate={Routes.workflows_path() <> "?level=#{level}"}
          title={gettext("Show the workflows at level %{n}", n: level)}
          class={[
            "mk-btn flex flex-col rounded-t-2xl border border-b-0 px-4 pt-4 pb-[18px] no-underline max-[980px]:min-h-0 max-[980px]:rounded-b-2xl max-[980px]:border-b max-[980px]:mb-3",
            step(level).box
          ]}
          data-testid={"trust-level-#{level}"}
        >
          <span class="flex items-center justify-between">
            <span class={[
              Components.mono_font(),
              "text-[11px] font-semibold",
              step(level).dim
            ]}>
              {gettext("LEVEL %{n}", n: level)}
            </span>
            <span class="flex gap-0.5">
              <span
                :for={bar <- 1..4}
                class={["h-3 w-[7px] rounded-[2px]", bar_class(level, bar)]}
              ></span>
            </span>
          </span>
          <span class={[
            "mt-2 text-[19px] font-semibold tracking-[-0.01em]",
            Components.space_font()
          ]}>
            {Page.level_name(level)}
          </span>
          <span class="mt-0.5 text-xs font-bold">{MishkaAutomationWeb.Design.level(level).rule}</span>
          <span class={["mt-1 text-xs leading-[1.5] font-medium", step(level).dim]}>
            {Page.level_text(level)}
          </span>
          <span class="mt-auto flex items-baseline gap-2 pt-3.5">
            <span
              class={["text-[32px] font-semibold tracking-[-0.02em]", Components.space_font()]}
              data-testid={"trust-level-#{level}-count"}
            >
              {@ladder[level]}
            </span>
            <span class={["text-[11.5px] font-semibold", step(level).dim]}>
              {words_text(@ladder[level])} ·
              <span title={bots_note()} class="border-b border-dotted border-current">
                {bots_text(@bots[level])}
              </span>
            </span>
          </span>
        </.link>
      </div>
    </section>
    """
  end

  defp step(level), do: Map.fetch!(@steps, level)

  defp bar_class(4, _bar), do: "bg-white"
  defp bar_class(level, bar) when bar <= level, do: "bg-[#5b57d6]"
  defp bar_class(_level, _bar), do: "bg-[#dcdbf5]"

  defp bots_text(count), do: ngettext("1 sample bot", "%{count} sample bots", count)

  defp bots_note,
    do: gettext("Automation has no bots yet. These counts are samples until it does.")

  defp words_text(count), do: ngettext("workflow", "workflows", count)

  ## What runs alone

  @doc """
  What runs alone, and what waits: each kind of step at each level as the engine's level gate
  obeys it (`MishkaAutomationWeb.Trust.Rules.kinds/2`), and the risk classes the plugins bring
  (`MishkaAutomationWeb.Trust.Rules.risks/2`).
  """
  attr(:kinds, :list, required: true)
  attr(:risks, :list, required: true)

  def matrix(assigns) do
    ~H"""
    <section
      id="trust-matrix"
      class={[card(), "scroll-mt-20 overflow-hidden"]}
      data-testid="trust-matrix"
    >
      <div class="px-5 pt-[18px] pb-3.5">
        <h2 class={[title_class(), "flex flex-wrap items-center gap-2", Components.space_font()]}>
          {gettext("What runs alone, and what waits")}
        </h2>
        <div class={["mt-[3px]", muted()]}>
          {gettext(
            "Decided by the engine at run time from what the step does, and its risk class. A prompt cannot change it. Press a row to see what counts."
          )}
        </div>
      </div>
      <div class="overflow-x-auto">
        <div class="min-w-[560px] max-[640px]:min-w-0">
          <div class="grid grid-cols-[minmax(0,1.5fr)_repeat(4,minmax(0,1fr))] gap-1.5 px-5 pb-2 text-[11px] font-bold text-[#5c5a54] max-[640px]:grid-cols-4">
            <span class="max-[640px]:hidden">{gettext("Kind of step")}</span>
            <span :for={level <- 1..4} class="text-center">
              {level} {Page.level_name(level)}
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
            >
              <span class="flex min-w-0 items-center gap-[9px] max-[640px]:col-span-4 max-[640px]:pt-1.5">
                <span class={[
                  "flex h-7 w-7 flex-none items-center justify-center rounded-lg",
                  tile(kind.tone)
                ]}>
                  <Components.glyph name={kind.icon} size={14} />
                </span>
                <span class="min-w-0">
                  <span class="flex items-center gap-1.5 text-[12.5px] font-bold text-[#17161a]">
                    {kind.name}
                    <Components.sample_chip
                      :if={kind.sample?}
                      title={
                        gettext(
                          "The engine does not hold these steps yet: checks do not record their verdicts."
                        )
                      }
                      testid="trust-kind-sample"
                    />
                  </span>
                  <span class="block text-[11px] font-medium text-[#6f6d68]">{kind.eg}</span>
                </span>
              </span>
              <span
                :for={cell <- kind.cells}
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
      <div class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,4fr)] items-center gap-1.5 border-t border-[#f0efea] bg-[#fdf8f8] px-5 py-3.5 max-[640px]:grid-cols-1 max-[640px]:gap-3">
        <div class="flex items-center gap-[9px]">
          <span class="flex h-7 w-7 flex-none items-center justify-center rounded-lg bg-[#fbeef1] text-[#a23a52]">
            <Components.glyph name="shield" size={14} />
          </span>
          <span>
            <span class="block text-[12.5px] font-bold text-[#17161a]">{gettext("Risk classes")}</span>
            <span class="block text-[11px] font-medium text-[#6f6d68]">
              {gettext("wait at every level")}
            </span>
          </span>
        </div>
        <div class="flex flex-wrap items-center gap-1.5">
          <button
            :for={risk <- @risks}
            type="button"
            phx-click="open"
            phx-value-what="risk"
            phx-value-key={risk.key}
            class={[pill(), "mk-b2 cursor-pointer border border-[#f0d5dc] bg-white text-[#a23a52]"]}
            data-testid="trust-risk"
          >
            <Components.glyph name="key" size={11} stroke="2" />
            {risk.name}
          </button>
          <span class="text-[11.5px] font-medium text-[#6f6d68]">{gettext("always a person")}</span>
        </div>
      </div>
    </section>
    """
  end

  defp tile(tone), do: Map.fetch!(@tiles, tone)

  ## Asking to go up

  @doc "The open requests to go up, each with its move and how much of its gate is on record."
  attr(:requests, :list, required: true)
  attr(:chosen, :map, default: nil)
  attr(:all_sites, :boolean, default: false)

  def asks(assigns) do
    ~H"""
    <section id="trust-asks" class={[card(), "scroll-mt-20 px-5 py-[18px]"]} data-testid="trust-asks">
      <div class="flex items-center justify-between gap-2.5">
        <h2 class={[title_class(), Components.space_font()]}>{gettext("Asking to go up")}</h2>
        <span class={muted()}>{gettext("a person reads the evidence, then decides")}</span>
      </div>
      <div class="mt-3 flex flex-col gap-[7px]">
        <div :for={request <- @requests} class="mk-in flex items-stretch gap-1.5">
          <button
            type="button"
            phx-click="pick"
            phx-value-id={request.id}
            aria-pressed={to_string(chosen?(@chosen, request))}
            class={[
              "mk-row grid min-w-0 flex-auto cursor-pointer grid-cols-[minmax(0,1.7fr)_54px_minmax(0,1fr)_62px] items-center gap-3 rounded-xl border px-3 py-[9px] text-left text-[#1b1a18] max-[640px]:grid-cols-[minmax(0,1fr)_54px] max-[640px]:gap-y-2",
              (chosen?(@chosen, request) && "border-[#c3c1f0] bg-[#faf9ff]") ||
                "border-[#ecebe6] bg-white"
            ]}
            data-testid="trust-ask"
          >
            <span class="min-w-0">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{request.name}</span>
              <span class="block text-[11px] font-medium text-[#6f6d68]">
                <Components.site_label
                  :if={@all_sites and request.site}
                  name={request.site}
                  class="mr-1.5"
                />
                {request.sub}
              </span>
            </span>
            <span class={[Components.mono_font(), "text-[11px] font-semibold text-[#17161a]"]}>
              {request.from} › {request.to}
            </span>
            <span class="h-1.5 rounded-[3px] bg-[#f0efea]">
              <span
                class={[
                  "block h-1.5 rounded-[3px] transition-[width] duration-300",
                  (request.full? && "bg-[#1f9d6b]") || "bg-[#e0a23a]"
                ]}
                style={"width: #{request.pct}%"}
              ></span>
            </span>
            <span class={[Components.mono_font(), "text-right text-[11px] text-[#5c5a54]"]}>
              {gettext("%{n} of 8", n: request.on)}
            </span>
          </button>
          <.link
            navigate={Routes.workflow_path(request.workflow_id, "trust")}
            title={gettext("Open the workflow")}
            aria-label={gettext("Open the workflow")}
            class={arrow()}
            data-testid="trust-ask-open"
          >
            <Components.glyph name="chevr" size={13} stroke="2" />
          </.link>
        </div>
        <div
          :if={@requests == []}
          class="flex flex-col items-center gap-1.5 px-3 py-[22px] text-center"
          data-testid="trust-asks-empty"
        >
          <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#edf7f1] text-[#177a53]">
            <Components.glyph name="check" size={17} stroke="2.2" />
          </span>
          <div class="text-[13px] font-bold text-[#17161a]">{gettext("Nobody asks to go up")}</div>
          <div class={muted()}>
            {gettext("A workflow or a bot asks from its own page, once its evidence is on record.")}
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp chosen?(%{id: id}, %{id: id}), do: true
  defp chosen?(_chosen, _request), do: false

  ## The gate

  @doc """
  The gate of the chosen request: who asked, the eight lines with what is on record, Raise and
  Refuse, and the links to its runs, checks and decisions. With no request, "Every request is
  answered".
  """
  attr(:request, :map, default: nil)
  attr(:position, :integer, default: 0)
  attr(:of, :integer, default: 0)

  def gate(assigns) do
    ~H"""
    <section id="gate" class={[card(), "scroll-mt-20 overflow-hidden"]} data-testid="trust-gate">
      <div :if={@request}>
        <div class="flex items-center gap-3 border-b border-[#f0efea] px-5 py-[18px]">
          <span class="flex h-[42px] w-[42px] flex-none items-center justify-center rounded-xl bg-[#fdf3dc] text-[#8a5a00]">
            <Components.glyph name="trend" size={20} />
          </span>
          <div class="min-w-0 flex-auto">
            <div class="text-[10.5px] font-bold tracking-[0.1em] text-[#5c5a54] uppercase">
              {gettext("Asks to go up · %{n} of %{of}", n: @position, of: @of)}
            </div>
            <.link
              navigate={Routes.workflow_path(@request.workflow_id, "trust")}
              class={[
                "mt-[3px] block text-base font-semibold text-[#17161a] no-underline",
                Components.space_font()
              ]}
              data-testid="trust-gate-name"
            >
              {@request.name}
            </.link>
            <div class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext("Asked by %{who} %{when}", who: @request.asked_by, when: @request.asked)}
            </div>
          </div>
          <span class={[
            "inline-flex items-center gap-1.5 text-lg font-semibold text-[#17161a]",
            Components.space_font()
          ]}>
            {@request.from}
            <Components.glyph name="chevr" size={14} stroke="2.2" />
            {@request.to}
          </span>
        </div>
        <div class="px-5 py-4">
          <div class="flex items-center justify-between">
            <span class="text-[10.5px] font-bold text-[#6f6d68]">
              {gettext("The gate: what must be on record")}
            </span>
            <span
              class={[
                Components.mono_font(),
                "text-[11px] font-semibold",
                (@request.full? && "text-[#177a53]") || "text-[#8a5a00]"
              ]}
              data-testid="trust-gate-count"
            >
              {gettext("%{n} of 8 on record", n: @request.on)}
            </span>
          </div>
          <div class="mt-[7px] h-1.5 rounded-[3px] bg-[#f0efea]">
            <div
              class={[
                "h-1.5 rounded-[3px] transition-[width] duration-300",
                (@request.full? && "bg-[#1f9d6b]") || "bg-[#e0a23a]"
              ]}
              style={"width: #{@request.pct}%"}
            >
            </div>
          </div>
          <div class="mt-3 flex flex-col gap-1.5">
            <button
              :for={line <- @request.lines}
              type="button"
              phx-click="open"
              phx-value-what="line"
              phx-value-key={line.key}
              class={[
                "mk-row flex w-full cursor-pointer items-start gap-2.5 rounded-[11px] border px-[11px] py-2 text-left",
                (line.on? && "border-[#ecebe6] bg-white") || "border-[#f0d5dc] bg-[#fdf8f8]"
              ]}
              data-testid="trust-gate-line"
              data-on={to_string(line.on?)}
            >
              <span class={[
                "mt-px flex h-[18px] w-[18px] flex-none items-center justify-center rounded-full text-white",
                (line.on? && "bg-[#1f9d6b]") || "bg-[#c8546d]"
              ]}>
                <Components.glyph name={(line.on? && "check") || "x"} size={11} stroke="2.6" />
              </span>
              <span class="min-w-0 flex-auto">
                <span class="block text-[12.5px] font-bold text-[#17161a]">{line.name}</span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{line.text}</span>
              </span>
              <span class="mt-0.5 flex-none text-[#a8a5a0]">
                <Components.glyph name="chevr" size={12} stroke="2" />
              </span>
            </button>
          </div>
          <div class="mt-3.5 flex gap-2.5">
            <button
              type="button"
              phx-click="raise"
              class={[
                "mk-btn inline-flex h-10 flex-[2_1_0] cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border-0 px-[17px] text-[13px] font-bold",
                (@request.full? &&
                   "bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)]") ||
                  "bg-[#f0efea] text-[#6f6d68]"
              ]}
              data-testid="trust-raise"
              data-ready={to_string(@request.full?)}
            >
              {(@request.full? &&
                  gettext("Raise to level %{n} until %{day}",
                    n: @request.to,
                    day: Page.day(@request.until)
                  )) ||
                gettext("Evidence is missing")}
            </button>
            <button
              type="button"
              phx-click="refuse"
              class={[b2("h-10 text-xs"), "flex-[1_1_0]"]}
              data-testid="trust-refuse"
            >
              {gettext("Refuse")}
            </button>
          </div>
          <div class="mt-[9px] text-[11.5px] font-medium text-[#6f6d68]">
            {(@request.full? &&
                gettext("The raise is written to the ledger with your name and the evidence above.")) ||
              gettext(
                "A promotion without evidence is refused. Press a line to see it, and to put the missing proof on record."
              )}
          </div>
          <div class="mt-2.5 flex flex-wrap gap-3.5">
            <.link navigate={Routes.workflow_runs_path(@request.workflow_id)} class={link_class()}>
              {ngettext("Its 1 run", "Its %{count} runs", @request.runs)}
            </.link>
            <.link
              navigate={Routes.workflow_path(@request.workflow_id, "checks")}
              class={link_class()}
            >
              {gettext("Its checks")}
            </.link>
            <.link navigate="/admin/dashboard/automation/decisions" class={link_class()}>
              {gettext("Its decisions")}
            </.link>
          </div>
        </div>
      </div>
      <div
        :if={!@request}
        class="flex flex-col items-center gap-1.5 px-5 py-[60px] text-center"
        data-testid="trust-gate-empty"
      >
        <span class="flex h-11 w-11 flex-none items-center justify-center rounded-[13px] bg-[#edf7f1] text-[#177a53]">
          <Components.glyph name="shield" size={20} />
        </span>
        <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Every request is answered")}
        </div>
        <div class={[muted(), "max-w-[320px]"]}>
          {gettext(
            "Your answers are in the ledger with your name. A raise ends on its date and then needs a new look."
          )}
        </div>
        <a href="#ledger" class={[b2(), "mt-1.5"]}>{gettext("See the ledger")}</a>
      </div>
    </section>
    """
  end

  ## Budgets

  @doc """
  The budgets, on the view `view` (`month`, `today`, `model`), kept by `scope` on the month, whose
  spend is named after `site` (`Page.site_label/1`).
  """
  attr(:view, :string, required: true)
  attr(:scope, :string, required: true)
  attr(:site, :string, required: true)

  def budgets(assigns) do
    ~H"""
    <section id="trust-budgets" class={[card(), "scroll-mt-20 p-5"]} data-testid="trust-budgets">
      <div class="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 class={[title_class(), "flex flex-wrap items-center gap-2", Components.space_font()]}>
            {gettext("Budgets")}
            <Components.sample_chip
              title={
                gettext(
                  "Budgets and spend come with the AI steps. Every number here is a sample until then."
                )
              }
              testid="trust-budgets-sample"
            />
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext(
              "Checked before every model call. A run that would pass its budget stops before it spends."
            )}
          </div>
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
          label={gettext("Budgets")}
          testid="trust-budget-view"
        />
      </div>
      <.month :if={@view == "month"} scope={@scope} site={@site} />
      <.today :if={@view == "today"} />
      <.models :if={@view == "model"} />
    </section>
    """
  end

  attr(:scope, :string, required: true)
  attr(:site, :string, required: true)

  defp month(assigns) do
    month = Sample.month()

    budgets =
      for budget <- Sample.budgets(), assigns.scope in ["all", to_string(budget.kind)] do
        Map.merge(budget, budget_state(budget))
      end

    assigns = assign(assigns, month: month, budgets: budgets)

    ~H"""
    <div class="mk-in" data-testid="trust-budget-month">
      <div class="mt-4 grid grid-cols-[200px_minmax(0,1fr)] items-end gap-[18px] max-[640px]:grid-cols-1">
        <div>
          <div class="text-[10.5px] font-bold text-[#6f6d68]">{@site}</div>
          <div class="mt-[5px] flex items-baseline gap-[7px]">
            <span class={[
              "h-10 overflow-hidden text-[34px] font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}>
              <span class="mk-tick">{Sample.money(@month.used)}</span>
            </span>
            <span class={muted()}>{gettext("of %{cap}", cap: Sample.money(@month.cap, 0))}</span>
            <Components.sample_chip
              title={
                gettext(
                  "Budgets and spend come with the AI steps. Every number here is a sample until then."
                )
              }
              class="self-center"
              testid="trust-budget-month-sample"
            />
          </div>
          <div class="mt-1 text-[11.5px] font-bold text-[#177a53]">{@month.forecast}</div>
          <button
            type="button"
            phx-click="budget"
            class={[b2("h-[30px] text-[11.5px]"), "mt-[9px]"]}
            data-testid="trust-site-budget"
          >
            <Components.glyph name="edit" size={12} />
            {gettext("Change the site budget")}
          </button>
        </div>
        <div>
          <div class="relative flex h-[84px] items-end gap-[3px]">
            <span class="absolute inset-x-0 top-3.5 border-t border-dashed border-[#c8546d]"></span>
            <span class={[
              Components.mono_font(),
              "absolute top-0 right-0 text-[10px] text-[#a23a52]"
            ]}>
              {@month.limit}
            </span>
            <span
              :for={day <- @month.days}
              title={day.tip}
              class={["flex-[1_1_0] rounded-t-[3px]", bar(day.tone)]}
              style={"height: #{day.h}px"}
            ></span>
          </div>
          <div class={[
            Components.mono_font(),
            "mt-[5px] flex justify-between text-[10px] text-[#5c5a54]"
          ]}>
            <span>{@month.start}</span>
            <span>{@month.today}</span>
            <span>{@month.end}</span>
          </div>
        </div>
      </div>
      <div class="mt-4 flex flex-wrap items-center gap-2">
        <span class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Show")}</span>
        <button
          :for={{value, label} <- scopes()}
          type="button"
          phx-click="scope"
          phx-value-scope={value}
          aria-pressed={to_string(value == @scope)}
          class={[
            "inline-flex cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[7px] border px-2 py-[3px] text-[11px] font-semibold",
            (value == @scope && "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]") ||
              "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
          ]}
          data-testid={"trust-scope-" <> value}
        >
          {label}
        </button>
      </div>
      <div class="mt-2.5 flex flex-col gap-1">
        <div
          :for={budget <- @budgets}
          class="flex items-center gap-1.5 rounded-[10px]"
          data-testid="trust-budget"
        >
          <button
            type="button"
            phx-click="budget"
            title={gettext("Change this budget")}
            class="mk-row grid min-w-0 flex-auto cursor-pointer grid-cols-[minmax(0,1fr)_auto_auto] items-center gap-x-2.5 gap-y-1.5 rounded-[10px] border-0 bg-transparent px-2 py-1.5 text-left text-[#1b1a18]"
          >
            <span class="flex min-w-0 items-center gap-[9px] max-[640px]:col-span-full">
              <span class={[
                "flex h-[26px] w-[26px] flex-none items-center justify-center rounded-lg",
                tile(budget.tone)
              ]}>
                <Components.glyph name={budget.icon} size={13} />
              </span>
              <span class="min-w-0 truncate text-[12.5px] font-bold text-[#17161a]">
                {budget.name}
              </span>
            </span>
            <span class="relative order-3 col-span-full block h-2 rounded-[4px] bg-[#f0efea]">
              <span
                class={["block h-2 rounded-[4px]", budget.bar]}
                style={"width: #{budget.pct}%"}
              ></span>
              <span
                class="absolute -top-[3px] -bottom-[3px] w-0.5 bg-[#a8a5a0]"
                style={"left: #{budget.warn}%"}
              ></span>
            </span>
            <span class={[Components.mono_font(), "text-right text-[11px] text-[#5c5a54]"]}>
              {Sample.money(budget.used)} / {Sample.money(budget.cap, 0)}
            </span>
            <span class={[
              "inline-flex items-center justify-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
              budget.pill
            ]}>
              {budget.state}
            </span>
          </button>
          <.link
            :if={budget_link(budget)}
            navigate={budget_link(budget)}
            title={gettext("Open it")}
            aria-label={gettext("Open it")}
            class={arrow("h-8 w-8")}
          >
            <Components.glyph name="chevr" size={13} stroke="2" />
          </.link>
          <span :if={!budget_link(budget)} class="h-8 w-8 flex-none" aria-hidden="true"></span>
        </div>
        <div
          :if={@budgets == []}
          class="flex flex-col items-center gap-1.5 px-3 py-6 text-center"
        >
          <div class="text-[13px] font-bold text-[#17161a]">{gettext("No budget of this kind")}</div>
          <div class={muted()}>{gettext("The site budget still covers everything.")}</div>
          <button type="button" phx-click="budget" class={[b2(), "mt-1.5"]}>
            {gettext("New budget")}
          </button>
        </div>
      </div>
      <div class="mt-3.5 text-[11.5px] leading-[1.6] font-medium text-[#6f6d68]">
        <span class="mr-[7px] inline-block h-[11px] w-0.5 bg-[#a8a5a0] align-[-1px]"></span>
        {gettext(
          "The mark is where the owner is warned. Every loop has a cap. Budgets overlap: a run counts against its workflow, its project, its person and the site. A budget is raised by the owner of the level above it: the project owner for a workflow, the site owner for a project and the site."
        )}
      </div>
    </div>
    """
  end

  defp scopes do
    [
      {"all", gettext("All")},
      {"workflow", gettext("Workflows")},
      {"team", gettext("Teams")},
      {"project", gettext("Projects")},
      {"person", gettext("People")}
    ]
  end

  defp bar(:past), do: "bg-[#b9b6f2]"
  defp bar(:over), do: "bg-[#c8546d]"
  defp bar(:today), do: "bg-[#5b57d6]"
  defp bar(:ahead), do: "bg-[#ecebe6]"

  defp budget_state(%{used: used, cap: cap, warn: warn}) do
    pct = min(100, round(used / cap * 100))

    {state, pill, bar} =
      cond do
        pct >= 100 -> {gettext("Held"), "bg-[#fbeef1] text-[#a23a52]", "bg-[#c8546d]"}
        pct >= warn -> {gettext("Near limit"), "bg-[#fdf3dc] text-[#8a5a00]", "bg-[#e0a23a]"}
        true -> {gettext("On track"), "bg-[#edf7f1] text-[#177a53]", "bg-[#5b57d6]"}
      end

    %{pct: pct, state: state, pill: pill, bar: bar}
  end

  defp budget_link(%{kind: :workflow, name: name}),
    do: Routes.workflows_path() <> "?" <> URI.encode_query(%{"q" => name})

  defp budget_link(%{kind: :project}), do: Routes.projects_path()
  defp budget_link(%{kind: :person}), do: Routes.people_path()
  defp budget_link(_team), do: nil

  defp today(assigns) do
    today = Sample.today()
    assigns = assign(assigns, :today, today)

    ~H"""
    <div class="mk-in" data-testid="trust-budget-today">
      <div class="mt-4 grid grid-cols-[200px_minmax(0,1fr)] items-end gap-[18px] max-[640px]:grid-cols-1">
        <div>
          <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Today, so far")}</div>
          <div class="mt-[5px] flex items-baseline gap-[7px]">
            <span class={[
              "h-10 overflow-hidden text-[34px] font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}>
              <span class="mk-tick">{Sample.money(@today.used)}</span>
            </span>
            <span class={muted()}>{gettext("of %{cap}", cap: Sample.money(@today.cap))}</span>
          </div>
          <div class="mt-1 text-[11.5px] font-bold text-[#177a53]">{@today.note}</div>
        </div>
        <div>
          <div class="relative flex h-[84px] items-end gap-[3px]">
            <span
              :for={hour <- @today.hours}
              title={hour.tip}
              class={["flex-[1_1_0] rounded-t-[3px]", bar(hour.tone)]}
              style={"height: #{hour.h}px"}
            ></span>
          </div>
          <div class={[
            Components.mono_font(),
            "mt-[5px] flex justify-between text-[10px] text-[#5c5a54]"
          ]}>
            <span :for={hour <- ~w(00:00 06:00 12:00 18:00 24:00)}>{hour}</span>
          </div>
        </div>
      </div>
      <div class="mt-4 text-[10.5px] font-bold text-[#6f6d68]">{gettext("Where it went today")}</div>
      <div class="mt-2 flex flex-col gap-1">
        <.link
          :for={spender <- @today.spenders}
          navigate={Routes.workflows_path() <> "?" <> URI.encode_query(%{"q" => spender.name})}
          class="mk-row grid grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)_70px] items-center gap-3 rounded-[10px] px-2 py-[7px] text-inherit no-underline"
        >
          <span class="min-w-0">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{spender.name}</span>
            <span class="block text-[11px] font-medium text-[#6f6d68]">{spender.note}</span>
          </span>
          <span class="h-2 rounded-[4px] bg-[#f0efea]">
            <span
              class="block h-2 rounded-[4px] bg-[#5b57d6]"
              style={"width: #{round(spender.value / @today.used * 100)}%"}
            ></span>
          </span>
          <span class={[Components.mono_font(), "text-right text-[11px] text-[#17161a]"]}>
            {Sample.money(spender.value)}
          </span>
        </.link>
      </div>
      <div class="mt-3.5 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "The day ends at midnight in the site's time zone. A day that passes its limit holds every run that needs a model until the next day, or until the owner raises it."
        )}
      </div>
    </div>
    """
  end

  defp models(assigns) do
    models = Sample.models()
    total = Enum.sum_by(models, & &1.value)
    assigns = assign(assigns, models: models, total: total)

    ~H"""
    <div class="mk-in" data-testid="trust-budget-model">
      <div class="mt-4 flex h-3.5 gap-0.5 overflow-hidden rounded-[7px]">
        <span
          :for={model <- @models}
          title={model.name}
          style={"flex: #{round(model.value)} 1 0; background: #{model.color}"}
        ></span>
      </div>
      <div class="mt-3 flex flex-col gap-1">
        <button
          :for={model <- @models}
          type="button"
          phx-click="open"
          phx-value-what="model"
          phx-value-key={model.key}
          class="mk-row grid w-full cursor-pointer grid-cols-[12px_minmax(0,1.3fr)_minmax(0,1fr)_62px_76px] items-center gap-3 rounded-[10px] border-0 bg-transparent p-2 text-left text-[#1b1a18]"
        >
          <span class="h-3 w-3 rounded-[3px]" style={"background: #{model.color}"}></span>
          <span class="min-w-0">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{model.name}</span>
            <span class="block text-[11px] font-medium text-[#6f6d68]">{model.note}</span>
          </span>
          <span class="text-[11.5px] font-medium text-[#6f6d68]">{model.calls}</span>
          <span class={[Components.mono_font(), "text-right text-[11px] text-[#5c5a54]"]}>
            {round(model.value / @total * 100)}%
          </span>
          <span class={[Components.mono_font(), "text-right text-[11px] font-semibold text-[#17161a]"]}>
            {Sample.money(model.value)}
          </span>
        </button>
      </div>
      <div class="mt-3.5 flex flex-wrap gap-3.5">
        <.link navigate={Routes.settings_path("models")} class={link_class()}>
          {gettext("Models and prices")}
        </.link>
        <.link navigate={Routes.settings_path("models")} class={link_class()}>
          {gettext("Coding agents")}
        </.link>
      </div>
    </div>
    """
  end

  ## The ledger

  @doc """
  The ledger: kept by kind (with each kind's count), found by words (`MishkaAutomation.Trust.LedgerSearch`),
  its entries a stream, newest first, a page at a time. Kept also to what nobody made (`alone`) or
  to a period (`period`, `"today"` or `"month"`), it says so with a link back to `every` entry.
  """
  attr(:entries, :any, required: true)
  attr(:counts, :map, required: true)
  attr(:kind, :string, default: nil)
  attr(:alone, :boolean, default: false)
  attr(:period, :string, default: nil)
  attr(:every, :string, default: nil)
  attr(:q, :string, default: nil)
  attr(:shown, :integer, required: true)
  attr(:more?, :boolean, default: false)
  attr(:loading?, :boolean, default: false)

  attr(:failed, :string,
    default: nil,
    doc: "the read that failed (`\"ledger\"`, `\"ledger_more\"`), which Try again reads again"
  )

  attr(:user, :map, required: true)
  attr(:all_sites, :boolean, default: false)

  def ledger(assigns) do
    kept? = assigns.alone or Enum.any?([assigns.kind, assigns.q, assigns.period])
    assigns = assign(assigns, :kept?, kept?)

    ~H"""
    <section id="ledger" class={[card(), "scroll-mt-20 p-5"]} data-testid="trust-ledger">
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="flex items-center gap-[9px]">
          <h2 class={[title_class(), Components.space_font()]}>{gettext("The ledger")}</h2>
          <span class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold text-[#3a382f]">
            {gettext("append only")}
          </span>
        </div>
        <button
          type="button"
          phx-click="export"
          class={b2("h-8 text-xs")}
          data-testid="trust-ledger-export"
        >
          <Components.glyph name="download" size={13} />
          {gettext("Export")}
        </button>
      </div>
      <div class="mt-3 flex flex-wrap items-center gap-2">
        <Components.segmented
          options={[
            %{value: "all", label: gettext("All"), count: @counts[:all] || 0},
            %{value: "raised", label: gettext("Raised"), count: @counts[:raised] || 0},
            %{value: "dropped", label: gettext("Dropped"), count: @counts[:dropped] || 0},
            %{value: "refused", label: gettext("Refused"), count: @counts[:refused] || 0}
          ]}
          value={@kind || "all"}
          event="ledger_kind"
          param="kind"
          label={gettext("Kind of entry")}
          testid="trust-ledger-kind"
        />
        <div
          class={[
            "relative flex-[1_1_150px] [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
            "[&_input]:h-[34px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
            "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
          ]}
          data-testid="trust-ledger-search"
        >
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id="trust-ledger-search-form"
            resource={MishkaAutomation.Trust.LedgerSearch}
            current_user={@user}
            submit={:external}
            defaults={%{q: @q}}
          />
          <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68]">
            <Components.glyph name="search" size={14} />
          </span>
        </div>
      </div>
      <div
        :if={@alone or @period}
        class="mt-2.5 flex flex-wrap items-center gap-2 text-[11.5px] font-semibold text-[#3a382f]"
        data-testid="trust-ledger-kept"
      >
        <span class="rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px]">
          {kept_to(@alone, @period)}
        </span>
        <.link
          :if={@every}
          patch={@every}
          class="font-bold text-[#4f4bcc] no-underline"
          data-testid="trust-ledger-every"
        >
          {gettext("Show every entry")}
        </.link>
      </div>
      <div class="mt-3.5 flex flex-col" id="trust-ledger-entries" phx-update="stream">
        <button
          :for={{dom_id, entry} <- @entries}
          id={dom_id}
          type="button"
          phx-click="open"
          phx-value-what="entry"
          phx-value-key={entry.id}
          class="mk-row group flex w-full cursor-pointer gap-[11px] rounded-[10px] border-0 bg-transparent px-1.5 text-left text-[#1b1a18]"
          data-testid="trust-ledger-entry"
          data-kind={entry.kind}
        >
          <span class="flex w-[22px] flex-none flex-col items-center pt-1.5">
            <span class={[
              Components.mono_font(),
              "flex h-[22px] w-[22px] flex-none items-center justify-center rounded-full text-[10px] font-bold",
              entry_class(entry.tone)
            ]}>
              {entry.to}
            </span>
            <span class="min-h-2 w-0.5 flex-auto bg-[#ecebe6] group-last:bg-transparent"></span>
          </span>
          <span class="min-w-0 flex-auto pt-1.5 pb-3">
            <span class="flex items-baseline justify-between gap-2">
              <span class="text-[12.5px] font-bold text-[#17161a]">{entry.what}</span>
              <span class={[
                Components.mono_font(),
                "text-[10.5px] whitespace-nowrap text-[#5c5a54]"
              ]}>
                {entry.at}
              </span>
            </span>
            <span
              class="line-clamp-2 text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="trust-ledger-why"
            >
              <Components.site_label
                :if={@all_sites and entry.site}
                name={entry.site}
                class="mr-1.5"
              />
              {entry.why}
            </span>
          </span>
        </button>
      </div>
      <div
        :if={@loading? and @shown == 0}
        class="flex flex-col gap-3 py-2"
        data-testid="trust-ledger-loading"
      >
        <div :for={_ <- 1..3} class="mk-skel h-9 rounded-[10px]"></div>
      </div>
      <div
        :if={@failed}
        role="alert"
        class="flex flex-col items-center gap-3 px-3 py-6 text-center"
        data-testid="trust-ledger-error"
      >
        <p class="m-0 text-[13px] font-semibold text-[#a23a52]">
          {gettext("The ledger could not be read.")}
        </p>
        <button
          type="button"
          phx-click="panel_retry"
          phx-value-key={@failed}
          class={b2()}
          data-testid="trust-ledger-retry"
        >
          {gettext("Try again")}
        </button>
      </div>
      <div
        :if={!@loading? and !@failed and @shown == 0}
        class="flex flex-col items-center gap-1.5 px-3 py-6 text-center"
        data-testid="trust-ledger-empty"
      >
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="search" size={17} />
        </span>
        <div :if={@kept?} class="text-[13px] font-bold text-[#17161a]">
          {gettext("Nothing in the ledger matches")}
        </div>
        <div :if={@kept?} class={muted()}>
          {gettext("Try another word, or show every entry.")}
        </div>
        <.link
          :if={@kept?}
          patch={Routes.trust_path() <> "#ledger"}
          class={[b2(), "mt-1.5"]}
        >
          {gettext("Show everything")}
        </.link>
        <div :if={!@kept?} class="text-[13px] font-bold text-[#17161a]">
          {gettext("Nothing in the ledger yet")}
        </div>
        <div :if={!@kept?} class={muted()}>
          {gettext("Every raise, drop and refusal is written here, with who and why.")}
        </div>
      </div>
      <div :if={@shown > 0} class="flex flex-wrap items-center justify-between gap-2">
        <span class="text-[11.5px] font-medium text-[#6f6d68]" data-testid="trust-ledger-foot">
          {foot(@shown, @counts, @kind, @q || @alone || @period)}
        </span>
        <button
          :if={@more? and !@failed}
          type="button"
          phx-click="ledger_more"
          class={b2("h-8 text-xs")}
          data-testid="trust-ledger-more"
        >
          {gettext("Show more")}
        </button>
      </div>
    </section>
    """
  end

  defp kept_to(true, "today"), do: gettext("Dropped by itself today")
  defp kept_to(true, "month"), do: gettext("Dropped by itself this month")
  defp kept_to(true, _always), do: gettext("Dropped by itself")
  defp kept_to(false, "today"), do: gettext("Today")
  defp kept_to(false, _month), do: gettext("This month")

  defp entry_class(:ok), do: "bg-[#edf7f1] text-[#177a53]"
  defp entry_class(:danger), do: "bg-[#fbeef1] text-[#a23a52]"
  defp entry_class(_mute), do: "bg-[#f2f1ec] text-[#5c5a54]"

  # Words, or a ledger kept to what nobody made or to a period, count only what matches.
  defp foot(shown, _counts, _kind, kept) when kept not in [nil, false, ""],
    do: ngettext("Showing 1 entry that matches.", "Showing %{count} entries that match.", shown)

  defp foot(shown, counts, kind, _kept) do
    total = counts[(kind && String.to_existing_atom(kind)) || :all] || shown

    gettext(
      "Showing %{shown} of %{total} entries since the site began. Older ones are in the export.",
      shown: shown,
      total: total
    )
  end

  ## Blocked at run time

  @doc """
  The site's blocklist on the dark box (`MishkaAutomationWeb.Trust.Rules.blocked/2`): each rule
  with its refusals this month, pressed for its drawer, and "Add a rule".
  """
  attr(:rules, :list, required: true)
  attr(:all_sites, :boolean, default: false)

  def blocked(assigns) do
    ~H"""
    <section
      id="trust-blocked"
      class="scroll-mt-20 rounded-[18px] bg-[#17161a] px-5 py-[18px] text-white"
      data-testid="trust-blocked"
    >
      <div class="flex flex-wrap items-center gap-2 text-[13px] font-bold">
        <Components.glyph name="shield" size={15} />
        <span class="flex-auto">{gettext("Blocked at run time, at every level")}</span>
        <button
          type="button"
          phx-click="block"
          class="mk-btn cursor-pointer rounded-[8px] border border-[#2c2a31] bg-[#1f1e24] px-2.5 py-1 text-[11px] font-semibold text-[#d8d6d0]"
          data-testid="trust-blocked-add"
        >
          {gettext("Add a rule")}
        </button>
      </div>
      <div
        :if={@rules == []}
        class="mt-2.5 rounded-[9px] border border-dashed border-[#2c2a31] px-2.5 py-2 text-[11.5px] font-medium text-[#8a877f]"
        data-testid="trust-blocked-empty"
      >
        {gettext(
          "Nothing is blocked. Add a step type or a tool that no workflow may run, at any level."
        )}
      </div>
      <div class="mt-2.5 flex flex-col gap-1.5">
        <button
          :for={rule <- @rules}
          type="button"
          phx-click="open"
          phx-value-what="blocked"
          phx-value-key={rule.key}
          class={[
            Components.mono_font(),
            "mk-btn flex w-full cursor-pointer justify-between gap-2.5 rounded-[9px] border border-[#2c2a31] bg-[#1f1e24] px-2.5 py-[7px] text-left text-[11px] leading-[1.32]!"
          ]}
          data-testid="trust-blocked-rule"
        >
          <span class="min-w-0 text-[#f08aa0]">
            {rule.rule}
            <span :if={@all_sites and rule.site} class="ml-1.5 text-[#8a877f]">· {rule.site}</span>
          </span>
          <span class="flex-none text-[#8a877f]">{rule.hits}</span>
        </button>
      </div>
      <div class="mt-3 text-xs leading-[1.55] font-medium text-[#b3b0a8]">
        {gettext("An agent cannot change its own instructions, tools, schedule or level.")}
      </div>
    </section>
    """
  end

  ## The drawer

  @doc """
  The body of the page's one drawer, for what was pressed (`drawer`): a kind of step, a risk
  class, a line of the gate, a ledger entry, a blocked rule or a model. `head/1` gives its title,
  sub, icon, tone and chips.
  """
  attr(:drawer, :map, required: true)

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
        <div class="flex flex-wrap gap-1.5" data-testid="trust-drawer-kind-steps">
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
        <p class={text_class()} data-testid="trust-drawer-kind-month">{@kind.month}</p>
      </Components.drawer_section>
      <Components.drawer_note tone={:info}>
        {gettext(
          "The engine decides this when the step runs, from what its step type or tool does. A prompt cannot change it. A step can be set stricter in the builder, never looser."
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
        <Components.drawer_rows rows={[
          {gettext("Asked a person"), ngettext("1 time", "%{count} times", @risk.asked)},
          {gettext("Ran without a person"), gettext("never")}
        ]} />
      </Components.drawer_section>
      <Components.drawer_note tone={:danger}>
        {gettext(
          "No level, budget or prompt can lift this. A tool gets its risk class from the plugin that brings it, and only a master can change it."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  def drawer_body(%{drawer: %{what: :line, line: line}} = assigns) do
    assigns = assign(assigns, :line, line)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-line">
      <Components.drawer_section title={gettext("What the gate asks")}>
        <p class={text_class()}>{@line.asks}</p>
      </Components.drawer_section>
      <Components.drawer_section title={
        (@line.on? && gettext("What is on record")) || gettext("What is there now")
      }>
        <p class={text_class()} data-testid="trust-drawer-line-text">{@line.text}</p>
      </Components.drawer_section>
      <Components.drawer_section :if={@line.on? and @line.entry} title={gettext("The record")}>
        <Components.drawer_rows rows={record_rows(@line.entry)} />
      </Components.drawer_section>
      <Components.drawer_note :if={@line.measured?} tone={:info}>
        {gettext(
          "Measured from its runs since its last level change. It cannot be put on record by hand."
        )}
      </Components.drawer_note>
      <Components.drawer_note :if={!@line.on?} tone={:danger}>
        {gettext("Until this is on record the raise cannot be approved.")}
      </Components.drawer_note>
    </div>
    """
  end

  def drawer_body(%{drawer: %{what: :entry, entry: entry}} = assigns) do
    assigns = assign(assigns, :entry, entry)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-entry">
      <Components.drawer_section title={gettext("The entry")}>
        <Components.drawer_rows rows={[
          {gettext("When"), @entry.at},
          {gettext("By"), @entry.by},
          {gettext("Kind"), entry_kind(@entry)}
        ]} />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Why")}>
        <p class={text_class()} data-testid="trust-drawer-entry-why">{@entry.reason}</p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Evidence at that time")}>
        <p class={text_class()}>{@entry.evidence}</p>
      </Components.drawer_section>
      <Components.drawer_note>
        {gettext(
          "The ledger is append only. An entry is never changed or removed. A wrong raise is fixed by a new entry."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  def drawer_body(%{drawer: %{what: :blocked, rule: rule}} = assigns) do
    assigns = assign(assigns, :rule, rule)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-blocked">
      <Components.drawer_section title={gettext("Why it is blocked")}>
        <p class={text_class()}>{@rule.why}</p>
      </Components.drawer_section>
      <Components.drawer_section :if={@rule.last != []} title={gettext("Who tried")}>
        <Components.drawer_list items={
          for {title, note} <- @rule.last, do: %{title: title, note: note, tone: :danger}
        } />
      </Components.drawer_section>
      <Components.drawer_note :if={@rule.last == []} tone={:ok}>
        {gettext("Nobody has tried it.")}
      </Components.drawer_note>
      <Components.drawer_section :if={@rule.site} title={gettext("Site")}>
        <p class={text_class()}>{@rule.site}</p>
      </Components.drawer_section>
      <Components.drawer_note>
        {gettext(
          "An agent cannot change its own instructions, tools, schedule or level. These rules are checked by the engine, outside any prompt."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  def drawer_body(%{drawer: %{what: :model, model: model}} = assigns) do
    assigns = assign(assigns, :model, model)

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-drawer-model">
      <Components.drawer_section title={gettext("This month")}>
        <Components.drawer_rows rows={[
          {gettext("Spent"), Sample.money(@model.value)},
          {gettext("Used"), @model.calls},
          {gettext("What it is used for"), @model.note}
        ]} />
      </Components.drawer_section>
    </div>
    """
  end

  def drawer_body(assigns), do: ~H""

  defp record_rows(entry) do
    rows = [
      {gettext("Put on record by"), entry["put_by"] || gettext("someone")},
      {gettext("When"), entry["at"] || day_of(entry["put_at"])},
      {gettext("By"), entry["by"]},
      {gettext("Shown by"), entry["link"]},
      {gettext("Counts for"), gettext("this request only")}
    ]

    Enum.reject(rows, &(elem(&1, 1) in [nil, ""]))
  end

  defp day_of(nil), do: nil

  defp day_of(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> Page.day(at)
      _bad -> nil
    end
  end

  defp entry_kind(%{kind: :raised}), do: gettext("Raised")
  defp entry_kind(%{kind: :refused}), do: gettext("Refused")
  defp entry_kind(%{kind: :undone}), do: gettext("Taken back")
  defp entry_kind(%{alone?: true}), do: gettext("Dropped by itself")
  defp entry_kind(_dropped), do: gettext("Dropped")

  @doc "The drawer's head for what was pressed: `%{title, sub, icon, tone, chips}`."
  @spec head(map()) :: map()
  def head(%{what: :kind, kind: kind}),
    do: %{
      title: kind.name,
      sub: gettext("A kind of step · %{eg}", eg: kind.eg),
      icon: kind.icon,
      tone: kind_tone(kind.tone),
      chips: (kind.sample? && [sample()]) || []
    }

  def head(%{what: :risk, risk: risk}),
    do: %{
      title: risk.name,
      sub: gettext("A risk class: it waits for a person at every level"),
      icon: "key",
      tone: :danger,
      chips: [{:danger, gettext("Always a person")}]
    }

  def head(%{what: :line, line: line, request: request}),
    do: %{
      title: line.name,
      sub:
        gettext("%{name} · level %{from} to %{to}",
          name: request.name,
          from: request.from,
          to: request.to
        ),
      icon: (line.on? && "checkc") || "warn",
      tone: (line.on? && :ok) || :danger,
      chips: [
        (line.on? && {:ok, gettext("On record")}) || {:danger, gettext("Not on record")}
      ]
    }

  def head(%{what: :entry, entry: entry}),
    do: %{
      title: entry.what,
      sub: entry.at,
      icon: entry_icon(entry.kind),
      tone: entry.tone,
      chips: [{entry.tone, entry_kind(entry)}]
    }

  def head(%{what: :blocked, rule: rule}),
    do: %{
      title: rule.rule,
      sub: gettext("Blocked at run time, at every level"),
      icon: "shield",
      tone: :danger,
      chips: [{(rule.refused == 0 && :mute) || :danger, rule.hits}]
    }

  def head(%{what: :model, model: model}),
    do: %{
      title: model.name,
      sub: gettext("Spend this month on this site"),
      icon: "spark",
      tone: :info,
      chips: [sample()]
    }

  def head(_nothing), do: %{title: nil, sub: nil, icon: nil, tone: :info, chips: []}

  defp sample, do: {:warn, gettext("Sample")}

  defp kind_tone(:bad), do: :danger
  defp kind_tone(:warn), do: :warn
  defp kind_tone(_tone), do: :info

  defp entry_icon(:raised), do: "trend"
  defp entry_icon(:dropped), do: "warn"
  defp entry_icon(:undone), do: "undo"
  defp entry_icon(_refused), do: "x"
end
