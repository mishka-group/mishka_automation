# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Components do
  @moduledoc """
  The shared pieces of every Automation admin page, drawn the way the design draws them
  (`develop/mishka_automation_design`, the shared macros in `kit2/macros.json` and the shell in
  `kit2/shell.html`). A page builds from these and never restyles one in place: a change to how a
  card or a pill looks is made here once.

  Names avoid the ones `MishkaCmsCore.CoreComponents` already imports into every admin LiveView
  (`header`, `table`, `input`, `list`, `modal`, `flash`), so a page can import both.

  Colours, labels and icons of states, kinds and levels come from `MishkaAutomationWeb.Design`.
  The motion (pulsing dots, the moving stripes of a running step, the shimmer of a skeleton) needs
  keyframes the admin stylesheet does not carry, so every page renders `design_styles/1` once, with
  the page's CSP nonce.

  Every control and every block a test or a person reaches for carries a `data-testid`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Design.Icons

  @space "font-['Space_Grotesk',sans-serif]"
  @serif "font-['Newsreader',serif]"
  @mono "font-['JetBrains_Mono',ui-monospace,monospace]"

  @doc false
  def space_font, do: @space
  @doc false
  def mono_font, do: @mono

  @doc "The design's serif, the font of a page's title."
  @spec serif_font() :: String.t()
  def serif_font, do: @serif

  ## Motion

  @doc """
  The keyframes and hover rules of the design, as one `<style>` with the page's CSP nonce. Render
  it once per page, at the top. Reduced motion is respected: every loop stops, and meaning stays
  in colour, words and icons.
  """
  attr(:nonce, :string, default: nil)

  def design_styles(assigns) do
    ~H"""
    <style nonce={@nonce} data-testid="automation-styles">
      @keyframes mk-pulse-g{0%{box-shadow:0 0 0 0 rgba(31,157,107,.5)}70%{box-shadow:0 0 0 7px rgba(31,157,107,0)}100%{box-shadow:0 0 0 0 rgba(31,157,107,0)}}
      @keyframes mk-pulse-i{0%{box-shadow:0 0 0 0 rgba(109,105,230,.55)}70%{box-shadow:0 0 0 7px rgba(109,105,230,0)}100%{box-shadow:0 0 0 0 rgba(109,105,230,0)}}
      @keyframes mk-pulse-a{0%{box-shadow:0 0 0 0 rgba(224,162,58,.55)}70%{box-shadow:0 0 0 7px rgba(224,162,58,0)}100%{box-shadow:0 0 0 0 rgba(224,162,58,0)}}
      @keyframes mk-shimmer{0%{background-position:-240px 0}100%{background-position:240px 0}}
      @keyframes mk-stripes{0%{background-position:0 0}100%{background-position:24px 0}}
      @keyframes mk-in{from{opacity:0;transform:translateY(7px)}to{opacity:1;transform:none}}
      @keyframes mk-tick{from{transform:translateY(-40%);opacity:0}to{transform:none;opacity:1}}
      @keyframes mk-new{0%{background:#f2f1fc}100%{background:transparent}}
      @keyframes mk-caret{0%,49%{opacity:1}50%,100%{opacity:0}}
      .mk-pulse-g{animation:mk-pulse-g 2s infinite}
      .mk-pulse-i{animation:mk-pulse-i 1.6s infinite}
      .mk-pulse-a{animation:mk-pulse-a 2.4s infinite}
      .mk-stripes{background-image:repeating-linear-gradient(135deg,rgba(255,255,255,.35) 0 6px,transparent 6px 12px);background-size:24px 100%;animation:mk-stripes .8s linear infinite}
      .mk-skel{background:linear-gradient(90deg,#f0efea 0,#f7f6f3 50%,#f0efea 100%);background-size:480px 100%;animation:mk-shimmer 1.2s linear infinite}
      .mk-in{animation:mk-in .22s}
      .mk-tick{display:inline-block;animation:mk-tick .32s}
      .mk-new{animation:mk-new 2.4s}
      @keyframes mk-stale{to{height:0;overflow:hidden;visibility:hidden}}
      .mk-late{opacity:0;animation:mk-in .2s .2s forwards}
      .mk-stale{animation:mk-stale 0s .2s forwards}
      .mk-caret{animation:mk-caret 1s step-end infinite}
      .mk-row{transition:background .15s}.mk-row:hover{background:#faf9f6}
      .mk-card{transition:box-shadow .18s,transform .18s}.mk-card:hover{box-shadow:0 8px 22px rgba(30,28,24,.09);transform:translateY(-1px)}
      .mk-btn{transition:filter .15s,transform .1s}.mk-btn:hover{filter:brightness(1.05)}.mk-btn:active{transform:translateY(1px)}
      .mk-b2{transition:background .15s,border-color .15s}.mk-b2:hover{background:#f7f6f3;border-color:#dcdad3}
      .mk-field:focus,.mk-field:focus-visible{border-color:#8b87ea;box-shadow:0 0 0 3px rgba(109,105,230,.16)}
      @media (prefers-reduced-motion: reduce){.mk-pulse-g,.mk-pulse-i,.mk-pulse-a,.mk-stripes,.mk-skel,.mk-in,.mk-tick,.mk-new,.mk-caret{animation:none}.mk-late{opacity:1}.mk-card:hover{transform:none}}
    </style>
    """
  end

  ## Icons

  @doc "One design icon (`MishkaAutomationWeb.Design.Icons`), stroked in the current colour."
  attr(:name, :string, required: true)
  attr(:size, :integer, default: 16)
  attr(:stroke, :any, default: "1.7")
  attr(:class, :any, default: nil)

  def glyph(assigns) do
    assigns = assign(assigns, :d, Icons.path(assigns.name))

    ~H"""
    <svg
      :if={@d}
      width={@size}
      height={@size}
      viewBox="0 0 24 24"
      aria-hidden="true"
      fill="none"
      stroke="currentColor"
      stroke-width={@stroke}
      stroke-linecap="round"
      stroke-linejoin="round"
      class={["flex-none", @class]}
    >
      <path d={@d} />
    </svg>
    """
  end

  ## The head of a page

  @doc """
  The head every page starts with: the way back (an indigo line of crumbs), the title in the serif,
  an optional pill beside it, one short line under it, and the page's buttons on the right.

  A crumb is `%{label: "Workflows", navigate: "/admin/dashboard/automation/workflows"}`; the last
  one may have no `:navigate`.
  """
  attr(:title, :string, required: true)
  attr(:crumbs, :list, default: [])
  attr(:testid, :string, default: "page-head")
  slot(:pill)
  slot(:sub)
  slot(:actions)

  def page_head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-start justify-between gap-4" data-testid={@testid}>
      <div class="min-w-0 flex-[1_1_420px]">
        <div
          :if={@crumbs != []}
          class="text-[11px] font-bold uppercase tracking-[0.1em] text-[#4f4bcc]"
          data-testid="page-crumbs"
        >
          <span :for={{crumb, index} <- Enum.with_index(@crumbs)}>
            <span :if={index > 0} aria-hidden="true">{" · "}</span>
            <.link
              :if={crumb[:navigate]}
              navigate={crumb.navigate}
              class="text-inherit no-underline hover:text-[#3b37a8]"
            >
              {crumb.label}
            </.link>
            <span :if={!crumb[:navigate]}>{crumb.label}</span>
          </span>
        </div>
        <div class="mt-1.5 flex flex-wrap items-center gap-3">
          <h1 class={[
            "m-0 text-[32px] font-medium leading-[1.1] tracking-[-0.01em] text-[#17161a]",
            serif()
          ]}>
            {@title}
          </h1>
          {render_slot(@pill)}
        </div>
        <p :if={@sub != []} class="mt-2 mb-0 max-w-[760px] text-[13.5px] font-medium text-[#6f6d68]">
          {render_slot(@sub)}
        </p>
      </div>
      <div
        :if={@actions != []}
        class="flex max-w-full flex-none flex-wrap items-center justify-end gap-2.5"
      >
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  defp serif, do: @serif

  ## Surfaces

  @doc """
  A white card, the main surface of every page. With a `title` it gets the design's head row: an
  icon tile, the title, an optional muted line, and an optional "more" link on the right.
  """
  attr(:title, :string, default: nil)
  attr(:icon, :string, default: nil)
  attr(:sub, :string, default: nil)
  attr(:more, :string, default: nil, doc: "the words of the link on the right")
  attr(:more_navigate, :string, default: nil)
  attr(:class, :any, default: nil)
  attr(:body_class, :any, default: "p-5")
  attr(:testid, :string, default: nil)
  slot(:inner_block)
  slot(:tools, doc: "controls on the right of the head, beside the more link")

  def card(assigns) do
    ~H"""
    <section
      class={[
        "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
        @class
      ]}
      data-testid={@testid}
    >
      <div :if={@title} class="flex flex-wrap items-center gap-3 px-5 pt-[18px]">
        <span
          :if={@icon}
          class="flex h-8 w-8 flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#4f4bcc]"
        >
          <.glyph name={@icon} size={16} />
        </span>
        <div class="min-w-0 flex-1">
          <h2 class={[
            "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]",
            space_font()
          ]}>
            {@title}
          </h2>
          <div :if={@sub} class="text-xs font-medium text-[#6f6d68]">{@sub}</div>
        </div>
        {render_slot(@tools)}
        <.link
          :if={@more && @more_navigate}
          navigate={@more_navigate}
          class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
          data-testid={@testid && @testid <> "-more"}
        >
          {@more}
        </.link>
      </div>
      <div class={@body_class}>{render_slot(@inner_block)}</div>
    </section>
    """
  end

  @doc "A soft, lightly tinted panel inside a card."
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  def soft(assigns) do
    ~H"""
    <div
      class={["rounded-xl border border-[#ecebe6] bg-[#faf9f6]", @class]}
      data-testid={@testid}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  One number in a stat band: a small caps label, the number, and a note under it. With `navigate`
  the whole tile opens the list it counts, already filtered (the design's rule for a number).
  """
  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:note, :string, default: nil)
  attr(:tone, :atom, default: nil, values: [nil, :ok, :warn, :bad, :info, :mute, :blue])
  attr(:navigate, :string, default: nil)
  attr(:testid, :string, default: nil)

  def stat_tile(assigns) do
    ~H"""
    <.link
      :if={@navigate}
      navigate={@navigate}
      class="mk-card block rounded-2xl border border-[#ecebe6] bg-white p-4 text-inherit no-underline shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid={@testid}
    >
      <.stat_tile_body label={@label} value={@value} note={@note} tone={@tone} />
    </.link>
    <div
      :if={!@navigate}
      class="rounded-2xl border border-[#ecebe6] bg-white p-4 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid={@testid}
    >
      <.stat_tile_body label={@label} value={@value} note={@note} tone={@tone} />
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:value, :any, required: true)
  attr(:note, :string, default: nil)
  attr(:tone, :atom, default: nil)

  defp stat_tile_body(assigns) do
    ~H"""
    <div class="flex items-center gap-2 text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#5c5a54]">
      <span :if={@tone} class={["h-2 w-2 rounded-full", Design.tone(@tone).dot]}></span>
      {@label}
    </div>
    <div class={[
      "mt-2 overflow-hidden text-[28px] font-semibold leading-none tracking-[-0.02em] text-[#17161a]",
      space_font()
    ]}>
      <span class="mk-tick" id={"tick-#{:erlang.phash2({@label, @value})}"}>{@value}</span>
    </div>
    <div :if={@note} class="mt-1.5 text-xs font-medium text-[#6f6d68]">{@note}</div>
    """
  end

  ## Pills, chips and dots

  @doc """
  A pill for one entry of `MishkaAutomationWeb.Design` (a workflow or run state, a kind of card).
  A state that is happening now pulses its dot; every pulsing dot has its words beside it.
  """
  attr(:entry, :map, required: true)
  attr(:testid, :string, default: nil)
  attr(:class, :any, default: nil)

  def pill(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
        @entry.bg,
        @entry.fg,
        @class
      ]}
      data-testid={@testid}
    >
      <span class={["h-1.5 w-1.5 flex-none rounded-full", @entry.dot, @entry[:pulse]]}></span>
      {@entry.label}
    </span>
    """
  end

  @doc "The pill of a workflow state (`:failing`, `:waiting`, `:running`, `:healthy`, `:paused`, `:draft`)."
  attr(:state, :atom, required: true)
  attr(:testid, :string, default: "workflow-state")

  def state_pill(assigns) do
    ~H"""
    <.pill entry={Design.workflow_state(@state)} testid={@testid} />
    """
  end

  @doc "The pill of a run state (`:run`, `:wait`, `:timer`, `:fail`, `:ok`, `:asked`, `:stopped`, `:sandbox`)."
  attr(:state, :atom, required: true)
  attr(:testid, :string, default: "run-state")

  def run_pill(assigns) do
    ~H"""
    <.pill entry={Design.run_state(@state)} testid={@testid} />
    """
  end

  @doc "A level, as the design draws it: `L2` on its colour of the ramp, its rule as the title."
  attr(:level, :integer, required: true, values: [1, 2, 3, 4])
  attr(:show_rule, :boolean, default: false)
  attr(:testid, :string, default: "level")

  def level_pill(assigns) do
    assigns = assign(assigns, :entry, Design.level(assigns.level))

    ~H"""
    <span class="inline-flex items-center gap-2" data-testid={@testid} title={@entry.rule}>
      <span class={[
        "inline-flex h-[22px] min-w-[28px] items-center justify-center rounded-[7px] px-1.5 text-[11px] font-extrabold",
        @entry.bg,
        @entry.fg
      ]}>
        L{@level}
      </span>
      <span :if={@show_rule} class="text-xs font-semibold text-[#3a382f]">{@entry.rule}</span>
    </span>
    """
  end

  @doc "The square tile of a step kind (`MishkaAutomationWeb.Design.step_kinds/0`), with its icon."
  attr(:kind, :atom, required: true)
  attr(:size, :integer, default: 30)
  attr(:testid, :string, default: nil)

  def kind_tile(assigns) do
    assigns = assign(assigns, :entry, Design.step_kind(assigns.kind))

    ~H"""
    <span
      class={[
        "flex flex-none items-center justify-center rounded-[10px]",
        @entry.bg,
        @entry.fg
      ]}
      style={"width: #{@size}px; height: #{@size}px"}
      title={@entry.label}
      data-testid={@testid}
    >
      <.glyph name={@entry.icon} size={div(@size, 2)} />
    </span>
    """
  end

  @doc "A small neutral chip: a fact, a tag, a name."
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  def chip(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold text-[#3a382f]",
        @class
      ]}
      data-testid={@testid}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc "A dot. With a `tone` that is happening now (`:ok` live, `:info` running, `:warn` waiting) and `live`, it pulses."
  attr(:tone, :atom, required: true, values: [:ok, :warn, :bad, :info, :mute, :blue])
  attr(:live, :boolean, default: false)
  attr(:size, :integer, default: 8)

  def dot(assigns) do
    pulse = %{ok: "mk-pulse-g", info: "mk-pulse-i", warn: "mk-pulse-a"}
    assigns = assign(assigns, :pulse, assigns.live && Map.get(pulse, assigns.tone))

    ~H"""
    <span
      class={["inline-block flex-none rounded-full", Design.tone(@tone).dot, @pulse]}
      style={"width: #{@size}px; height: #{@size}px"}
    ></span>
    """
  end

  @doc "A round avatar with initials."
  attr(:name, :string, required: true)
  attr(:class, :any, default: "bg-[#f2f1fc] text-[#4f4bcc]")

  def avatar(assigns) do
    initials =
      assigns.name
      |> String.split(~r/\s+/, trim: true)
      |> Enum.take(2)
      |> Enum.map_join(&String.first/1)
      |> String.upcase()

    assigns = assign(assigns, :initials, initials)

    ~H"""
    <span
      class={[
        "inline-flex h-6 w-6 flex-none items-center justify-center rounded-full text-[9.5px] font-extrabold",
        @class
      ]}
      title={@name}
    >
      {@initials}
    </span>
    """
  end

  ## Buttons

  @doc """
  A button or a link that looks like one. `:primary` is the indigo gradient (one per place),
  `:secondary` the white one, `:icon` the small square with only an icon (it needs `label` for the
  screen reader), `:danger` the rose one for an action that removes.

  With `navigate` or `patch` it is a link; otherwise a `<button>`, and `rest` carries `phx-click`.
  """
  attr(:variant, :atom, default: :secondary, values: [:primary, :secondary, :icon, :danger])
  attr(:icon, :string, default: nil)
  attr(:label, :string, default: nil)
  attr(:navigate, :string, default: nil)
  attr(:patch, :string, default: nil)
  attr(:type, :string, default: "button")
  attr(:class, :any, default: nil)
  attr(:rest, :global, include: ~w(disabled form name value aria-pressed aria-expanded))
  slot(:inner_block)

  def action_button(%{navigate: nav, patch: patch} = assigns)
      when is_binary(nav) or is_binary(patch) do
    assigns = assign(assigns, :classes, button_classes(assigns.variant))

    ~H"""
    <.link
      navigate={@navigate}
      patch={@patch}
      class={[@classes, @class]}
      aria-label={@variant == :icon && @label}
      {@rest}
    >
      <.glyph :if={@icon} name={@icon} size={14} />
      <span :if={@variant != :icon}>{render_slot(@inner_block) || @label}</span>
    </.link>
    """
  end

  def action_button(assigns) do
    assigns = assign(assigns, :classes, button_classes(assigns.variant))

    ~H"""
    <button
      type={@type}
      class={[@classes, "disabled:cursor-not-allowed disabled:opacity-60", @class]}
      aria-label={@variant == :icon && @label}
      {@rest}
    >
      <.glyph :if={@icon} name={@icon} size={14} />
      <span :if={@variant != :icon}>{render_slot(@inner_block) || @label}</span>
    </button>
    """
  end

  defp button_classes(:primary),
    do:
      "mk-btn inline-flex h-10 cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[17px] text-[13px] font-bold text-white no-underline shadow-[0_5px_14px_rgba(79,75,204,0.28)]"

  defp button_classes(:secondary),
    do:
      "mk-b2 inline-flex h-9 cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"

  defp button_classes(:icon),
    do:
      "mk-b2 flex h-[30px] w-[30px] flex-none cursor-pointer items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54]"

  defp button_classes(:danger),
    do:
      "mk-btn inline-flex h-10 cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border-0 bg-[#c8546d] px-[17px] text-[13px] font-bold text-white no-underline"

  ## Choosing one of a few

  @doc """
  The segmented control: a few views of the same list, the current one white and raised, each
  with an optional count. Each option is `%{value: "running", label: "Running", count: 37}`.
  A press sends `event` with `phx-value-<param>` set to the option's value.
  """
  attr(:options, :list, required: true)
  attr(:value, :any, required: true)
  attr(:event, :string, required: true)
  attr(:param, :string, default: "value")
  attr(:target, :any, default: nil)
  attr(:label, :string, required: true, doc: "what the control chooses, for the screen reader")
  attr(:testid, :string, default: "segmented")

  def segmented(assigns) do
    ~H"""
    <div
      role="group"
      aria-label={@label}
      class="flex w-fit gap-[3px] rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px]"
      data-testid={@testid}
    >
      <button
        :for={option <- @options}
        type="button"
        phx-click={@event}
        phx-target={@target}
        {%{"phx-value-#{@param}" => option.value}}
        aria-pressed={to_string(on?(option, @value))}
        data-testid={"#{@testid}-#{option.value}"}
        class={[
          "flex h-7 cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[7px] border-0 px-3 text-[11.5px] font-bold transition-[background] duration-150",
          on?(option, @value) && "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.08)]",
          !on?(option, @value) && "bg-transparent text-[#5c5a54]"
        ]}
      >
        {option.label}
        <.count :if={option[:count] != nil} value={option.count} on={on?(option, @value)} />
      </button>
    </div>
    """
  end

  @doc """
  Underlined tabs: the parts of one thing (a workflow's Runs, Versions, Trust). Same options and
  event as `segmented/1`.
  """
  attr(:options, :list, required: true)
  attr(:value, :any, required: true)
  attr(:event, :string, required: true)
  attr(:param, :string, default: "tab")
  attr(:target, :any, default: nil)
  attr(:testid, :string, default: "tabs")

  def tabs(assigns) do
    ~H"""
    <div role="tablist" class="flex flex-wrap gap-0.5 border-b border-[#ecebe6]" data-testid={@testid}>
      <button
        :for={option <- @options}
        type="button"
        role="tab"
        aria-selected={to_string(on?(option, @value))}
        phx-click={@event}
        phx-target={@target}
        {%{"phx-value-#{@param}" => option.value}}
        data-testid={"#{@testid}-#{option.value}"}
        class={[
          "-mb-px inline-flex cursor-pointer items-center gap-[7px] border-0 border-b-2 bg-transparent px-[13px] pt-2.5 pb-[11px] text-[13px]",
          on?(option, @value) && "border-[#5b57d6] font-extrabold text-[#17161a]",
          !on?(option, @value) && "border-transparent font-semibold text-[#6f6d68]"
        ]}
      >
        {option.label}
        <.count :if={option[:count] != nil} value={option.count} on={on?(option, @value)} />
      </button>
    </div>
    """
  end

  @doc """
  Quick filter chips: each a filter that is on or off. On is black with white words. Each option is
  `%{value: "failing", label: "Failing", count: 9, on: true}`.
  """
  attr(:options, :list, required: true)
  attr(:event, :string, required: true)
  attr(:param, :string, default: "filter")
  attr(:target, :any, default: nil)
  attr(:testid, :string, default: "filters")

  def filter_chips(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-1.5" data-testid={@testid}>
      <button
        :for={option <- @options}
        type="button"
        phx-click={@event}
        phx-target={@target}
        {%{"phx-value-#{@param}" => option.value}}
        aria-pressed={to_string(option.on)}
        data-testid={"#{@testid}-#{option.value}"}
        class={[
          "inline-flex h-[30px] cursor-pointer items-center gap-1.5 rounded-[9px] border px-[11px] text-xs font-bold",
          option.on && "border-[#17161a] bg-[#17161a] text-white",
          !option.on && "border-[#ecebe6] bg-white text-[#3a382f]"
        ]}
      >
        {option.label}
        <span :if={option[:count] != nil} class={[!option.on && "text-[#8a877f]"]}>
          {option.count}
        </span>
      </button>
    </div>
    """
  end

  attr(:value, :any, required: true)
  attr(:on, :boolean, required: true)

  defp count(assigns) do
    ~H"""
    <span class={[
      "rounded-[20px] px-1.5 text-[10px] font-extrabold",
      @on && "bg-[#eeedfb] text-[#4f4bcc]",
      !@on && "bg-[#eceae4] text-[#5c5a54]"
    ]}>
      {@value}
    </span>
    """
  end

  defp on?(option, value), do: to_string(option.value) == to_string(value)

  ## Banners and the states of a list

  @doc """
  A tinted strip across the page, for what needs attention now: a failing workflow (`:bad`), a run
  waiting for a person (`:warn`), or information (`:info`). One or two buttons go in `:actions`.
  """
  attr(:tone, :atom, required: true, values: [:bad, :warn, :info, :ok, :mute])
  attr(:icon, :string, default: "warn")
  attr(:testid, :string, default: "banner")
  slot(:inner_block, required: true)
  slot(:actions)

  def banner(assigns) do
    assigns = assign(assigns, :t, Design.tone(assigns.tone))

    ~H"""
    <div
      role="status"
      class={[
        "mk-in flex flex-wrap items-center gap-3 rounded-[14px] border px-4 py-3",
        @t.bg,
        @t.border
      ]}
      data-testid={@testid}
    >
      <span class={[
        "flex h-8 w-8 flex-none items-center justify-center rounded-[10px] bg-white",
        @t.fg
      ]}>
        <.glyph name={@icon} size={16} />
      </span>
      <div class={["min-w-0 flex-[1_1_320px] text-[12.5px] font-semibold leading-[1.5]", @t.fg]}>
        {render_slot(@inner_block)}
      </div>
      <div :if={@actions != []} class="flex flex-none flex-wrap gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

  @doc """
  What a list shows when it has no rows to show: `:loading` (skeleton rows, only after 0.2 s, so a
  fast answer never flashes), `:empty` (says why, and gives one way out) and `:error` (plain words,
  never a raw database error, and a way to try again). The way out goes in `:action`.
  """
  attr(:status, :atom, required: true, values: [:loading, :empty, :error])
  attr(:title, :string, default: nil)
  attr(:text, :string, default: nil)
  attr(:rows, :integer, default: 4)
  attr(:testid, :string, default: nil)
  slot(:action)

  def list_state(%{status: :loading} = assigns) do
    ~H"""
    <div
      class="flex flex-col gap-2 px-5 py-4 opacity-0 [animation:mk-in_.2s_.2s_forwards]"
      aria-busy="true"
      aria-label={gettext("Loading")}
      data-testid={@testid || "list-loading"}
    >
      <div :for={_ <- 1..@rows} class="mk-skel h-[38px] rounded-[10px]"></div>
    </div>
    """
  end

  def list_state(assigns) do
    assigns =
      assigns
      |> assign(:icon, if(assigns.status == :error, do: "warn", else: "search"))
      |> assign(:default_title, default_title(assigns.status))

    ~H"""
    <div
      class="flex flex-col items-center px-6 py-12 text-center"
      role={@status == :error && "alert"}
      data-testid={@testid || "list-#{@status}"}
    >
      <span class={[
        "flex h-11 w-11 items-center justify-center rounded-[13px]",
        @status == :error && "bg-[#fbeef1] text-[#a23a52]",
        @status == :empty && "bg-[#f2f1ec] text-[#5c5a54]"
      ]}>
        <.glyph name={@icon} size={20} />
      </span>
      <div class={["mt-3 text-[15px] font-semibold text-[#17161a]", space_font()]}>
        {@title || @default_title}
      </div>
      <p :if={@text} class="mt-1 mb-0 max-w-[460px] text-[12.5px] font-medium text-[#6f6d68]">
        {@text}
      </p>
      <div :if={@action != []} class="mt-4">{render_slot(@action)}</div>
    </div>
    """
  end

  defp default_title(:empty), do: gettext("Nothing here yet")
  defp default_title(:error), do: gettext("The list could not be loaded")

  ## A run's steps at a glance

  @doc """
  The pipe of a run: one segment per step. A step is `:done`, `:run` (moving stripes), `:wait`,
  `:fail` or `:todo`. Used by the lists of workflows and runs, and the head of one run.
  """
  attr(:steps, :list, required: true)
  attr(:testid, :string, default: "step-bar")

  def step_bar(assigns) do
    ~H"""
    <div
      class="flex h-1.5 w-full gap-[3px]"
      data-testid={@testid}
      role="img"
      aria-label={step_bar_label(@steps)}
    >
      <span
        :for={step <- @steps}
        class={[
          "h-full flex-1 rounded-[3px]",
          step == :done && "bg-[#1f9d6b]",
          step == :run && "mk-stripes bg-[#6d69e6]",
          step == :wait && "bg-[#e0a23a]",
          step == :fail && "bg-[#c8546d]",
          step == :todo && "bg-[#e4e2dc]"
        ]}
        data-step={step}
      ></span>
    </div>
    """
  end

  defp step_bar_label(steps) do
    done = Enum.count(steps, &(&1 == :done))
    gettext("%{done} of %{total} steps done", done: done, total: length(steps))
  end

  @doc """
  The segments of `step_bar/1` for a run, from what the run keeps: `steps_done` done, then the step
  it is at in its state (`shown_state` `:run`, `:wait` or `:fail`; `:timer` moves as `:run`), then the rest not reached. A run
  that ended well is all done; a stopped run leaves the rest grey.
  """
  @spec run_segments(map()) :: [:done | :run | :wait | :fail | :todo]
  def run_segments(%{steps_total: total} = run) when is_integer(total) and total > 0 do
    done = min(run[:steps_done] || 0, total)

    case at_step(run[:shown_state]) do
      :ended -> List.duplicate(:done, total)
      nil -> List.duplicate(:done, done) ++ List.duplicate(:todo, total - done)
      state when done < total -> segments(done, state, total)
      _state -> List.duplicate(:done, total)
    end
  end

  def run_segments(_run), do: []

  defp at_step(state) when state in [:ok, :asked, :sandbox], do: :ended
  defp at_step(:timer), do: :run
  defp at_step(state) when state in [:run, :wait, :fail], do: state
  defp at_step(_state), do: nil

  defp segments(done, state, total),
    do: List.duplicate(:done, done) ++ [state] ++ List.duplicate(:todo, total - done - 1)

  ## The lane of a run

  @doc """
  The lane of a run (#57): one round stop per step, joined by a line, the step's name and its
  state under it; a step running turns a ring around its stop. `orientation` is `:horizontal` (the
  head of One run) or `:vertical` (a phone, a side panel). A step is
  `%{id: "fetch", name: "Fetch", state: :done | :run | :wait | :fail | :todo | :skipped}`;
  `selected` is the id of the step whose record is open, and `event` (with `phx-value-step`) what
  a press on a stop sends, when the lane is pressable.
  """
  attr(:steps, :list, required: true)
  attr(:orientation, :atom, default: :horizontal, values: [:horizontal, :vertical])
  attr(:selected, :string, default: nil)
  attr(:event, :string, default: nil)
  attr(:target, :any, default: nil)
  attr(:testid, :string, default: "lane")

  def lane(assigns) do
    ~H"""
    <ol
      class={[
        "m-0 flex list-none p-0",
        @orientation == :horizontal && "items-start overflow-x-auto",
        @orientation == :vertical && "flex-col"
      ]}
      data-testid={@testid}
      data-orientation={@orientation}
    >
      <li
        :for={{step, index} <- Enum.with_index(@steps)}
        class={[
          "flex min-w-0",
          @orientation == :horizontal && "min-w-[92px] flex-[1_1_0] flex-col items-center text-center",
          @orientation == :vertical && "items-start gap-3"
        ]}
        data-testid={"#{@testid}-step-#{step.id}"}
        data-state={step.state}
      >
        <div class={[
          "flex items-center",
          @orientation == :horizontal && "w-full",
          @orientation == :vertical && "flex-col self-stretch"
        ]}>
          <span
            :if={@orientation == :horizontal}
            class={[
              "h-[3px] flex-1",
              index > 0 && lane_line(step.state),
              index == 0 && "bg-transparent"
            ]}
          />
          <button
            type="button"
            disabled={is_nil(@event)}
            phx-click={@event}
            phx-target={@target}
            phx-value-step={step.id}
            aria-pressed={to_string(step.id == @selected)}
            aria-label={gettext("Show the record of %{step}", step: step.name)}
            class={[
              "relative flex size-11 flex-none items-center justify-center rounded-full border-2 p-0",
              lane_stop(step.state),
              step.id == @selected && "ring-2 ring-[#6d69e6] ring-offset-2",
              @event && "cursor-pointer"
            ]}
          >
            <.glyph name={lane_icon(step.state)} size={18} />
            <span
              :if={step.state == :run}
              class="absolute -inset-[5px] animate-spin rounded-full border-2 border-transparent border-t-[#6d69e6]"
            />
          </button>
          <span
            :if={@orientation == :horizontal}
            class={[
              "h-[3px] flex-1",
              index < length(@steps) - 1 && lane_line(next_state(@steps, index)),
              index == length(@steps) - 1 && "bg-transparent"
            ]}
          />
          <span
            :if={@orientation == :vertical and index < length(@steps) - 1}
            class={["min-h-5 w-[3px] flex-1", lane_line(next_state(@steps, index))]}
          />
        </div>
        <div class={[@orientation == :horizontal && "mt-2 px-1", @orientation == :vertical && "pb-4"]}>
          <div class="text-[12px] font-bold text-[#17161a]">{step.name}</div>
          <div class="mt-1 text-[11px] font-semibold text-[#6f6d68]">{lane_word(step.state)}</div>
        </div>
      </li>
    </ol>
    """
  end

  defp next_state(steps, index), do: Enum.at(steps, index + 1).state

  defp lane_line(state) when state in [:done, :run, :wait, :fail], do: "bg-[#1f9d6b]"
  defp lane_line(_state), do: "bg-[#e4e2dc]"

  defp lane_stop(:done), do: "border-[#1f9d6b] bg-[#e9f6ef] text-[#1f7a55]"
  defp lane_stop(:run), do: "border-[#6d69e6] bg-[#f2f1fc] text-[#4f4bcc]"
  defp lane_stop(:wait), do: "border-[#e0a23a] bg-[#fdf3dc] text-[#8a5a00]"
  defp lane_stop(:fail), do: "border-[#c8546d] bg-[#fbeef1] text-[#a23a52]"
  defp lane_stop(_state), do: "border-[#e4e2dc] bg-white text-[#9a978e]"

  defp lane_icon(:done), do: "check"
  defp lane_icon(:run), do: "play"
  defp lane_icon(:wait), do: "user"
  defp lane_icon(:fail), do: "warn"
  defp lane_icon(:skipped), do: "x"
  defp lane_icon(_state), do: "clock"

  defp lane_word(:done), do: gettext("Done")
  defp lane_word(:run), do: gettext("Running")
  defp lane_word(:wait), do: gettext("Waits")
  defp lane_word(:fail), do: gettext("Failed")
  defp lane_word(:skipped), do: gettext("Skipped")
  defp lane_word(_state), do: gettext("Not reached")

  ## Rows

  @doc """
  The head row of a list: small grey words on a soft band. `cols` is the grid template as one
  whole class, the same one the rows use, for example
  `"grid-cols-[minmax(0,2.2fr)_1fr_1fr_90px]"`.
  """
  attr(:cols, :string, required: true)
  attr(:class, :any, default: nil)
  slot(:inner_block, required: true)

  def list_head(assigns) do
    ~H"""
    <div
      role="row"
      class={[
        "grid items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
        @cols,
        @class
      ]}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  One row of a list. With `navigate` the whole row opens the thing it names (a big thing opens its
  page); with `rest` carrying `phx-click` it opens a drawer (a small thing). `new` washes it once in
  lavender, for a row that just arrived.
  """
  attr(:cols, :string, required: true)
  attr(:navigate, :string, default: nil)
  attr(:new, :boolean, default: false)
  attr(:id, :string, default: nil)
  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  def list_row(%{navigate: nav} = assigns) when is_binary(nav) do
    ~H"""
    <.link
      navigate={@navigate}
      id={@id}
      role="row"
      class={[
        "mk-row grid items-center gap-3 border-b border-[#f0efea] px-5 py-[13px] text-inherit no-underline",
        @new && "mk-new",
        @cols,
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  def list_row(assigns) do
    ~H"""
    <div
      id={@id}
      role="row"
      class={[
        "mk-row grid items-center gap-3 border-b border-[#f0efea] px-5 py-[13px]",
        @new && "mk-new",
        @rest[:"phx-click"] && "cursor-pointer",
        @cols,
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end
end
