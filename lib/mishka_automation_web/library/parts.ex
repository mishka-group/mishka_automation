# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Parts do
  @moduledoc """
  The blocks of the Library (#35), drawn as the design draws them (the board Library): the search
  and its counts, how one step is put together, the step types on their shelves with Used the
  most and the missing ones, the tools with what each may do by default, and the skills. Each
  press is an event of the page (`MishkaAutomationWeb.Live.Admin.Dashboard.Library.Index`) or a
  link to a page that exists.

  Below 980px the step types and their side column are one column, the tiles three a row and the
  tools a card each; below 640px the skills are one a row.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{AloneWhen, Catalog, Rules}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.PlainWords
  alias MishkaAutomation.Skills.Categories
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Library.{Page, Shelves, ToolChanges}
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  @first_chips 6
  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @muted "text-xs font-medium text-[#6f6d68]"
  @b2 "mk-b2 inline-flex h-9 cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"
  @chip "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-2 py-[3px] text-[11px] font-semibold text-[#3a382f] no-underline"
  # The tools table's columns follow the width of its card, not the screen: the sidebar takes its
  # share. Over 1040px all six; below it Used by goes; below 760px the From goes too (a phone's
  # cards, under 980px of screen, show each in its line, Used by too). The Tool column takes what is left.
  @tgrid "grid grid-cols-[minmax(0,1.7fr)_130px_104px_230px_120px_84px] items-center gap-3 " <>
           "min-[981px]:@max-[1039px]:grid-cols-[minmax(0,1.5fr)_130px_104px_230px_84px] " <>
           "min-[981px]:@max-[759px]:grid-cols-[minmax(0,1.5fr)_104px_230px_84px] " <>
           "max-[980px]:grid-cols-1 max-[980px]:gap-2"
  @used_hidden "min-[981px]:@max-[1039px]:hidden"
  @from_hidden "min-[981px]:@max-[759px]:hidden"

  @tiles %{
    l: "bg-[#eeedfb] text-[#4f4bcc]",
    g: "bg-[#e9f6ef] text-[#177a53]",
    b: "bg-[#eef1fb] text-[#3d55b8]",
    a: "bg-[#fbf0e3] text-[#8a5a00]",
    r: "bg-[#fbeef1] text-[#a23a52]",
    n: "bg-[#f2f1ec] text-[#5c5a54]"
  }

  defp card, do: @card
  defp title_class, do: @title
  defp muted, do: @muted
  defp b2, do: @b2
  defp chip, do: @chip
  defp tgrid, do: @tgrid
  defp tile(tone), do: Map.get(@tiles, tone, @tiles.n)

  ## The search

  @doc """
  The search (`MishkaAutomation.Library.Search`), how many of each the words find, and Clear the
  search. Each count opens its block.
  """
  attr(:q, :string, default: nil)
  attr(:counts, :list, required: true, doc: "`[{label, anchor, shown, all}]`")

  attr(:read, Phoenix.LiveView.AsyncResult,
    required: true,
    doc: "the read of the shelves: no count is drawn before it answers"
  )

  attr(:user, :map, required: true)

  def search(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-3" data-testid="library-search-bar">
      <div
        class={[
          "relative max-w-[520px] flex-[1_1_360px] [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
          "[&_input]:h-[42px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:bg-white [&_input]:pl-9 [&_input]:text-[12.5px] [&_input]:font-medium [&_input]:text-[#3a382f]",
          "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
        ]}
        data-testid="library-search"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id="library-search-form"
          resource={MishkaAutomation.Library.Search}
          current_user={@user}
          submit={:external}
          defaults={%{q: @q}}
        />
        <span class="pointer-events-none absolute top-[13px] left-3 flex text-[#6f6d68]">
          <Components.glyph name="search" size={15} />
        </span>
      </div>
      <a
        :for={{label, anchor, shown, all} <- @counts}
        href={"#" <> anchor}
        class={[chip(), "px-2.5! py-[5px]!"]}
        data-testid={"library-count-" <> anchor}
      >
        {label}
        <Components.count_loading
          :if={@read.loading}
          testid={"library-count-" <> anchor <> "-loading"}
        />
        <span
          :if={@read.ok?}
          class={[Components.mono_font(), "text-[10.5px] text-[#4f4bcc]"]}
        >
          {if @q,
            do: gettext("{$shown} of {$all}", shown: shown, all: all),
            else: Localized.number(all)}
        </span>
      </a>
      <button
        :if={@q}
        type="button"
        phx-click="clear_q"
        class="cursor-pointer border-0 bg-transparent px-1 text-xs font-extrabold text-[#4f4bcc]"
        data-testid="library-clear-q"
      >
        {gettext("Clear the search")}
      </button>
    </div>
    """
  end

  ## How one step is put together

  @doc """
  "How one step is put together": an AI step of the site and its five parts, each opening the
  block or page it comes from. "Open the builder" opens that step.
  """
  attr(:anatomy, :map, required: true, doc: "`MishkaAutomationWeb.Library.Anatomy.read/1`")

  def anatomy(assigns) do
    ~H"""
    <section
      class="rounded-2xl border border-[#dcdbf5] bg-[#faf9ff] p-5"
      data-testid="library-anatomy"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div>
          <div class="text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#4f4bcc]">
            {gettext("How one step is put together")}
          </div>
          <div class={["mt-1 text-[17px] font-semibold text-[#17161a]", Components.space_font()]}>
            {@anatomy.title}
            <span class="text-[11px] font-semibold text-[#5c5a54]" title={@anatomy.key}>
              {@anatomy.kind}
            </span>
          </div>
        </div>
        <span class="inline-flex flex-wrap items-center gap-2.5">
          <span class="text-xs font-medium text-[#6f6d68]">
            {gettext(
              "In the builder you drag these onto a step. Here you manage the shelves they come from."
            )}
          </span>
          <.link
            navigate={@anatomy.builder || Routes.workflows_path()}
            class="max-[640px]:hidden whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
            data-testid="library-open-builder"
          >
            {gettext("Open the builder")}
          </.link>
        </span>
      </div>
      <div class="mt-3.5 flex items-stretch gap-2 max-[980px]:grid max-[980px]:grid-cols-2 max-[640px]:grid-cols-1">
        <div
          :for={{part, index} <- Enum.with_index(@anatomy.parts)}
          class="flex min-w-0 flex-[1_1_0] items-center gap-2"
        >
          <a
            href={part_href(part.key)}
            class="mk-card block min-w-0 flex-auto rounded-[13px] border border-[#e4e2f7] bg-white p-3 text-inherit no-underline"
            data-testid="library-anatomy-part"
            data-part={part.key}
          >
            <div class="flex items-center gap-2">
              <span class={[
                "flex h-7 w-7 flex-none items-center justify-center rounded-lg",
                tile(part.tone)
              ]}>
                <Components.glyph name={part.icon} size={14} />
              </span>
              <span class="text-[10.5px] font-bold text-[#6f6d68]">{part.label}</span>
            </div>
            <div class="mt-2 text-[12.5px] font-bold text-[#17161a]">{part.value}</div>
            <div class="mt-0.5 text-[11px] font-medium text-[#6f6d68]">{part.note}</div>
          </a>
          <span
            :if={index < length(@anatomy.parts) - 1}
            class={[
              "flex-none text-base font-semibold text-[#8b87ea] max-[980px]:hidden",
              Components.space_font()
            ]}
          >
            +
          </span>
        </div>
      </div>
    </section>
    """
  end

  defp part_href("model"), do: Routes.settings_path("models")
  defp part_href("tools"), do: "#tools"
  defp part_href("skills"), do: "#skills"
  defp part_href("guard"), do: Routes.trust_path()
  defp part_href(_part), do: "#steps"

  ## Step types

  @doc """
  The step types on their shelves (the step families, then Other steps, the engine's own and the
  missing ones), filtered by risk class and words, each tile opening its page.
  """
  attr(:library, :map, required: true)
  attr(:risk, :string, default: "all")
  attr(:q, :string, default: nil)

  def step_types(assigns) do
    ~H"""
    <.live_component module={Shelves} id="library-step-types" library={@library} risk={@risk} q={@q} />
    """
  end

  @doc """
  The Step types card itself, as `MishkaAutomationWeb.Library.Shelves` draws it with the pages of
  shelves and tiles it shows (`MishkaAutomationWeb.Library.Page.paged/3`): its "N more" tile and its
  "N more categories" row press that component (`myself`).
  """
  attr(:library, :map, required: true)
  attr(:risk, :string, default: "all")
  attr(:q, :string, default: nil)
  attr(:shelf_pages, :integer, default: 1)
  attr(:tile_pages, :map, default: %{})
  attr(:myself, :any, required: true)

  def step_types_card(assigns) do
    matching =
      for shelf <- assigns.library.shelves,
          items =
            Enum.filter(
              assigns.library.types,
              &(&1.shelf == shelf.key and Page.risk_hit?(&1, assigns.risk) and
                  Page.step_hit?(&1, assigns.q))
            ),
          items != [],
          do: Map.put(shelf, :items, items)

    paged = Page.paged(matching, assigns.shelf_pages, assigns.tile_pages)
    all = length(assigns.library.types)
    shown = Enum.sum_by(matching, &length(&1.items))

    plugins =
      assigns.library.types |> Enum.reject(& &1.missing?) |> Enum.map(& &1.shelf) |> Enum.uniq()

    held = MapSet.new(assigns.library.types, &Atom.to_string(&1.risk))

    assigns =
      assign(assigns,
        shelves: paged.shelves,
        more_shelves: paged.more,
        all: all,
        shown: shown,
        families: length(plugins),
        risks: Enum.filter(Page.risks(), &chip?(&1, held, assigns.risk))
      )

    ~H"""
    <section id="steps" class={[card(), "min-w-0 scroll-mt-20 p-5"]} data-testid="library-step-types">
      <div class="flex flex-wrap items-end justify-between gap-2.5">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>{gettext("Step types")}</h2>
          <div class={["mt-[3px]", muted()]} data-testid="library-step-types-sub">
            <%= if @shown == @all do %>
              {gettext(
                ".input {$count :number}\n.match $count\none {{1 kind of step on {$shelves} shelves. The strip on the left of each tile is its risk class. Press one to open it.}}\n* {{{$count} kinds of step on {$shelves} shelves. The strip on the left of each tile is its risk class. Press one to open it.}}",
                shelves: @families,
                count: @all
              )}
            <% else %>
              {gettext("Showing {$shown} of {$all}.", shown: @shown, all: @all)}
            <% end %>
          </div>
        </div>
        <div class="flex flex-wrap gap-1.5" data-testid="library-risk">
          <button
            :for={{value, label} <- @risks}
            type="button"
            phx-click="risk"
            phx-value-risk={value}
            aria-pressed={to_string(@risk == value)}
            class={[
              "inline-flex h-7 cursor-pointer items-center gap-1.5 rounded-[9px] border px-2.5 text-[11px] font-bold transition-[background] duration-150",
              @risk == value && "border-[#17161a] bg-[#17161a] text-white",
              @risk != value && "border-[#ecebe6] bg-white text-[#3a382f]"
            ]}
            data-testid={"library-risk-" <> value}
          >
            <span class={[
              "h-3 w-1 rounded-sm",
              (value == "all" && "bg-[#17161a]") || Page.strip(String.to_existing_atom(value))
            ]}></span>
            {label}
          </button>
        </div>
      </div>
      <div class="mt-3.5 flex flex-col gap-2.5">
        <div
          :for={shelf <- @shelves}
          class="grid grid-cols-[112px_minmax(0,1fr)] items-start gap-2.5 max-[640px]:grid-cols-1"
          data-testid="library-shelf"
          data-shelf={shelf.key}
        >
          <div
            class="flex items-center gap-2 pt-1"
            title={shelf[:summary]}
            data-testid="library-shelf-label"
          >
            <span class={[
              "flex h-7 w-7 flex-none items-center justify-center rounded-lg",
              shelf.tone |> Page.shelf_tile() |> elem(0)
            ]}>
              <Components.glyph name={shelf.tone |> Page.shelf_tile() |> elem(1)} size={14} />
            </span>
            <span class="min-w-0">
              <span class="block text-xs font-bold text-[#17161a]">{shelf.label}</span>
              <span class="block text-[10.5px] font-medium text-[#6f6d68]">
                {gettext(
                  ".input {$count :number}\n.match $count\none {{1 step}}\n* {{{$count} steps}}",
                  count: shelf.matched
                )}
              </span>
            </span>
          </div>
          <div
            class="grid grid-cols-[repeat(auto-fill,minmax(104px,1fr))] gap-1.5"
            aria-live="polite"
            data-testid="library-shelf-tiles"
          >
            <.link
              :for={{type, at} <- Enum.with_index(shelf.items)}
              navigate={Routes.step_type_path(type.key)}
              phx-mounted={at == shelf.first_new && JS.focus()}
              title={"#{type.key}\n#{type.summary}"}
              class={[
                "mk-card relative box-border block min-h-14 overflow-hidden rounded-[10px] border py-2 pr-2 pl-3 no-underline",
                type.missing? && "border-dashed border-[#e8b9c4] bg-[#fdf8f8]",
                !type.missing? && "border-solid border-[#ecebe6] bg-white",
                type.off? && "opacity-45"
              ]}
              data-testid="library-step-type"
              data-key={type.key}
              data-risk={type.risk}
            >
              <span class={["absolute inset-y-0 left-0 w-1", Page.strip(type.risk)]}></span>
              <span
                class={[
                  "block text-[12px] font-bold leading-[1.25]",
                  (type.missing? && "text-[#a23a52]") || "text-[#17161a]"
                ]}
                data-role="name"
              >
                {type.label}
              </span>
              <span
                class={[
                  "mt-[3px] line-clamp-2 text-[9px] font-medium leading-[1.3] [overflow-wrap:anywhere]",
                  Components.mono_font(),
                  (type.missing? && "text-[#a23a52]") || Page.key_ink(shelf.tone)
                ]}
                data-role="key"
              >
                {type.key}
              </span>
            </.link>
            <button
              :if={shelf.more > 0}
              type="button"
              phx-click="more_tiles"
              phx-value-shelf={shelf.key}
              phx-target={@myself}
              aria-label={
                gettext("Show {$count} more steps of {$shelf}",
                  count: min(shelf.more, Page.tiles_per()),
                  shelf: shelf.label
                )
              }
              class="mk-card relative box-border block min-h-14 cursor-pointer overflow-hidden rounded-[10px] border border-solid border-[#ecebe6] bg-white py-2 pr-2 pl-3 text-left"
              data-testid="library-shelf-more"
            >
              <span class="absolute inset-y-0 left-0 w-1 bg-[#cfcdc6]"></span>
              <span class={[
                "block truncate text-[9.5px] font-semibold text-[#6f6d68]",
                Components.mono_font()
              ]}>
                +
              </span>
              <span class="mt-[3px] block text-[11.5px] font-bold leading-[1.25] text-[#17161a]">
                {gettext("{$count} more", count: shelf.more)}
              </span>
            </button>
          </div>
        </div>
        <button
          :if={@more_shelves > 0}
          type="button"
          phx-click="more_shelves"
          phx-target={@myself}
          class="mk-card box-border flex min-h-14 w-full cursor-pointer items-center gap-2 rounded-[10px] border border-solid border-[#ecebe6] bg-white px-3 py-2 text-left"
          data-testid="library-shelves-more"
        >
          <span class="flex h-7 w-7 flex-none items-center justify-center rounded-lg bg-[#f2f1ec] text-[#5c5a54]">
            <Components.glyph name="plus" size={14} />
          </span>
          <span class="text-xs font-bold text-[#17161a]">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 more category}}\n* {{{$count} more categories}}",
              count: @more_shelves
            )}
          </span>
        </button>
        <div
          :if={@shown == 0}
          class="flex flex-col items-center gap-1.5 px-5 py-[30px] text-center"
          data-testid="library-step-types-empty"
        >
          <span class="flex h-10 w-10 flex-none items-center justify-center rounded-xl bg-[#f2f1ec] text-[#5c5a54]">
            <Components.glyph name="search" size={18} />
          </span>
          <div class="text-sm font-bold text-[#17161a]">{gettext("No step type matches")}</div>
          <div class={["max-w-[420px]", muted()]}>{no_steps_text(@q, @risk)}</div>
          <button type="button" phx-click="clear_steps" class={[b2(), "mt-1.5"]}>
            {gettext("Show all {$count}", count: @all)}
          </button>
        </div>
      </div>
    </section>
    """
  end

  # "Always a person" is a chip only while a step type of that class is installed (or picked): the
  # other classes cannot reach one, and none of the shipped step types is one.
  defp chip?({"person", _label}, held, risk),
    do: risk == "person" or MapSet.member?(held, "person")

  defp chip?(_risk, _held, _picked), do: true

  defp no_steps_text(nil, _risk), do: gettext("No step type has this risk class.")
  defp no_steps_text(q, "all"), do: gettext("Nothing fits \"{$q}\".", q: q)
  defp no_steps_text(q, _risk), do: gettext("Nothing fits \"{$q}\" in this risk class.", q: q)

  @doc "Used the most: the step types held by the most workflows, each a bar of the first one's count."
  attr(:top, :list, required: true)

  def top(assigns) do
    assigns = assign(assigns, :max, assigns.top |> Enum.map(& &1.used) |> Enum.max(fn -> 1 end))

    ~H"""
    <section class={[card(), "overflow-hidden"]} data-testid="library-top">
      <div class="px-[18px] pt-[18px] pb-2.5">
        <h2 class={[title_class(), Components.space_font()]}>{gettext("Used the most")}</h2>
        <div class={["mt-[3px]", muted()]}>
          {gettext("Step types by the workflows that hold one. Press one to open it.")}
        </div>
      </div>
      <.link
        :for={type <- @top}
        navigate={Routes.step_type_path(type.key)}
        class="mk-row block border-t border-[#f0efea] px-[18px] py-[9px] text-inherit no-underline"
        data-testid="library-top-row"
      >
        <span class="flex items-baseline justify-between gap-2">
          <span class="text-[12.5px] font-bold text-[#17161a]">{type.label}</span>
          <span class={[Components.mono_font(), "text-[10.5px] text-[#5c5a54]"]}>
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
              count: type.used
            )}
          </span>
        </span>
        <span class="mt-1.5 block h-[5px] rounded-[3px] bg-[#f0efea]">
          <span
            class={["block h-[5px] rounded-[3px]", Page.bar(type.risk)]}
            style={"width: #{round(type.used / @max * 100)}%"}
          ></span>
        </span>
      </.link>
      <div :if={@top == []} class={["border-t border-[#f0efea] px-[18px] py-3.5", muted()]}>
        {gettext("No workflow holds a step yet.")}
      </div>
    </section>
    """
  end

  @doc "Keys workflows still hold after their plugin left, so a person sees what to install or remove; it opens the first one."
  attr(:missing, :list, required: true)

  def missing(%{missing: []} = assigns) do
    ~H"""
    <div
      class="rounded-2xl border border-[#ecebe6] bg-[#faf9f6] px-[18px] py-4"
      data-testid="library-missing-none"
    >
      <div class="flex items-center gap-[9px]">
        <span class="flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#e9f6ef] text-[#177a53]">
          <Components.glyph name="check" size={15} />
        </span>
        <span class="text-[13px] font-bold text-[#17161a]">{gettext("No step type is missing")}</span>
      </div>
      <div class="mt-2 text-xs font-medium leading-[1.55] text-[#5c5a54]">
        {gettext("Every step a workflow holds comes from a plugin that is installed.")}
      </div>
    </div>
    """
  end

  def missing(assigns) do
    [first | _rest] = assigns.missing
    assigns = assign(assigns, first: first, held: Enum.sum_by(assigns.missing, & &1.used))

    ~H"""
    <.link
      navigate={Routes.step_type_path(@first.key)}
      class="mk-card block rounded-2xl border border-dashed border-[#e8b9c4] bg-[#fdf8f8] px-[18px] py-4 text-inherit no-underline"
      data-testid="library-missing"
    >
      <div class="flex items-center gap-[9px]">
        <span class="flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#fbeef1] text-[#a23a52]">
          <Components.glyph name="warn" size={15} />
        </span>
        <span class="text-[13px] font-bold text-[#17161a]">
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 step type is missing}}\n* {{{$count} step types are missing}}",
            count: length(@missing)
          )}
        </span>
      </div>
      <div class="mt-2 text-xs font-medium leading-[1.55] text-[#5c5a54]">
        <span class="font-semibold text-[#a23a52]" title={@first.key}>{PlainWords.step_type(
          @first.key
        )}</span>
        {gettext(
          ".input {$count :number}\n.match $count\none {{comes from a plugin that is not installed. 1 workflow cannot publish a new version. Nothing crashes.}}\n* {{comes from a plugin that is not installed. {$count} workflows cannot publish a new version. Nothing crashes.}}",
          count: @held
        )}
      </div>
      <div class="mt-2 text-xs font-extrabold text-[#a23a52]">{gettext("Open it →")}</div>
    </.link>
    """
  end

  ## Tools

  @doc """
  The tools: what each may do by default on the site (pressed to change it), filtered by that
  default, by source, by a part of its name (`tq`) and by the page's words, a page of ten at a time.
  """
  attr(:tools, :list, required: true, doc: "every tool, with its policy")
  attr(:shown, :list, required: true, doc: "the tools that pass the filters")
  attr(:page, :integer, required: true)
  attr(:pol, :string, default: "all")
  attr(:source, :string, default: "all")
  attr(:q, :string, default: nil)
  attr(:tq, :string, default: nil, doc: "the words that find a tool by its name")
  attr(:user, :map, required: true)
  attr(:site, :string, required: true, doc: "the site the policies are set for, in words")

  attr(:one_site?, :boolean,
    default: true,
    doc: "whether one site is picked: on All sites who uses a tool is not counted"
  )

  attr(:uncallable, :integer,
    default: 0,
    doc:
      "how many declared operations cannot be called (`MishkaAutomation.Hub.Catalog.uncallable/0`)"
  )

  attr(:dropped, :list,
    default: [],
    doc:
      "the declared tools the hub left out, with why (`MishkaAutomation.Hub.Catalog.dropped/0`)"
  )

  def tools(assigns) do
    {items, pages} = Page.page(assigns.shown, assigns.page)
    page = assigns.page |> max(1) |> min(pages)
    total = length(assigns.shown)
    offered = Enum.filter(assigns.tools, & &1.offered?)

    assigns =
      assign(assigns,
        used_hidden: @used_hidden,
        from_hidden: @from_hidden,
        items: items,
        pages: pages,
        page: page,
        total: total,
        first: (page - 1) * Page.per() + 1,
        last: min(total, page * Page.per()),
        asks: Enum.count(assigns.tools, &(&1.policy == :ask and not Page.person?(&1))),
        nevers: Enum.count(assigns.tools, &(&1.policy == :never and not Page.person?(&1))),
        persons: Enum.count(assigns.tools, &Page.person?/1),
        counted: Catalog.count(offered),
        listed: length(assigns.tools),
        sources: sources(assigns.tools, offered),
        held_back: Enum.count(assigns.tools, &(not &1.offered? and not Page.person?(&1)))
      )

    ~H"""
    <section
      id="tools"
      class={[card(), "@container scroll-mt-20 overflow-hidden"]}
      data-testid="library-tools"
    >
      <div class="flex flex-col items-start gap-2.5 px-5 pt-[18px] pb-3">
        <div class="min-w-0">
          <h2 class={[title_class(), Components.space_font()]}>{gettext("Tools")}</h2>
          <div class={["mt-[3px]", muted()]} data-testid="library-tools-sub">
            {gettext(
              ".input {$count :number}\n.match $count\none {{What an AI step or a bot may call. {$listed :number} tools are listed below. 1 of them, from {$sources}, may be used on {$site} now. Press a name to open it.}}\n* {{What an AI step or a bot may call. {$listed :number} tools are listed below. {$count} of them, from {$sources}, may be used on {$site} now. Press a name to open it.}}",
              sources: sources_of(@counted.sources, length(@sources)),
              site: @site,
              count: @counted.tools,
              listed: @listed
            )}
          </div>
          <div :if={@held_back > 0} class={["mt-[3px]", muted()]} data-testid="library-tools-held">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 more is listed but not offered here: turned off, set to Never, or of an extension off on this site.}}\n* {{{$count} more are listed but not offered here: turned off, set to Never, or of an extension off on this site.}}",
              count: @held_back
            )}
          </div>
          <div :if={@persons > 0} class={["mt-[3px]", muted()]} data-testid="library-tools-persons">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 more is a person's: only a person runs it, in the admin. It counts under \"A person's\", not under \"Never\".}}\n* {{{$count} more are a person's: only a person runs them, in the admin. They count under \"A person's\", not under \"Never\".}}",
              count: @persons
            )}
          </div>
          <div
            :if={@uncallable > 0}
            class={["mt-[3px]", muted()]}
            data-testid="library-tools-uncallable"
          >
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 more an extension declares cannot be called: the resource or action it names is missing.}}\n* {{{$count} more an extension declares cannot be called: the resource or action they name is missing.}}",
              count: @uncallable
            )}
          </div>
          <div
            :if={@dropped != []}
            class={["mt-[3px]", muted()]}
            data-testid="library-tools-dropped"
          >
            {dropped_text(@dropped)}
          </div>
        </div>
        <div class="flex max-w-full flex-wrap items-center gap-2">
          <Components.segmented
            options={[
              %{value: "all", label: gettext("All"), count: length(@tools)},
              %{value: "ask", label: gettext("Asks first"), count: @asks},
              %{value: "never", label: gettext("Never"), count: @nevers},
              %{value: "person", label: gettext("A person's"), count: @persons}
            ]}
            value={@pol}
            event="pol"
            param="pol"
            label={gettext("What it may do by default")}
            testid="library-pol"
          />
          <div
            class={[
              "relative [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden [&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0",
              "[&_select]:h-9 [&_select]:rounded-[10px] [&_select]:border-[#ecebe6] [&_select]:bg-white [&_select]:py-0 [&_select]:pl-2 [&_select]:text-xs [&_select]:font-bold [&_select]:text-[#3a382f]",
              "[&_form_.grid]:flex! [&_form_.grid]:flex-wrap [&_form_.grid]:items-center [&_form_.grid]:gap-2",
              "[&_input]:h-9 [&_input]:w-[240px] [&_input]:max-w-full [&_input]:rounded-[10px] [&_input]:border-[#ecebe6] [&_input]:bg-white [&_input]:px-3 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]"
            ]}
            data-testid="library-source"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="library-source-form"
              resource={MishkaAutomation.Library.SourcePick}
              current_user={@user}
              submit={:external}
              defaults={%{source: @source, sources: @sources, tq: @tq}}
            />
          </div>
        </div>
      </div>
      <div class={[
        tgrid(),
        "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54] max-[980px]:hidden"
      ]}>
        <span>{gettext("Tool")}</span>
        <span class={@from_hidden}>{gettext("From")}</span>
        <span>{gettext("Risk")}</span>
        <span>{gettext("What it may do by default")}</span>
        <span class={@used_hidden}>{gettext("Used by")}</span>
        <span class="text-right">{gettext("Calls today")}</span>
      </div>
      <div data-testid="library-tool-rows">
        <.tool_row :for={tool <- @items} tool={tool} one_site?={@one_site?} />
        <div
          :if={@total == 0}
          class="flex flex-col items-center gap-1.5 px-5 py-[30px] text-center"
          data-testid="library-tools-empty"
        >
          <span class="flex h-10 w-10 flex-none items-center justify-center rounded-xl bg-[#f2f1ec] text-[#5c5a54]">
            <Components.glyph name="search" size={18} />
          </span>
          <div class="text-sm font-bold text-[#17161a]">{gettext("No tool matches")}</div>
          <div class={["max-w-[420px]", muted()]}>{no_tools_text(@q, @tq, @tools)}</div>
          <button type="button" phx-click="clear_tools" class={[b2(), "mt-1.5"]}>
            {gettext("Show all {$count}", count: length(@tools))}
          </button>
        </div>
      </div>
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-[11px]">
        <span class="text-[11.5px] font-medium text-[#6f6d68]" data-testid="library-tools-foot">
          <%= if @total > 0 do %>
            {gettext(
              "Showing {$first} to {$last} of {$total}. A tool that deletes stays with a person, at every level.",
              first: @first,
              last: @last,
              total: @total
            )}
          <% else %>
            {gettext("Nothing to show.")}
          <% end %>
        </span>
        <Components.pager
          page={@page}
          pages={@pages}
          ends_say
          testid="library-pages"
          button_testid="library-page"
        />
      </div>
    </section>
    """
  end

  # The page of the server a tool comes from, outside or inside.
  defp server_path(%{server_id: id}) when is_binary(id), do: Routes.hub_server_path(id)
  defp server_path(tool), do: Routes.hub_site_server_path(tool.source || :other)

  # The sources that offer a tool here, out of the ones the source select lists.
  defp sources_of(all, all),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 source}}\n* {{{$count} sources}}",
        count: all
      )

  defp sources_of(offering, all),
    do: gettext("{$offering} of the {$all} sources", offering: offering, all: all)

  # Each source of the tools listed, with how many of its tools are offered and how many listed.
  defp sources(tools, offered) do
    offered = offered |> Tools.sources() |> Map.new()

    for {source, listed} <- Tools.sources(tools),
        do: {source, Map.get(offered, source, 0), listed}
  end

  # The tools the hub left out, by name (the first five), and why in one sentence.
  defp dropped_text(dropped) do
    {shown, more} = dropped |> Enum.map(& &1.name) |> Enum.split(5)

    gettext(
      ".input {$count :number}\n.match $count\none {{1 more an extension declares is left out of the hub, since its input schema did not build or its declaration is not valid: {$names}. The server log says why.}}\n* {{{$count} more an extension declares are left out of the hub, since their input schema did not build or their declaration is not valid: {$names}. The server log says why.}}",
      count: length(dropped),
      names: Enum.join(shown, ", ") <> ((more == [] && "") || ", …")
    )
  end

  defp no_tools_text(nil, nil, []), do: gettext("No installed extension declares a tool yet.")
  defp no_tools_text(nil, nil, _tools), do: gettext("No tool from this source has this default.")

  defp no_tools_text(q, nil, _tools),
    do: gettext("Nothing fits \"{$q}\" with these filters.", q: q)

  defp no_tools_text(_q, tq, _tools),
    do: gettext("No tool named \"{$q}\" fits these filters.", q: tq)

  attr(:tool, :map, required: true)
  attr(:one_site?, :boolean, required: true)

  defp tool_row(assigns) do
    {risk, risk_class} = Page.risk_pill(assigns.tool.risk)

    assigns =
      assign(assigns,
        use: assigns.tool.use,
        risk: risk,
        risk_class: risk_class,
        used_hidden: @used_hidden,
        from_hidden: @from_hidden
      )

    ~H"""
    <div
      class={[
        tgrid(),
        "mk-row border-b border-[#f0efea] px-5 py-2.5 max-[980px]:py-3.5"
      ]}
      data-testid="library-tool"
      data-name={@tool.name}
      data-policy={@tool.policy}
    >
      <span class="min-w-0">
        <.link
          navigate={Routes.tool_path(@tool.name)}
          class="block truncate text-[13px] font-semibold text-[#17161a] no-underline"
          data-testid="library-tool-name"
        >
          {Tools.name_of(@tool.name)}
        </.link>
        <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
          <span class={["mr-1 text-[10.5px] text-[#8a8880]", Components.mono_font()]}>{@tool.name}</span>
          {@tool.summary}{if @tool.off?, do: gettext(" · turned off")}
        </span>
      </span>
      <span class={["min-w-0 max-[980px]:inline-flex max-[980px]:gap-2", @from_hidden]}>
        <.link
          navigate={server_path(@tool)}
          class={[chip(), "max-w-full truncate no-underline hover:text-[#17161a]"]}
          data-testid="library-tool-from"
        >
          {@tool.source}
        </.link>
        <span class={[
          "hidden items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold max-[980px]:inline-flex",
          @risk_class
        ]}>
          {@risk}
        </span>
      </span>
      <span class="min-w-0 max-[980px]:hidden" data-testid="library-tool-risk">
        <span class={[
          "inline-flex max-w-full items-center gap-1.5 rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold leading-tight",
          @risk_class
        ]}>
          {@risk}
        </span>
      </span>
      <span class="min-w-0" data-testid="library-tool-default">
        <span
          class="flex w-full min-w-0 gap-[3px] rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px]"
          role="group"
          aria-label={gettext("What {$name} may do by default", name: Tools.name_of(@tool.name))}
          data-cap={@tool[:cap] && @tool.cap.cap}
        >
          <button
            :for={choice <- choices(@tool)}
            type="button"
            phx-click="policy"
            phx-value-name={@tool.name}
            phx-value-policy={choice.policy}
            disabled={choice.held?}
            aria-disabled={to_string(choice.held?)}
            aria-pressed={to_string(choice.on?)}
            aria-label={choice.why && choice.label <> ". " <> choice.why}
            title={choice.why}
            class={[
              "inline-flex h-[26px] min-w-0 flex-auto items-center justify-center gap-1 rounded-[7px] border-0 px-1.5 text-[11px] font-bold transition-[background] duration-150",
              (choice.held? && "cursor-not-allowed") || "cursor-pointer",
              choice.on? && Page.policy_on(choice.tone),
              choice.lock? && "shadow-[inset_0_0_0_1px_currentColor]",
              !choice.on? && choice.held? && "bg-transparent text-[#b8b5ae]",
              !choice.on? && !choice.held? && "bg-transparent text-[#6f6d68]",
              choice.was? && "line-through"
            ]}
            data-testid={"library-tool-policy-#{choice.policy}"}
            data-lock={choice.lock?}
            data-was={choice.was?}
          >
            <Components.glyph :if={choice.lock?} name="lock" size={10} stroke="2.2" />
            <span class="truncate">{choice.label}</span>
          </button>
        </span>
        <span
          :if={ToolChanges.alone_changed?(@tool)}
          class="mt-1 block text-[11px] font-medium leading-[1.35] text-[#8a5a00]"
          data-testid="library-tool-changed-alone"
        >
          {ToolChanges.alone_text()}
        </span>
        <span
          :if={asks_when = beside(@tool)}
          class="mt-1 block text-[11px] font-medium leading-[1.35] text-[#8a5a00]"
          data-testid="library-tool-asks-when"
        >
          {asks_when}
        </span>
      </span>
      <span
        class={[
          "flex min-w-0 flex-col items-start gap-0.5 text-[11.5px] font-semibold text-[#3a382f] max-[980px]:flex-row max-[980px]:flex-wrap max-[980px]:gap-x-3",
          @used_hidden
        ]}
        data-testid="library-tool-used"
      >
        <%= cond do %>
          <% !@one_site? -> %>
            <span
              class="font-medium text-[#a8a5a0]"
              title={gettext("Pick a site to see who uses it.")}
            >
              —
            </span>
          <% @use.workflows == 0 and @use.agents == 0 -> %>
            <span class="font-medium text-[#a8a5a0]" data-testid="library-tool-unused">
              {gettext("Not used yet")}
            </span>
          <% true -> %>
            <.link
              :if={@use.workflows > 0}
              navigate={Routes.tool_path(@tool.name, "used")}
              class="inline-flex max-w-full items-center gap-[5px] text-inherit no-underline hover:text-[#17161a]"
              data-testid="library-tool-used-workflows"
            >
              <Components.glyph name="flow" size={12} class="text-[#8b87ea]" />
              <span class="truncate">{workflows_text(@use.workflows)}</span>
            </.link>
            <.link
              :if={@use.agents > 0}
              navigate={Routes.tool_path(@tool.name, "calls")}
              class="inline-flex max-w-full items-center gap-[5px] text-inherit no-underline hover:text-[#17161a]"
              title={
                gettext("Agents that called it through the MCP hub in the last {$days} days.",
                  days: Use.agent_days()
                )
              }
              data-testid="library-tool-used-agents"
            >
              <Components.glyph name="plug" size={12} class="text-[#8b87ea]" />
              <span class="truncate">{agents_text(@use.agents)}</span>
            </.link>
        <% end %>
      </span>
      <span
        class={[
          "text-right text-[13.5px] font-semibold tracking-[-0.02em] text-[#17161a] max-[980px]:text-left",
          Components.space_font()
        ]}
        data-testid="library-tool-calls"
      >
        {Localized.number(@use.calls)}
        <span class="hidden text-xs font-semibold text-[#6f6d68] max-[980px]:inline">
          {gettext("calls today")}
        </span>
      </span>
    </div>
    """
  end

  @doc """
  Whether the Library's choice `policy` is held for `tool`: a locked tool keeps its own, and a
  choice looser than the rule that caps it (`MishkaAutomation.Hub.Rules.looser?/2`) is disabled
  with the cap named instead of being saved and ignored.
  """
  @spec held?(map(), atom()) :: boolean()
  def held?(tool, policy),
    do: (tool.locked? and tool.policy != policy) or Rules.looser?(policy, Map.get(tool, :cap))

  @doc """
  What `tool` does in the end: its Library choice, or the rule that caps it when the rule is
  stricter (`:ask`, `:person` or `:never`).
  """
  @spec effective(map()) :: atom()
  def effective(%{cap: %{cap: cap} = rule, policy: policy}),
    do: if(Rules.looser?(policy, rule), do: cap, else: policy)

  def effective(tool), do: tool.policy

  # What stands beside the row's choice (`AloneWhen.beside/2`). A rule or the Library's own choice
  # that asks leaves nothing alone.
  defp beside(tool) do
    default? = not tool.chosen? and not match?(%{cap: cap} when cap != :alone, tool.cap)
    source = if default?, do: :default, else: :policy
    AloneWhen.beside(tool, %{cap: effective(tool), source: source})
  end

  @doc """
  The three choices of a tool's row, one control: each with whether it is what the tool does
  (`on?`, a person's tool on the middle one, named "A person"), held by a lock or a rule
  (`held?`), the Library's own choice a rule holds over (`was?`, struck), the lock of what keeps
  it (`lock?`), its colour (`tone`) and why, for its title and aria-label, or nil.
  """
  @spec choices(map()) :: [map()]
  def choices(tool) do
    effective = effective(tool)
    slot = if effective == :person, do: :ask, else: effective
    decided? = tool.locked? or match?(%{cap: %{cap: ^effective}}, tool)

    for policy <- [:alone, :ask, :never],
        do: choice(tool, policy, policy == slot, decided?, effective == :person)
  end

  defp choice(tool, policy, on?, decided?, person?) do
    was? = not on? and policy == tool.policy

    %{
      policy: policy,
      on?: on?,
      held?: held?(tool, policy),
      was?: was?,
      lock?: on? and decided?,
      tone: if(on? and person?, do: :never, else: policy),
      label: if(on? and person?, do: gettext("A person"), else: Tools.default_label(policy)),
      why: why(tool, policy, on? and decided?, was?)
    }
  end

  defp why(tool, policy, lock?, was?) do
    cond do
      tool.locked? and (lock? or held?(tool, policy)) ->
        gettext(~s(A tool that deletes stays with a person: it is locked to "{$policy}".),
          policy: Tools.default_label(tool.policy)
        )

      was? ->
        gettext(~s(The Library's choice, "{$policy}". {$held}),
          policy: Tools.default_label(policy),
          held: kept_text(tool.cap)
        )

      lock? or held?(tool, policy) ->
        kept_text(tool.cap)

      true ->
        nil
    end
  end

  defp kept_text(cap),
    do:
      gettext(~s({$source} keeps this tool at "{$cap}".),
        source: Agent.source_text(cap.source),
        cap: Agent.cap_text(cap.cap)
      )

  @doc """
  Who uses a tool, in words, for a sentence: the workflows whose steps call it and the agents
  that called it through the MCP hub, or "nobody".
  """
  @spec used_text(map()) :: String.t()
  def used_text(%{workflows: 0, agents: 0}), do: gettext("nobody")
  def used_text(%{workflows: workflows, agents: 0}), do: workflows_text(workflows)
  def used_text(%{workflows: 0, agents: agents}), do: agents_text(agents)

  def used_text(%{workflows: workflows, agents: agents}),
    do:
      gettext("{$workflows} and {$agents}",
        workflows: workflows_text(workflows),
        agents: agents_text(agents)
      )

  defp workflows_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  defp agents_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 agent}}\n* {{{$count} agents}}",
        count: count
      )

  ## Skills

  @doc """
  The skills of the site and the global ones, then the plugins' (`MishkaAutomation.Skills.library/2`),
  seven at first with New skill, twenty a page on Show all, in a category or with words: each card's
  files and tokens (what it adds to each call, all of its files on hover) are its live version's,
  its steps those that used it and its share the runs of theirs that loaded it. A skill with only a
  draft, or one that is off, says so. On All sites every site's are there, each with its site's
  name. A card opens the skill's page; New skill is only for who may write one (`writer?`).

  The chips are the site's categories in their order (`MishkaAutomation.Skills.Categories.chips/2`):
  the first six and the picked one, the rest behind "N more categories" (`more_cats?`). Who may write
  a skill has Manage categories beside them (`MishkaAutomationWeb.Library.CategoryWindow`).
  """
  attr(:skills, :map, required: true)
  attr(:writer?, :boolean, default: true)
  attr(:cat, :string, default: "all")
  attr(:more_cats?, :boolean, default: false)
  attr(:all?, :boolean, default: false)
  attr(:page, :integer, default: 1)
  attr(:q, :string, default: nil)

  attr(:sites?, :boolean,
    default: false,
    doc: "the reader is on All sites: a card names its site"
  )

  def skills(assigns) do
    %{skills: skills, q: q} = assigns

    cat =
      if Enum.any?(skills.categories, &(&1.value == assigns.cat)), do: assigns.cat, else: "all"

    chips = Categories.chips(skills.categories, cat)
    shown = if assigns.more_cats?, do: chips, else: first_chips(chips, cat)
    paged? = assigns.all? or cat != "all" or not is_nil(q)

    assigns =
      assign(assigns,
        cat: cat,
        more_chips: length(chips) - length(shown),
        none: no_skills(skills.all, q),
        pages: if(paged?, do: ceil(skills.found / MishkaAutomation.Skills.Page.per()), else: 1),
        more?: skills.all > 7 and cat == "all" and is_nil(q),
        options: [
          %{value: "all", label: gettext("All"), count: skills.all}
          | for(chip <- shown, do: %{value: chip.value, label: chip.name, count: chip.count})
        ]
      )

    ~H"""
    <section
      id="skills"
      class={[card(), "scroll-mt-20 p-5"]}
      data-testid="library-skills"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>{gettext("Skills")}</h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext(
              "A skill is a folder with a SKILL.md: instructions that go with every call of the steps that name it. Its other files are sent only when the model asks for one. Press one to open it."
            )}
          </div>
        </div>
        <div class="flex max-w-full flex-wrap items-center gap-2">
          <Components.segmented
            options={@options}
            value={@cat}
            event="cat"
            param="cat"
            label={gettext("Category")}
            testid="library-cat"
            wrap={@more_cats?}
          />
          <button
            :if={@more_chips > 0 or @more_cats?}
            type="button"
            phx-click="more_cats"
            aria-expanded={to_string(@more_cats?)}
            class={b2()}
            data-testid="library-cat-more"
          >
            {if @more_cats?,
              do: gettext("Fewer categories"),
              else:
                gettext(
                  ".input {$count :number}\n.match $count\none {{1 more category}}\n* {{{$count} more categories}}",
                  count: @more_chips
                )}
          </button>
          <button
            :if={@writer?}
            type="button"
            phx-click="category_manage"
            class={b2()}
            data-testid="library-categories"
          >
            {gettext("Manage categories")}
          </button>
        </div>
      </div>
      <div class="mt-3.5 grid grid-cols-[repeat(auto-fill,minmax(230px,1fr))] gap-3">
        <.link
          :for={skill <- @skills.cards}
          navigate={Routes.skill_path(skill.id, nil, if(@sites?, do: skill.site_id))}
          class={[
            "mk-card block rounded-[14px] border bg-white p-3.5 text-left text-inherit no-underline",
            if(skill.draft?, do: "border-[#c3c1f0]", else: "border-[#ecebe6]")
          ]}
          data-testid="library-skill"
          data-skill={skill.id}
        >
          <div class="flex items-center gap-[9px]">
            <span class={[
              "flex h-8 w-8 flex-none items-center justify-center rounded-[9px]",
              tile(skill.tone)
            ]}>
              <Components.glyph name="book" size={15} />
            </span>
            <div class="min-w-0">
              <div class="truncate text-[12.5px] font-bold text-[#17161a]">{skill.title}</div>
              <div class={["truncate text-[10px] text-[#6f6d68]", Components.mono_font()]}>
                {skill.id}
              </div>
              <Components.site_label
                :if={@sites? and skill.site}
                name={skill.site}
                class="max-w-full truncate"
                testid="library-skill-site"
              />
            </div>
          </div>
          <div class="mt-[9px] flex items-center justify-between gap-1.5">
            <span class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Applies when")}</span>
            <span
              class="text-[10.5px] font-medium text-[#6f6d68]"
              title={gettext("{$n} tokens with all of its files", n: Localized.number(skill.tokens))}
              data-testid="library-skill-size"
            >
              {gettext(".input {$count :number}\n.match $count\none {{1 file}}\n* {{{$count} files}}",
                count: skill.files
              )} · {gettext("adds {$n} tokens to a call",
                n: Localized.number(skill.call_tokens)
              )}
            </span>
          </div>
          <div
            class="mt-[3px] min-h-[54px] text-xs font-medium leading-normal text-[#3a382f] [overflow-wrap:anywhere]"
            data-testid="library-skill-when"
          >
            {skill.when}
          </div>
          <div class="mt-[9px] flex items-center gap-2">
            <span class="h-1.5 flex-auto rounded-[3px] bg-[#f0efea]">
              <span class="block h-1.5 rounded-[3px] bg-[#8b87ea]" style={"width: #{skill.pct || 0}%"}></span>
            </span>
            <span class={[
              "whitespace-nowrap text-[10.5px] text-[#5c5a54]",
              Components.mono_font()
            ]}>
              {loaded_text(skill)}
            </span>
          </div>
          <div class="mt-2.5 flex flex-wrap gap-[5px] border-t border-[#f0efea] pt-2.5">
            <span :if={skill.off?} class={chip()} data-testid="library-skill-off">
              {gettext("turned off")}
            </span>
            <span :if={skill.draft?} class={chip()} data-testid="library-skill-draft">
              {gettext("a draft, not used yet")}
            </span>
            <span class={chip()} data-testid="library-skill-steps">{gettext(
              ".input {$count :number}\n.match $count\none {{1 step}}\n* {{{$count} steps}}",
              count: skill.steps
            )}</span>
            <span class={chip()}>
              {if skill.bots == 0,
                do: gettext("no bot"),
                else:
                  gettext(
                    ".input {$count :number}\n.match $count\none {{1 bot}}\n* {{{$count} bots}}",
                    count: skill.bots
                  )}
            </span>
          </div>
        </.link>
        <button
          :if={is_nil(@q) and @writer?}
          type="button"
          phx-click="new_skill"
          class="mk-card flex min-h-[190px] cursor-pointer flex-col items-center justify-center gap-2 rounded-[14px] border border-dashed border-[#c3c1f0] bg-[#faf9ff] p-3.5 text-center text-[#1b1a18]"
          data-testid="library-new-skill-card"
        >
          <span class="flex h-[38px] w-[38px] flex-none items-center justify-center rounded-full bg-[#eeedfb] text-[#4f4bcc]">
            <Components.glyph name="plus" size={18} stroke="2" />
          </span>
          <span class="text-[13px] font-bold text-[#17161a]">{gettext("New skill")}</span>
          <span class="max-w-[200px] text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("Write its rules here. Its description says when it applies.")}
          </span>
        </button>
      </div>
      <div
        :if={@skills.cards == []}
        class="flex flex-col items-center gap-1.5 px-5 py-[30px] text-center"
        data-testid="library-skills-empty"
      >
        <div class="text-sm font-bold text-[#17161a]">{@none.title}</div>
        <div class={muted()}>{@none.text}</div>
        <button
          :if={@none.back?}
          type="button"
          phx-click="clear_skills"
          class={[b2(), "mt-1.5"]}
        >
          {gettext("Show all skills")}
        </button>
      </div>
      <div :if={@more?} class="mt-3.5 text-center">
        <button type="button" phx-click="all_skills" class={b2()} data-testid="library-skills-more">
          {if @all?,
            do: gettext("Show fewer"),
            else: gettext("Show all {$count} skills", count: @skills.all)}
        </button>
      </div>
      <div :if={@pages > 1} class="mt-3.5 flex justify-end">
        <Components.pager
          page={@page}
          pages={@pages}
          event="skills_page"
          testid="library-skill-pages"
        />
      </div>
    </section>
    """
  end

  defp loaded_text(%{pct: nil}), do: gettext("no run reached it yet")

  defp loaded_text(%{pct: pct, where: where}),
    do: gettext("in {$pct}% of {$where}", pct: pct, where: where)

  # What stands where the skills would: a site with none yet, a category with none, a search that
  # finds none. Only the last two have something to go back to.
  defp no_skills(0, nil),
    do: %{
      title: gettext("No skills yet"),
      text: gettext("Write the first one, and any AI step of the site can load it."),
      back?: false
    }

  defp no_skills(_every, nil),
    do: %{
      title: gettext("No skill in this category"),
      text: gettext("A skill's category is picked when it is written."),
      back?: true
    }

  defp no_skills(_every, q),
    do: %{
      title: gettext("No skill matches"),
      text: gettext("Nothing fits \"{$q}\" in this category.", q: q),
      back?: true
    }

  # The first six, and the picked one wherever it stands.
  defp first_chips(chips, cat) do
    chips
    |> Enum.with_index()
    |> Enum.filter(fn {chip, at} -> at < @first_chips or chip.value == cat end)
    |> Enum.map(&elem(&1, 0))
  end
end
