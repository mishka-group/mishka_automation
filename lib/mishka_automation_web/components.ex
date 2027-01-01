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
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @space "font-['Space_Grotesk',sans-serif]"
  @serif "font-['Newsreader',serif]"
  @mono "font-['JetBrains_Mono',ui-monospace,monospace]"

  @doc false
  def space_font, do: @space
  @doc false
  def mono_font, do: @mono

  @doc """
  The classes of a scrolling area's bar: thin, on a clear track, its thumb shown only while the
  pointer is over the area or a control in it has the focus, in the card's own tone (`:dark` for
  the hub's dark address card, `:light` on a white card). The standard `scrollbar-*` properties,
  with the `::-webkit-scrollbar` ones for a browser that has no others.
  """
  @spec thin_scroll(:dark | :light) :: String.t()
  def thin_scroll(:dark),
    do:
      "[scrollbar-width:thin] [scrollbar-color:transparent_transparent] hover:[scrollbar-color:#4a4852_transparent] focus-within:[scrollbar-color:#4a4852_transparent] [&::-webkit-scrollbar]:w-1.5 [&::-webkit-scrollbar-track]:bg-transparent [&::-webkit-scrollbar-thumb]:rounded-full [&::-webkit-scrollbar-thumb]:bg-transparent hover:[&::-webkit-scrollbar-thumb]:bg-[#4a4852]"

  def thin_scroll(:light),
    do:
      "[scrollbar-width:thin] [scrollbar-color:transparent_transparent] hover:[scrollbar-color:#dcdad3_transparent] focus-within:[scrollbar-color:#dcdad3_transparent] [&::-webkit-scrollbar]:w-1.5 [&::-webkit-scrollbar-track]:bg-transparent [&::-webkit-scrollbar-thumb]:rounded-full [&::-webkit-scrollbar-thumb]:bg-transparent hover:[&::-webkit-scrollbar-thumb]:bg-[#dcdad3]"

  @doc """
  The design's body text on a page's root: 13px, every line 1.45 times its size, also for the
  Tailwind sizes (`text-xs` and up) that would set their own, and a button's line as the browser
  draws it (`normal`), as the design's buttons and tabs are. A menu's items
  (`MishkaCmsCoreWeb.Live.Admin.RecordPage.more/1`) take the admin's own line (1.5), so a ⋯ menu
  is as tall on every page.
  """
  def design_text,
    do:
      "text-[13px] leading-[1.45] [--text-xs--line-height:1.45] [--text-sm--line-height:1.45] [--text-base--line-height:1.45] [--text-lg--line-height:1.45] [--text-xl--line-height:1.45] [--text-2xl--line-height:1.45] [&_button:not([role=menuitem])]:leading-[normal] [&_[role=menuitem]]:leading-[1.5] [&_[role=tab]]:leading-[normal]"

  @doc """
  The class of a control that opens the workflow builder: hidden on a phone (below 640px), where
  the builder is not offered (#78) and `phone_builder_note/1` says why.
  """
  @spec wide_only() :: String.t()
  def wide_only, do: "max-[640px]:hidden"

  @doc "The note a phone shows in place of the builder's buttons (#78); nothing on a wide screen."
  attr(:testid, :string, default: "phone-builder-note")

  def phone_builder_note(assigns) do
    ~H"""
    <p
      class="m-0 hidden items-start gap-2 rounded-[12px] border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3 text-[12.5px] font-medium text-[#5c5a54] max-[640px]:flex"
      data-testid={@testid}
    >
      <.glyph name="info" size={15} class="mt-px text-[#6f6d68]" />
      {gettext(
        "The builder needs a wide screen. On a phone you can read a workflow, run it, pause it and answer its cards."
      )}
    </p>
    """
  end

  @doc "The design's serif, the font of a page's title."
  @spec serif_font() :: String.t()
  def serif_font, do: @serif

  # The CMS dark theme draws the whole admin through `filter: invert(0.92) hue-rotate(180deg)`
  # (`MishkaCmsCore.Layouts`' app shell), so a dark block would turn light with dark text. The
  # block puts the colours back with the filter that undoes it: `invert(1)` flips the block, and
  # `contrast(1.19)` lifts it by the 0.92 the shell takes off, so the shell lands it on the colour
  # the block has in the light theme. Its children return with it.
  @dark_block "bg-[#17161a] [[data-theme=dark]_&]:[filter:invert(1)_contrast(1.19)_hue-rotate(180deg)]"

  @doc """
  The classes of a dark block (an error box, a code box, a strip of numbers): the near-black
  background, and in the CMS dark theme the filter that keeps it near-black with its light text,
  where the theme would turn it light. Use `dark_block/1` for a block that is its own element and
  these classes only where the element is already something else.
  """
  @spec dark_block_class() :: String.t()
  def dark_block_class, do: @dark_block

  @doc """
  A block of dark ground that stays dark in the CMS dark theme, with its text and chips as they
  are in the light theme. `tag` is the element it is (`"div"`, `"pre"`, `"section"`); `class` adds
  the size, spacing and text colour, and any other attribute (`id`, `data-testid`) passes through.
  """
  attr(:tag, :string, default: "div")
  attr(:class, :any, default: nil)
  attr(:rest, :global)
  slot(:inner_block, required: true)

  def dark_block(assigns) do
    ~H"""
    <.dynamic_tag tag_name={@tag} class={[dark_block_class(), @class]} {@rest}>
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  # The classes MishkaGervaz's table pins its Actions cell with (`MishkaGervaz.Table.Templates.Table`),
  # from 980px up, where a table scrolls sideways: stuck to the scroll frame's end above the cells
  # that scroll under it, in its row's colour (hover and selected too) laid over white, with a
  # 16px fade of that colour on its start side. Below 980px the row is a card (`card_mode/1`) and
  # the cell is a plain line of buttons at its end.
  @pinned "flex items-center justify-end pe-5 max-[980px]:pe-0 " <>
            "min-[980px]:sticky min-[980px]:end-0 min-[980px]:z-10 min-[980px]:self-stretch " <>
            "min-[980px]:has-[[aria-expanded=true]]:z-[11] " <>
            "min-[980px]:bg-inherit min-[980px]:bg-[linear-gradient(#fff,#fff)] min-[980px]:bg-blend-multiply " <>
            "min-[980px]:before:pointer-events-none min-[980px]:before:absolute min-[980px]:before:inset-y-0 " <>
            "min-[980px]:before:end-full min-[980px]:before:w-4 " <>
            "min-[980px]:before:bg-inherit min-[980px]:before:bg-[linear-gradient(#fff,#fff)] " <>
            "min-[980px]:before:bg-blend-multiply " <>
            "min-[980px]:before:[mask-image:linear-gradient(to_left,#000,transparent)] " <>
            "min-[980px]:rtl:before:[mask-image:linear-gradient(to_right,#000,transparent)] " <>
            "relative z-[1] min-[641px]:max-[980px]:col-span-full"

  @doc """
  The classes of an Actions cell that stays at the end of a table that scrolls sideways, as
  MishkaGervaz's own tables keep theirs. `bleed` is the vertical padding of the row it sits in
  (`:header`, `:row`, `:tight`), which the cell reaches over so nothing shows above or below it.
  The row gives up its end padding (`ps-5 pe-0`); the cell brings it back (`pe-5`). Below 980px,
  where the table is cards (`card_mode/1`), the cell is the card's last line of buttons.
  """
  @spec pinned_actions(:header | :row | :tight) :: String.t()
  def pinned_actions(:header), do: @pinned <> " min-[980px]:-my-2.5 min-[980px]:py-2.5"
  def pinned_actions(:row), do: @pinned <> " min-[980px]:-my-[13px] min-[980px]:py-[13px]"
  def pinned_actions(:tight), do: @pinned <> " min-[980px]:-my-[11px] min-[980px]:py-[11px]"

  ## Card mode

  @card_mode %{
    frame: "max-[980px]:min-w-0!",
    sheet:
      "max-[980px]:overflow-visible! max-[980px]:rounded-none! max-[980px]:border-0! " <>
        "max-[980px]:bg-transparent! max-[980px]:shadow-none!",
    head: "max-[980px]:hidden!",
    row:
      "max-[980px]:relative! max-[980px]:mb-3 max-[980px]:flex! max-[980px]:flex-col! " <>
        "max-[980px]:items-stretch! max-[980px]:gap-3! max-[980px]:rounded-[14px] " <>
        "max-[980px]:border! max-[980px]:border-[#ecebe6]! max-[980px]:p-4! " <>
        "max-[980px]:shadow-[0_1px_3px_rgba(30,28,24,0.06)] " <>
        "min-[641px]:max-[980px]:grid! min-[641px]:max-[980px]:grid-cols-2! " <>
        "min-[641px]:max-[980px]:gap-x-6!",
    cell:
      "max-[980px]:flex! max-[980px]:min-w-0 max-[980px]:flex-col! max-[980px]:items-start! " <>
        "max-[980px]:gap-1! max-[980px]:text-left!",
    wide: "min-[641px]:max-[980px]:col-span-full",
    tick: "relative z-[1] min-[641px]:max-[980px]:col-span-full"
  }

  @doc """
  The classes that turn a list of Automation's own below 980px into the cards MishkaGervaz's
  tables become there (`MishkaGervaz.Table.Templates.Table`): every row a white card with each
  value under its column's label (`card_label/1`), in two columns on a tablet (641px to 980px) and
  one on a phone, the tick and the Actions cell (`pinned_actions/1`) on lines of their own.

    * `:frame`: the box that keeps the columns' least width, which lets go of it;
    * `:sheet`: the white card around the list, which steps back so the cards sit on the page;
    * `:head`: the head row, hidden;
    * `:row`: one row, which becomes a card (the row keeps its own background);
    * `:cell`: one value, under its label;
    * `:wide`: a value that takes the card's whole width on a tablet;
    * `:tick`: the row's tick, on a line of its own above the link that covers the card.
  """
  @spec card_mode(:frame | :sheet | :head | :row | :cell | :wide | :tick) :: String.t()
  def card_mode(part), do: Map.fetch!(@card_mode, part)

  @doc "The label of a value on a card (`card_mode/1`), shown only below 980px."
  slot(:inner_block, required: true)

  def card_label(assigns) do
    ~H"""
    <span class="hidden text-[10.5px] font-bold tracking-wide text-[#8a877f] uppercase max-[980px]:block">
      {render_slot(@inner_block)}
    </span>
    """
  end

  ## Motion

  @doc """
  The keyframes and hover rules of the design, as one `<style>` with the page's CSP nonce. Render
  it once per page, at the top. For a person who asks their system for less motion everything on the
  page, a plugin's part and a table included, stands at its end at once: no loop, no slide. Meaning
  stays in colour, words and icons.

  A control drawn 28 or 30px high is at least 36px on a phone, where a thumb presses it (board
  "Mobile"): one rule here, so no page writes it for each of its buttons and chips.

  Given the page (its LiveView module, `page={__MODULE__}`) and the reader (`user`), it also draws
  the phone's bar for the thumb (`MishkaAutomationWeb.ThumbBar`), with the page's
  `@sidebar_counts` (`counts`), which the core keeps live, so its Decisions count moves with them.
  """
  attr(:nonce, :string, default: nil)
  attr(:page, :atom, default: nil)
  attr(:user, :any, default: nil)
  attr(:counts, :map, default: nil, doc: "the page's `@sidebar_counts`")

  def design_styles(assigns) do
    ~H"""
    <MishkaAutomationWeb.ThumbBar.thumb_bar :if={@user} page={@page} user={@user} counts={@counts} />
    <style nonce={@nonce} data-testid="automation-styles">
      @keyframes mk-pulse-g{0%{box-shadow:0 0 0 0 rgba(31,157,107,.5)}70%{box-shadow:0 0 0 7px rgba(31,157,107,0)}100%{box-shadow:0 0 0 0 rgba(31,157,107,0)}}
      @keyframes mk-pulse-i{0%{box-shadow:0 0 0 0 rgba(109,105,230,.55)}70%{box-shadow:0 0 0 7px rgba(109,105,230,0)}100%{box-shadow:0 0 0 0 rgba(109,105,230,0)}}
      @keyframes mk-pulse-a{0%{box-shadow:0 0 0 0 rgba(224,162,58,.55)}70%{box-shadow:0 0 0 7px rgba(224,162,58,0)}100%{box-shadow:0 0 0 0 rgba(224,162,58,0)}}
      @keyframes mk-shimmer{0%{background-position:-240px 0}100%{background-position:240px 0}}
      @keyframes mk-stripes{0%{background-position:0 0}100%{background-position:24px 0}}
      @keyframes mk-in{from{opacity:0;transform:translateY(7px)}to{opacity:1;transform:none}}
      @keyframes mk-tick{from{transform:translateY(-40%);opacity:0}to{transform:none;opacity:1}}
      @keyframes mk-pop{from{transform:scale(.6);opacity:0}to{transform:none;opacity:1}}
      @keyframes mk-new{0%{background:#f2f1fc}100%{background:transparent}}
      @keyframes mk-caret{0%,49%{opacity:1}50%,100%{opacity:0}}
      @keyframes mk-blink{0%,100%{opacity:1}50%{opacity:.4}}
      .mk-pulse-g{animation:mk-pulse-g 2s infinite}
      .mk-pulse-i{animation:mk-pulse-i 1.6s infinite}
      .mk-pulse-a{animation:mk-pulse-a 2.4s infinite}
      .mk-stripes{background-image:repeating-linear-gradient(135deg,rgba(255,255,255,.35) 0 6px,transparent 6px 12px);background-size:24px 100%;animation:mk-stripes .8s linear infinite}
      .mk-skel{background:linear-gradient(90deg,#f0efea 0,#f7f6f3 50%,#f0efea 100%);background-size:480px 100%;animation:mk-shimmer 1.2s linear infinite}
      .mk-in{animation:mk-in .22s}
      .mk-tick{display:inline-block;animation:mk-tick .32s}
      .mk-pop{display:inline-block;animation:mk-pop .24s ease-out}
      .mk-new{animation:mk-new 2.4s}
      @keyframes mk-stale{to{height:0;overflow:hidden;visibility:hidden}}
      @keyframes mk-gone{to{visibility:hidden}}
      .mk-late{opacity:0;animation:mk-in .2s .2s forwards}
      .mk-stale{animation:mk-stale 0s .2s forwards}
      .mk-caret{animation:mk-caret 1s step-end infinite}
      .mk-blink{animation:mk-blink 1.6s infinite}
      .mk-row{transition:background .15s}.mk-row:hover{background:#faf9f6}
      .mk-card{transition:box-shadow .18s,transform .18s}.mk-card:hover{box-shadow:0 8px 22px rgba(30,28,24,.09);transform:translateY(-1px)}
      .mk-btn{transition:filter .15s,transform .1s}.mk-btn:hover{filter:brightness(1.05)}.mk-btn:active{transform:translateY(1px)}
      .mk-b2{transition:background .15s,border-color .15s}.mk-b2:hover{background:#f7f6f3;border-color:#dcdad3}
      .mk-field:focus,.mk-field:focus-visible{border-color:#8b87ea;box-shadow:0 0 0 3px rgba(109,105,230,.16)}
      @media (max-width: 640px){body:has([data-testid=automation-thumb-bar]) main{padding-bottom:66px}main :is(a,button,label,select):is([class~="h-7"],[class*="h-[28px]"],[class*="h-[30px]"]){min-height:36px}}
      @media (prefers-reduced-motion: reduce){*,*::before,*::after{animation-duration:.01ms!important;animation-delay:0s!important;animation-iteration-count:1!important;transition-duration:.01ms!important;scroll-behavior:auto!important}.mk-card:hover{transform:none}}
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

  `live_held` is the page's `@live_held` (`MishkaCmsCoreWeb.Live.Admin.LivePage.follow/3`): the head
  then starts its buttons with the Live button (`MishkaAutomationWeb.Live.switch/1`) and shows the
  "Live is paused" band under itself while the page is held. A head given no `live_held` has
  neither.

  On a phone the core's top bar already says the name of a page of the menu, so a head whose title
  is its last crumb keeps both for a screen reader only and the page starts with what it holds
  (#78). The page of one thing keeps its title: the bar names the list it belongs to. So does a page
  that is no entry of the menu and has its title as its last crumb: `entry={false}`.
  """
  attr(:title, :string, required: true)
  attr(:crumbs, :list, default: [])
  attr(:testid, :string, default: "page-head")

  attr(:live_held, :any,
    default: :off,
    doc: "the page's `@live_held`; `:off` draws no Live button"
  )

  attr(:entry, :boolean, default: true, doc: "whether the page is an entry of the menu")

  slot(:pill)
  slot(:sub)
  slot(:actions)

  def page_head(assigns) do
    in_bar = assigns.entry and in_bar?(assigns.title, List.last(assigns.crumbs))
    assigns = assign(assigns, :in_bar, in_bar)

    ~H"""
    <div class="flex flex-wrap items-start justify-between gap-4" data-testid={@testid}>
      <div class="min-w-0 flex-[1_1_420px]">
        <div
          :if={@crumbs != []}
          class={[
            "text-[11px] font-bold uppercase tracking-[0.1em] text-[#4f4bcc]",
            @in_bar && "max-[640px]:sr-only"
          ]}
          data-testid="page-crumbs"
        >
          <span :for={{crumb, index} <- Enum.with_index(@crumbs)}>
            <span :if={index > 0} aria-hidden="true">{" · "}</span>
            <.link
              :if={crumb[:navigate]}
              navigate={crumb.navigate}
              class="text-inherit no-underline hover:text-[#3b37a8] max-[640px]:inline-block max-[640px]:py-2.5"
            >
              {crumb.label}
            </.link>
            <span :if={!crumb[:navigate]}>{crumb.label}</span>
          </span>
        </div>
        <div class="mt-1.5 flex flex-wrap items-center gap-3">
          <h1 class={[
            "m-0 text-[32px] font-medium leading-[1.1] tracking-[-0.01em] text-[#17161a]",
            @in_bar && "max-[640px]:sr-only",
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
        :if={@actions != [] or @live_held != :off}
        class="flex max-w-full flex-none flex-wrap items-center justify-end gap-2.5 max-[640px]:w-full max-[640px]:justify-start"
      >
        <MishkaAutomationWeb.Live.switch :if={@live_held != :off} held={@live_held} />
        {render_slot(@actions)}
      </div>
    </div>
    <LivePage.live_band :if={@live_held not in [:off, nil]} held={@live_held} testid="page-live-band" />
    """
  end

  defp in_bar?(title, %{label: title} = last), do: is_nil(last[:navigate])
  defp in_bar?(_title, _last), do: false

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

  @doc """
  One block of a record page, as the design lays an Overview out: a white card of a 12-column
  grid with the title and a muted line over its body, `span` columns wide (the whole row on a
  narrow window).
  """
  attr(:title, :string, required: true)
  attr(:sub, :string, default: nil)
  attr(:span, :integer, default: 12, values: [5, 7, 12])
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)
  slot(:actions, doc: "buttons on the right of the head")

  def block(assigns) do
    ~H"""
    <section
      class={[
        "min-w-0 overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
        "max-[980px]:col-span-12",
        span_class(@span)
      ]}
      data-testid={@testid}
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
        <div class="min-w-0">
          <h2 class={["m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]", space_font()]}>
            {@title}
          </h2>
          <div :if={@sub} class="mt-[3px] text-xs font-medium text-[#6f6d68]">{@sub}</div>
        </div>
        <div :if={@actions != []} class="flex min-w-0 max-w-full flex-wrap items-center gap-2">
          {render_slot(@actions)}
        </div>
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  defp span_class(5), do: "col-span-5"
  defp span_class(7), do: "col-span-7"
  defp span_class(12), do: "col-span-12"

  @doc """
  The facts of a `block/1`: one `{key, value}` or `{key, value, testid}` a row between hairlines,
  the value bold on the right; the keys in `mono` have their value in the mono type.
  """
  attr(:rows, :list, required: true)
  attr(:mono, :list, default: [])

  def facts(assigns) do
    ~H"""
    <div class="px-5 pb-3.5">
      <div
        :for={row <- @rows}
        class="flex items-baseline justify-between gap-3.5 border-t border-[#f0efea] py-[9px]"
      >
        <span class="flex-none text-xs font-medium text-[#6f6d68]">{elem(row, 0)}</span>
        <span
          class={[
            "min-w-0 text-right text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]",
            elem(row, 0) in @mono && mono_font()
          ]}
          data-testid={tuple_size(row) == 3 && elem(row, 2)}
        >
          {elem(row, 1)}
        </span>
      </div>
    </div>
    """
  end

  @doc """
  The bars of a `block/1`, one a number of `bars` (the last one in the strong colour), as tall
  as it is against the top, over a line with the first and the last hour. All zero draws the
  line only.
  """
  attr(:bars, :list, required: true)
  attr(:from, :string, required: true)
  attr(:to, :string, required: true)
  attr(:testid, :string, default: nil)

  def spark(assigns) do
    top = Enum.max([1 | assigns.bars])
    assigns = assign(assigns, :top, top)

    ~H"""
    <div class="px-5 pb-4" data-testid={@testid}>
      <div class="flex h-16 items-end gap-[3px] border-b border-[#ecebe6]" aria-hidden="true">
        <span
          :for={{bar, index} <- Enum.with_index(@bars)}
          class={[
            "min-h-0.5 flex-1 rounded-t-[2px]",
            (index == length(@bars) - 1 && "bg-[#6d69e6]") || "bg-[#b9b6f2]"
          ]}
          style={"height: #{div(bar * 58, @top) + 2}px"}
          data-calls={bar}
        ></span>
      </div>
      <div class={["mt-[5px] flex justify-between text-[10px] text-[#6f6d68]", mono_font()]}>
        <span>{@from}</span>
        <span>{@to}</span>
      </div>
    </div>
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
      class="mk-card block rounded-2xl border border-[#ecebe6] bg-white px-4 py-3.5 text-inherit no-underline shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid={@testid}
    >
      <.stat_tile_body label={@label} value={@value} note={@note} tone={@tone} />
    </.link>
    <div
      :if={!@navigate}
      class="rounded-2xl border border-[#ecebe6] bg-white px-4 py-3.5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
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
    <div class="flex items-center gap-1.5 text-[10.5px] font-bold text-[#6f6d68]">
      <span :if={@tone} class={["size-2 rounded-full", Design.tone(@tone).dot]}></span>
      {@label}
    </div>
    <div class={[
      "mt-1 h-[27px] overflow-hidden text-[22px] font-semibold tracking-[-0.02em] text-[#17161a]",
      space_font()
    ]}>
      <span class="mk-tick" id={"tick-#{:erlang.phash2({@label, @value})}"}>
        {(is_integer(@value) && Localized.number(@value)) || @value}
      </span>
    </div>
    <div :if={@note} class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">{@note}</div>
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

  @doc """
  The pill of a run state (`:run`, `:wait`, `:budget`, `:needs`, `:timer`, `:fail`, `:ok`, `:asked`, `:warned`,
  `:stopped`, `:sandbox`). Given the run's `sandbox` (and `asked`), a sandbox run reads its real outcome
  ("Failed", "Finished well", "Waiting"…) followed by a blue "Sandbox" tag, so every run says both
  how it ended and whether it ran in the sandbox or for real.
  """
  attr(:state, :atom, required: true)
  attr(:sandbox, :boolean, default: false)
  attr(:asked, :boolean, default: false)
  attr(:testid, :string, default: "run-state")

  def run_pill(assigns) do
    assigns = assign(assigns, :outcome, outcome(assigns.state, assigns.sandbox, assigns.asked))

    ~H"""
    <span class="inline-flex flex-wrap items-center gap-1">
      <.pill entry={Design.run_state(@outcome)} testid={@testid} />
      <.sandbox_tag :if={@sandbox} />
    </span>
    """
  end

  defp outcome(:sandbox, _sandbox?, true), do: :asked
  defp outcome(:sandbox, _sandbox?, _asked), do: :ok
  defp outcome(state, _sandbox?, _asked), do: state

  @doc """
  The tag of a run that ran in the sandbox: real input, and every outside action only written down
  but those of a step set to "Run it for real".
  """
  attr(:testid, :string, default: "run-sandbox")

  def sandbox_tag(assigns) do
    ~H"""
    <span
      title={
        gettext(
          "Ran in the sandbox: real input, and outside actions only written down unless a step is set to run for real"
        )
      }
      class="inline-flex items-center gap-1 whitespace-nowrap rounded-[20px] border border-[#cfe0f7] bg-[#eef5fd] px-2 py-[3px] text-[10.5px] font-bold text-[#2f6fb8]"
      data-testid={@testid}
    >
      <.glyph name="shield" size={11} class="flex-none" />
      {gettext("Sandbox")}
    </span>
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

  @doc "A small neutral chip: a fact, a tag, a name; `title` says more of it."
  attr(:class, :any, default: nil)
  attr(:title, :string, default: nil)
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  def chip(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold text-[#3a382f]",
        @class
      ]}
      title={@title}
      data-testid={@testid}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc """
  The "Sample" chip: marks a block or a number drawn from sample values until what it shows is
  recorded, so it never reads as the site's own data. `title` says what makes it real.
  """
  attr(:title, :string, required: true)
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: "sample-chip")

  def sample_chip(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex flex-none items-center gap-1 whitespace-nowrap rounded-[7px] border border-dashed border-[#e8c674] bg-[#fdf8ec] px-[7px] py-px align-middle text-[10.5px] font-bold tracking-normal text-[#8a5a00]",
        @class
      ]}
      title={@title}
      data-testid={@testid}
      data-role="sample"
    >
      {gettext("Sample")}
    </span>
    """
  end

  @doc """
  A whole page of the design that nobody has begun: its trail, its title, one sentence of what it
  will be, and "Not built yet". Nothing else stands on it. The call goes the day the page is built.
  """
  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  attr(:crumbs, :list, required: true)
  attr(:page, :atom, required: true)
  attr(:user, :any, required: true)
  attr(:nonce, :string, default: nil)
  attr(:counts, :map, default: nil)
  attr(:testid, :string, required: true)

  def unbuilt_page(assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", design_text()]} data-testid={@testid} data-role="unbuilt">
      <.design_styles nonce={@nonce} page={@page} user={@user} counts={@counts} />
      <.page_head title={@title} crumbs={@crumbs} entry={false}>
        <:sub>{@text}</:sub>
      </.page_head>
      <.list_state
        status={:empty}
        title={gettext("Not built yet")}
        text={gettext("This page is planned. Nothing on it can be used today.")}
        testid={@testid <> "-unbuilt"}
      />
    </div>
    """
  end

  @doc """
  A part of a page that is not built yet, pale, with what it will do and why it is not here
  (`why`), so nobody takes an empty page for a finished one. The block goes the day its part comes.
  """
  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  attr(:why, :string, required: true)
  attr(:icon, :string, required: true)
  attr(:testid, :string, required: true)

  def later(assigns) do
    ~H"""
    <section
      class="flex min-w-0 gap-3 rounded-2xl border border-dashed border-[#dcdad3] bg-[#fcfbf9] p-4"
      data-testid={@testid}
      data-role="later"
    >
      <span class="flex h-8 w-8 flex-none items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#6f6d68]">
        <.glyph name={@icon} size={16} />
      </span>
      <div class="min-w-0">
        <h2 class="m-0 text-[13.5px] font-bold text-[#5c5a54]">{@title}</h2>
        <p class="mt-1 mb-0 text-[12.5px] font-medium leading-[1.5] text-[#6f6d68]">{@text}</p>
        <p class="mt-1.5 mb-0 text-[11.5px] font-bold text-[#6f6d68]">{@why}</p>
      </div>
    </section>
    """
  end

  @doc """
  The site a row belongs to, for a master reading every site: a small muted server mark and the
  site's name in plain muted text, with no pill, as the core's Site cell
  (`MishkaCmsCore.CoreComponents.site_cell/1`) draws it, sized for a row's second line.
  """
  attr(:name, :string, required: true)
  attr(:testid, :string, default: nil)
  attr(:class, :any, default: nil)

  def site_label(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1 whitespace-nowrap align-middle text-[11px] font-medium text-[#8a877f]",
        @class
      ]}
      data-testid={@testid}
      data-role="site-label"
    >
      <.glyph name="server" size={12} class="text-[#a8a5a0]" />
      <span>{@name}</span>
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
    assigns = assign(assigns, :initials, MishkaAutomation.People.initials(assigns.name))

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
  screen reader), `:danger` the rose one for an action that removes, `:danger_outline` the white
  one with rose words for an action that stops something.

  `icon_size` and `icon_stroke` draw the icon smaller or bolder, as the design's "+ New" buttons
  do (13 and 2.2).

  With `navigate`, `patch` or `href` it is a link (`href` loads the page, as a link into the builder
  must); otherwise a `<button>`, and `rest` carries `phx-click`.

  With `why` it rests: whatever it was, it is a button nobody can press, and it says why on hover.
  """
  attr(:variant, :atom,
    default: :secondary,
    values: [:primary, :secondary, :icon, :danger, :danger_outline]
  )

  attr(:icon, :string, default: nil)
  attr(:icon_size, :integer, default: 14)
  attr(:icon_stroke, :string, default: "1.7")
  attr(:label, :string, default: nil)
  attr(:navigate, :string, default: nil)
  attr(:patch, :string, default: nil)
  attr(:href, :string, default: nil)
  attr(:type, :string, default: "button")
  attr(:class, :any, default: nil)
  attr(:why, :string, default: nil, doc: "Why it rests; nil while it can be pressed.")

  attr(:rest, :global,
    include: ~w(disabled form name value aria-pressed aria-expanded target rel download)
  )

  slot(:inner_block)

  # The reason stands around it: a button that is off gets no hover in every browser.
  def action_button(%{why: "" <> _why} = assigns) do
    assigns = assign(assigns, :rest, Map.put(assigns.rest, :disabled, true))

    ~H"""
    <span title={@why}>
      <.action_button
        variant={@variant}
        icon={@icon}
        icon_size={@icon_size}
        icon_stroke={@icon_stroke}
        label={@label}
        class={@class}
        {@rest}
      >
        {render_slot(@inner_block) || @label}
      </.action_button>
    </span>
    """
  end

  def action_button(%{navigate: nav, patch: patch, href: href} = assigns)
      when is_binary(nav) or is_binary(patch) or is_binary(href) do
    assigns = assign(assigns, :classes, button_classes(assigns.variant))

    ~H"""
    <.link
      navigate={@navigate}
      patch={@patch}
      href={@href}
      class={[@classes, @class]}
      aria-label={@variant == :icon && @label}
      {@rest}
    >
      <.glyph :if={@icon} name={@icon} size={@icon_size} stroke={@icon_stroke} />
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
      <.glyph :if={@icon} name={@icon} size={@icon_size} stroke={@icon_stroke} />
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

  defp button_classes(:danger_outline),
    do:
      "mk-b2 inline-flex h-10 cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border border-[#f0d5dc] bg-white px-[15px] text-[13px] font-bold text-[#a23a52] no-underline"

  defp button_classes(:danger),
    do:
      "mk-btn inline-flex h-10 cursor-pointer items-center justify-center gap-[7px] rounded-[11px] border-0 bg-[#c8546d] px-[17px] text-[13px] font-bold text-white no-underline"

  ## Choosing one of a few

  @doc """
  The segmented control: a few views of the same list, the current one white and raised, each
  with an optional count. It never runs past its row: on a narrow phone it scrolls sideways, with
  no bar shown. Each option is `%{value: "running", label: "Running", count: 37}`;
  a count of `:loading` is drawn as one that is not read yet, a text as it stands ("2 new"), and nil
  draws none.
  A press sends `event` with `phx-value-<param>` set to the option's value; an option with a
  `patch` is a link to that address instead, for views the address keeps.
  """
  attr(:options, :list, required: true)
  attr(:value, :any, required: true)
  attr(:event, :string, default: nil)
  attr(:param, :string, default: "option")
  attr(:target, :any, default: nil)
  attr(:label, :string, required: true, doc: "what the control chooses, for the screen reader")
  attr(:testid, :string, default: "segmented")
  attr(:wrap, :boolean, default: false, doc: "its options take as many rows as they need")

  def segmented(assigns) do
    ~H"""
    <div
      role="group"
      aria-label={@label}
      class={[
        "flex w-fit max-w-full gap-[3px] rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px]",
        @wrap && "flex-wrap",
        !@wrap &&
          "overflow-x-auto [scrollbar-width:none] max-[640px]:pe-6 max-[640px]:[mask-image:linear-gradient(to_right,#000_calc(100%-22px),transparent)] [&::-webkit-scrollbar]:hidden"
      ]}
      data-testid={@testid}
    >
      <.dynamic_tag
        :for={option <- @options}
        tag_name={if option[:patch], do: "a", else: "button"}
        {segment_press(option, @event, @param, @target, on?(option, @value))}
        data-testid={"#{@testid}-#{option.value}"}
        class={[
          "flex h-7 flex-none cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[7px] border-0 px-3 text-[11.5px] font-bold no-underline transition-[background] duration-150 max-[640px]:h-11 max-[420px]:gap-1 max-[420px]:px-[7px]",
          on?(option, @value) && "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.08)]",
          !on?(option, @value) && "bg-transparent text-[#5c5a54]"
        ]}
      >
        {option.label}
        <.count :if={option[:count] != nil} value={option.count} on={on?(option, @value)} />
      </.dynamic_tag>
    </div>
    """
  end

  defp segment_press(%{patch: patch}, _event, _param, _target, on?) when is_binary(patch),
    do: [
      href: patch,
      "data-phx-link": "patch",
      "data-phx-link-state": "push",
      "aria-current": on? && "page"
    ]

  defp segment_press(option, event, param, target, on?),
    do: [
      {"phx-value-#{param}", option.value},
      type: "button",
      "phx-click": event,
      "phx-target": target,
      "aria-pressed": to_string(on?)
    ]

  ## Pages of a list

  @doc """
  The pages under a list, on one line at every width: Previous, the page buttons and Next. The
  buttons are the window every CMS card list draws (`pager_entries/2`), so a list of 83 pages
  shows `Previous 1 … 3 4 5 6 7 … 83 Next`, and a phone (below 560px) `‹ 1 … 4 5 6 … 83 ›`. A
  press sends `event` with `phx-value-page`. Previous on the first page and Next on the last are
  off, or, with `ends_say`, send the page past the end, for the page to say there is none.
  """
  attr(:page, :integer, required: true)
  attr(:pages, :integer, required: true)
  attr(:event, :string, default: "page")
  attr(:target, :any, default: nil)
  attr(:testid, :string, required: true, doc: "the row's; each button carries `<testid>-button`")
  attr(:button_testid, :string, default: nil, doc: "each button's, in place of the default")
  attr(:ends_say, :boolean, default: false, doc: "Previous and Next still send past the ends")

  def pager(assigns) do
    assigns =
      assigns
      |> assign(:entries, pager_entries(assigns.page, assigns.pages))
      |> assign(:button_testid, assigns.button_testid || assigns.testid <> "-button")

    ~H"""
    <nav
      class="flex flex-none flex-nowrap items-center gap-[5px] max-[560px]:gap-1"
      aria-label={gettext("Pages")}
      data-testid={@testid}
    >
      <.page_button
        to={@page - 1}
        dead={@page <= 1}
        ends_say={@ends_say}
        event={@event}
        target={@target}
        testid={@button_testid}
      >
        <.glyph name="back" size={14} class="hidden max-[560px]:block" />
        <span class="max-[560px]:sr-only">{gettext("Previous")}</span>
      </.page_button>
      <%= for {entry, shows} <- @entries do %>
        <span
          :if={entry == :gap}
          class={["px-0.5 text-xs font-bold text-[#8a877f]", shows_class(shows)]}
          aria-hidden="true"
          data-testid={@testid <> "-gap"}
          data-shows={shows}
        >
          …
        </span>
        <.page_button
          :if={entry != :gap}
          to={entry}
          on={entry == @page}
          event={@event}
          target={@target}
          testid={@button_testid}
          class={shows_class(shows)}
          page={entry}
          shows={shows}
        >
          {entry}
        </.page_button>
      <% end %>
      <.page_button
        to={@page + 1}
        dead={@page >= @pages}
        ends_say={@ends_say}
        event={@event}
        target={@target}
        testid={@button_testid}
      >
        <span class="max-[560px]:sr-only">{gettext("Next")}</span>
        <.glyph name="chevr" size={14} class="hidden max-[560px]:block" />
      </.page_button>
    </nav>
    """
  end

  @doc """
  The page buttons of a pager at `page` of `pages`, each with where it shows. The window is the one
  every CMS card list draws, `MishkaCmsCoreWeb.Templates.CardChrome.page_window/2`: the first and
  last pages, two pages each side of `page`, and `:gap` for the rest. A phone keeps the ends and
  one page each side of `page`: the pages it leaves out are `:wide`, and where the window has no
  gap of its own beside them a `:narrow` gap stands in for them. Everything else is `:all`.

      pager_entries(4, 83)
      #=> [{1, :all}, {:gap, :narrow}, {2, :wide}, {3, :all}, {4, :all}, {5, :all}, {6, :wide},
      #=>  {:gap, :all}, {83, :all}]
  """
  @spec pager_entries(pos_integer(), pos_integer()) :: [
          {pos_integer() | :gap, :all | :wide | :narrow}
        ]
  def pager_entries(page, pages) do
    page
    |> MishkaCmsCoreWeb.Templates.CardChrome.page_window(pages)
    |> Enum.chunk_by(&on_phone?(&1, page, pages))
    |> Enum.flat_map(&place(&1, on_phone?(hd(&1), page, pages)))
  end

  defp on_phone?(:gap, _page, _pages), do: false
  defp on_phone?(number, page, pages), do: number in [1, pages] or abs(number - page) <= 1

  defp place(entries, true), do: Enum.map(entries, &{&1, :all})

  defp place(entries, false) do
    entries
    |> Enum.map(&left_out/1)
    |> then(&if(:gap in entries, do: &1, else: [{:gap, :narrow} | &1]))
  end

  defp left_out(:gap), do: {:gap, :all}
  defp left_out(number), do: {number, :wide}

  defp shows_class(:all), do: nil
  defp shows_class(:wide), do: "max-[560px]:hidden"
  defp shows_class(:narrow), do: "hidden max-[560px]:inline"

  attr(:to, :integer, required: true)
  attr(:on, :boolean, default: false)
  attr(:dead, :boolean, default: false)
  attr(:ends_say, :boolean, default: false)
  attr(:event, :string, required: true)
  attr(:target, :any, default: nil)
  attr(:testid, :string, required: true)
  attr(:class, :any, default: nil)
  attr(:page, :integer, default: nil)
  attr(:shows, :atom, default: nil)
  slot(:inner_block, required: true)

  defp page_button(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={@event}
      phx-target={@target}
      phx-value-page={@to}
      aria-current={@on && "page"}
      aria-disabled={@dead && "true"}
      disabled={@dead && !@ends_say}
      class={[
        "mk-b2 box-border inline-flex h-[30px] min-w-[30px] flex-none items-center justify-center whitespace-nowrap rounded-lg border px-2 text-xs font-bold",
        @on && "cursor-pointer border-[#17161a] bg-[#17161a] text-white",
        !@on && @dead && "cursor-default border-[#ecebe6] bg-white text-[#b8b5ae]",
        !@on && !@dead && "cursor-pointer border-[#ecebe6] bg-white text-[#3a382f]",
        @class
      ]}
      data-testid={@testid}
      data-page={@page}
      data-shows={@shows}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  @doc """
  Underlined tabs: the parts of one thing (a workflow's Runs, Versions, Trust). Same options and
  event as `segmented/1`. The shown tab follows its `aria-selected`, so a page that switches its
  panes in the browser gives `js` (a function from an option's value to a `Phoenix.LiveView.JS`
  that shows that pane and moves `aria-selected`) instead of `event`, and nothing goes to the server.

  With `keys` (an event name) the list answers the arrow keys the way a tab list does: only the
  shown tab is in the tab order, and a key pressed on it sends `keys` with `key` (`ArrowLeft`,
  `ArrowRight`) for the page to move the shown tab (`arrow_target/3` gives the new one). The page
  then sets `focus` and the shown tab takes the keyboard focus, so a person keeps going with the
  arrows; a press with the mouse leaves `focus` off. `panel` is the id of the pane the shown tab
  controls. `list_class` and `tab_class` replace the underlined look, for a card that draws its
  tabs as chips.
  """
  attr(:options, :list, required: true)
  attr(:value, :any, required: true)
  attr(:event, :string, default: nil)
  attr(:js, :any, default: nil)
  attr(:param, :string, default: "tab")
  attr(:target, :any, default: nil)
  attr(:id, :string, default: nil)
  attr(:testid, :string, default: "tabs")
  attr(:keys, :string, default: nil)
  attr(:focus, :boolean, default: false)
  attr(:panel, :string, default: nil)
  attr(:label, :string, default: nil, doc: "what the tabs choose, for the screen reader")
  attr(:list_class, :any, default: "flex flex-wrap gap-0.5 border-b border-[#ecebe6]")
  attr(:tab_class, :any, default: nil)

  def tabs(assigns) do
    ~H"""
    <div
      id={@id}
      role="tablist"
      aria-label={@label}
      class={@list_class}
      data-testid={@testid}
    >
      <button
        :for={option <- @options}
        id={@id && tab_id(@id, option.value, @focus && on?(option, @value))}
        type="button"
        role="tab"
        aria-selected={to_string(on?(option, @value))}
        aria-controls={@panel && on?(option, @value) && @panel}
        tabindex={@keys && ((on?(option, @value) && "0") || "-1")}
        phx-click={(@js && @js.(option.value)) || @event}
        phx-target={!@js && @target}
        phx-keydown={@keys && on?(option, @value) && @keys}
        phx-mounted={@focus && on?(option, @value) && Phoenix.LiveView.JS.focus()}
        {(@js && %{}) || %{"phx-value-#{@param}" => option.value}}
        data-testid={"#{@testid}-#{option.value}"}
        class={
          @tab_class ||
            [
              "-mb-px inline-flex cursor-pointer items-center gap-[7px] border-0 border-b-2 bg-transparent px-[13px] pt-2.5 pb-[11px] max-[640px]:min-h-11 text-[13px] outline-none focus-visible:rounded-t-[7px] focus-visible:bg-[#f6f5f1]",
              "border-transparent font-semibold text-[#6f6d68] aria-selected:border-[#5b57d6] aria-selected:font-extrabold aria-selected:text-[#17161a]"
            ]
        }
      >
        {option.label}
        <.count :if={option[:count] != nil} value={option.count} on={on?(option, @value)} />
      </button>
    </div>
    """
  end

  # A tab that takes the focus after an arrow key is a new element, so the browser mounts it and
  # `JS.focus/0` runs once; the id of every other press stays the same.
  defp tab_id(id, value, true), do: "#{id}-#{value}-focus"
  defp tab_id(id, value, _plain), do: "#{id}-#{value}"

  @doc """
  The value the arrow `key` moves a tab list to, from `value` among `values`, wrapping at both
  ends: `ArrowRight` the next, `ArrowLeft` the previous. Any other key answers `nil`.
  """
  @spec arrow_target(String.t(), [String.t()], String.t()) :: String.t() | nil
  def arrow_target(key, values, value) when key in ["ArrowRight", "ArrowLeft"] do
    count = length(values)
    at = Enum.find_index(values, &(&1 == value)) || 0
    step = if key == "ArrowRight", do: 1, else: -1

    Enum.at(values, Integer.mod(at + step, count))
  end

  def arrow_target(_key, _values, _value), do: nil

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
          {Localized.number(option.count)}
        </span>
      </button>
    </div>
    """
  end

  @doc "The place of a number that is not read yet, so no page says 0 before it knows."
  attr(:testid, :string, default: "count-loading")

  def count_loading(assigns) do
    ~H"""
    <span class="mk-skel inline-block h-3 w-5 rounded" aria-hidden="true" data-testid={@testid}></span>
    """
  end

  attr(:value, :any, required: true)
  attr(:on, :boolean, required: true)

  defp count(%{value: :loading} = assigns), do: ~H"<.count_loading />"

  defp count(assigns) do
    ~H"""
    <span class={[
      "rounded-[20px] px-1.5 text-[10px] font-extrabold",
      @on && "bg-[#eeedfb] text-[#4f4bcc]",
      !@on && "bg-[#eceae4] text-[#5c5a54]"
    ]}>
      {if is_binary(@value), do: @value, else: Localized.number(@value)}
    </span>
    """
  end

  defp on?(option, value), do: to_string(option.value) == to_string(value)

  ## The body of a drawer

  @drawer_tones %{
    ok: {"bg-[#edf7f1] text-[#177a53]", "bg-[#1f9d6b]"},
    warn: {"bg-[#fdf3dc] text-[#8a5a00]", "bg-[#e0a23a]"},
    danger: {"bg-[#fbeef1] text-[#a23a52]", "bg-[#c8546d]"},
    info: {"bg-[#f2f1fc] text-[#4f4bcc]", "bg-[#6d69e6]"},
    mute: {"bg-[#f2f1ec] text-[#5c5a54]", "bg-[#a8a5a0]"}
  }

  @doc "A question that opens its answer under it, `%{title:, text:}`; it stays open while the page changes."
  attr(:id, :string, required: true)
  attr(:help, :map, required: true)
  attr(:testid, :string, required: true)

  def help(assigns) do
    ~H"""
    <details
      id={@id}
      phx-mounted={JS.ignore_attributes(["open"])}
      class="mt-2"
      data-testid={@testid}
    >
      <summary class="inline-flex min-h-6 cursor-pointer items-center text-[11.5px] font-bold text-[#4f4bcc] max-[640px]:min-h-11">
        {@help.title}
      </summary>
      <p class="m-0 mt-1 text-[11.5px] leading-[1.55] font-medium text-[#3a382f]">{@help.text}</p>
    </details>
    """
  end

  @doc """
  One part of a drawer's body under its small upper-case title, as the design lays a drawer out:
  rows (`drawer_rows/1`), a list (`drawer_list/1`), a code block (`drawer_code/1`) or words.
  """
  attr(:title, :string, required: true)
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  def drawer_section(assigns) do
    ~H"""
    <section data-testid={@testid}>
      <h3 class="m-0 mb-2 text-[10.5px] font-bold uppercase leading-[1.45] tracking-[0.1em] text-[#5c5a54]">
        {@title}
      </h3>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc """
  Facts in a bordered box, one `{key, value}` or `{key, value, testid}` a row, the value bold on
  the right; the keys in `mono` have their value in the mono type.
  """
  attr(:rows, :list, required: true)
  attr(:mono, :list, default: [])

  def drawer_rows(assigns) do
    ~H"""
    <div class="overflow-hidden rounded-xl border border-[#ecebe6]">
      <div
        :for={row <- @rows}
        class="flex items-baseline justify-between gap-3.5 border-b border-[#f4f3ef] px-3 py-[9px] text-[12.5px] leading-[1.45]"
      >
        <span class="flex-none font-semibold text-[#6f6d68]">{elem(row, 0)}</span>
        <span
          class={[
            "min-w-0 text-right font-bold text-[#17161a] [overflow-wrap:anywhere]",
            elem(row, 0) in @mono && mono_font()
          ]}
          data-testid={tuple_size(row) == 3 && elem(row, 2)}
        >
          {elem(row, 1)}
        </span>
      </div>
    </div>
    """
  end

  @doc """
  Cards with a coloured dot, one per `%{title: "Permission", note: "May this person…", tone: :ok}`
  (`:note` and `:tone` may be left out; tones as `drawer_note/1`). One with `:patch` or `:navigate` is
  a link, with an arrow; `:testid` names it.
  """
  attr(:items, :list, required: true)
  attr(:roomy, :boolean, default: false, doc: "as a block of a record page lays them out")

  def drawer_list(assigns) do
    items =
      for item <- assigns.items,
          do: Map.put(item, :dot, elem(Map.fetch!(@drawer_tones, item[:tone] || :mute), 1))

    assigns = assign(assigns, :items, items)

    ~H"""
    <div class={["flex flex-col", (@roomy && "gap-2 px-5 pb-4") || "gap-1.5"]}>
      <.dynamic_tag
        :for={item <- @items}
        tag_name={if item[:patch] || item[:navigate], do: "a", else: "div"}
        {item_link(item)}
        class={[
          "flex items-start gap-2.5 border border-[#ecebe6] bg-[#faf9f6]",
          (@roomy && "rounded-xl px-3 py-2.5") || "rounded-[11px] px-[11px] py-[9px]",
          (item[:patch] || item[:navigate]) &&
            "mk-row no-underline hover:border-[#dcdbf5] max-[640px]:min-h-11"
        ]}
        data-testid={item[:testid]}
      >
        <span class={["mt-[5px] size-2 flex-none rounded-full", item.dot]}></span>
        <span class="min-w-0 flex-auto">
          <span class="block text-[12.5px] leading-[1.45] font-bold text-[#17161a]">
            {item.title}
          </span>
          <span
            :if={item[:note] not in [nil, ""]}
            class="block text-[11.5px] leading-[1.45] font-medium text-[#6f6d68]"
          >
            {item.note}
          </span>
        </span>
        <span
          :if={item[:patch] || item[:navigate]}
          class="mt-0.5 flex-none text-[#8a877f]"
          aria-hidden="true"
        >
          <.glyph name="chevr" size={13} />
        </span>
      </.dynamic_tag>
    </div>
    """
  end

  defp item_link(%{patch: "" <> to}),
    do: [href: to, "data-phx-link": "patch", "data-phx-link-state": "push"]

  defp item_link(%{navigate: "" <> to}),
    do: [href: to, "data-phx-link": "redirect", "data-phx-link-state": "push"]

  defp item_link(_plain), do: []

  @doc """
  Code on the dark block, with a Copy button (the `CopyToClipboard` hook) when it has an `id`.
  """
  attr(:code, :string, required: true)
  attr(:id, :string, default: nil)
  attr(:title, :string, default: nil)

  def drawer_code(assigns) do
    ~H"""
    <div class={[dark_block_class(), "rounded-xl px-[13px] py-[11px]"]}>
      <div :if={@id} class="mb-1.5 flex items-center justify-between gap-2">
        <span class="text-[10.5px] leading-[1.45] font-bold text-[#a5a1ff]">{@title}</span>
        <button
          id={@id}
          type="button"
          phx-hook="CopyToClipboard"
          data-copy={@code}
          data-testid={@id}
          class="group h-[22px] cursor-pointer rounded-md border border-[#3a3840] bg-transparent px-2 text-[10.5px] font-bold text-[#c9c7d1] hover:text-white"
        >
          <span class="group-data-[copied]:hidden">{gettext("Copy")}</span>
          <span class="hidden group-data-[copied]:inline">{gettext("Copied")}</span>
        </button>
      </div>
      <div
        class={[
          mono_font(),
          "text-[11.5px] leading-[1.6] wrap-anywhere whitespace-pre-wrap text-[#e8e6f0]"
        ]}
        phx-no-format
      >{@code}</div>
    </div>
    """
  end

  @doc "The lines a text gained (`:ins`) and lost (`:del`), as a drawer shows a difference."
  attr(:lines, :list, required: true, doc: "`{:ins | :del, line}`, in their order")
  attr(:testid, :string, default: nil)

  def drawer_lines(assigns) do
    ~H"""
    <div
      class={[
        dark_block_class(),
        mono_font(),
        "rounded-xl px-[13px] py-[11px] text-[11.5px] leading-[1.6] [overflow-wrap:anywhere]"
      ]}
      data-testid={@testid}
    >
      <div
        :for={{mark, line} <- @lines}
        class={["whitespace-pre-wrap", (mark == :ins && "text-[#8fd8b4]") || "text-[#f0a9b8]"]}
        data-mark={mark}
        phx-no-format
      >{(mark == :ins && "+ ") || "- "}{line}</div>
    </div>
    """
  end

  @doc "A tinted note in a drawer: `:mute` (the default), `:ok`, `:warn`, `:danger` or `:info`."
  attr(:tone, :atom, default: :mute, values: [:ok, :warn, :danger, :info, :mute])
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  def drawer_note(assigns) do
    assigns = assign(assigns, :classes, elem(Map.fetch!(@drawer_tones, assigns.tone), 0))

    ~H"""
    <div
      class={[
        "rounded-[11px] px-3 py-2.5 text-[12px] leading-[1.55] font-semibold",
        @classes,
        @class
      ]}
      data-testid={@testid}
      data-tone={@tone}
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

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
  A part of a page read after it connects (`MishkaAutomationWeb.PageRead`): skeleton rows while
  `read` loads, a sentence with **Try again** when it failed (`"read_retry"`, with `key`), and the
  inner block once it is read.
  """
  attr(:read, Phoenix.LiveView.AsyncResult, required: true)
  attr(:key, :string, required: true, doc: "the part, sent as `key` by Try again")
  attr(:title, :string, required: true, doc: "what could not be read")
  attr(:testid, :string, required: true)
  attr(:rows, :integer, default: 6)
  slot(:inner_block, required: true)

  def read_state(assigns) do
    ~H"""
    <.async_result :let={_read} assign={@read}>
      <:loading>
        <.card>
          <.list_state status={:loading} rows={@rows} testid={@testid <> "-loading"} />
        </.card>
      </:loading>
      <:failed :let={_reason}>
        <.card>
          <.list_state
            status={:error}
            title={@title}
            text={gettext("Nothing was changed. Try again in a moment.")}
            testid={@testid <> "-error"}
          >
            <:action>
              <.action_button
                phx-click="read_retry"
                phx-value-key={@key}
                data-testid={@testid <> "-retry"}
              >
                {gettext("Try again")}
              </.action_button>
            </:action>
          </.list_state>
        </.card>
      </:failed>
      {render_slot(@inner_block)}
    </.async_result>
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
    gettext("{$done} of {$total} steps done", done: done, total: length(steps))
  end

  @doc """
  The segments of `step_bar/1` for a run, from what the run keeps: `steps_done` done, then the step
  it is at in its state (`shown_state` `:run`, `:wait` or `:fail`; `:timer` moves as `:run`, a hold of
  a budget or a tool that is off waits as `:wait`), then the rest not reached. A run that ended well is all done; one that
  finished with a warning, as a stopped one, leaves the steps that did not run grey.
  """
  @spec run_segments(map()) :: [:done | :run | :wait | :fail | :todo]
  def run_segments(%{state: :held, steps_total: total}) when is_integer(total) and total > 0,
    do: List.duplicate(:todo, total)

  def run_segments(%{steps_total: total} = run) when is_integer(total) and total > 0 do
    done = min(run[:steps_done] || 0, total)

    case at_step(run[:shown_state]) do
      :ended -> List.duplicate(:done, total)
      nil -> List.duplicate(:done, done) ++ List.duplicate(:todo, total - done)
      state -> segments(min(done, total - 1), state, total)
    end
  end

  def run_segments(_run), do: []

  defp at_step(state) when state in [:ok, :asked, :sandbox], do: :ended
  defp at_step(:timer), do: :run
  defp at_step(state) when state in [:budget, :needs], do: :wait
  defp at_step(state) when state in [:run, :wait, :fail], do: state
  defp at_step(_state), do: nil

  defp segments(done, state, total),
    do: List.duplicate(:done, done) ++ [state] ++ List.duplicate(:todo, total - done - 1)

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
