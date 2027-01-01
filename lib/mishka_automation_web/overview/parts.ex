# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Overview.Parts do
  @moduledoc """
  The blocks of the Overview (#27, board 2), drawn as the design draws them: the dark band of
  numbers, the floor, the pulse, the cards waiting for the reader, the lanes that need them first,
  the trust ladder, the fuel of the month and the bots on duty. Each number is a link to the page
  it comes from, filtered as it counts (`MishkaAutomationWeb.Routes`). The page reads what they
  show (`MishkaAutomationWeb.Overview.Page`).

  Below 640px the page is the design's phone screen: four numbers in the band, the cards waiting
  and the lanes as cards.

  A block whose read failed is `failed/1`: what could not be read, and "Try again", which reads
  only that block again (`"retry"` with its `panel`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page, as: BotsPage
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Bots.Duty
  alias MishkaAutomationWeb.Bots.Parts, as: BotParts
  alias MishkaAutomationWeb.Bots.Words, as: BotWords
  alias MishkaAutomationWeb.{Components, Design, Helpers, Needs, Routes}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Templates.WorkflowChrome, as: Chrome
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @square %{
    healthy: "bg-[#cfe9db]",
    running: "bg-[#6d69e6]",
    waiting: "bg-[#e0a23a]",
    failing: "bg-[#c8546d]",
    paused: "bg-[#a8a5a0]",
    draft: "bg-[#e4e2dc]"
  }
  @chip_dot %{
    all: "bg-[#17161a]",
    healthy: "bg-[#8fcfab]",
    running: "bg-[#6d69e6]",
    waiting: "bg-[#e0a23a]",
    failing: "bg-[#c8546d]",
    paused: "bg-[#a8a5a0]",
    draft: "bg-[#d6d3cb]"
  }
  @share %{
    healthy: "bg-[#8fcfab]",
    running: "bg-[#6d69e6]",
    waiting: "bg-[#e0a23a]",
    failing: "bg-[#c8546d]",
    paused: "bg-[#a8a5a0]",
    draft: "bg-[#d6d3cb]"
  }
  @lane_dot %{
    failing: "bg-[#c8546d]",
    waiting: "bg-[#e0a23a]",
    running: "bg-[#6d69e6]",
    healthy: "bg-[#1f9d6b]",
    paused: "bg-[#a8a5a0]",
    draft: "bg-[#d6d3cb]"
  }
  @lane_now %{
    failing: "text-[#a23a52]",
    waiting: "text-[#8a5a00]",
    running: "text-[#4f4bcc]",
    healthy: "text-[#177a53]"
  }
  @lanes_grid "grid-cols-[minmax(0,2.2fr)_92px_minmax(0,1.5fr)_168px_74px_74px]"

  @doc "A number with its thousands comma: 1,040."
  @spec number(integer() | nil) :: String.t()
  def number(nil), do: "0"

  def number(value), do: Localized.number(value)

  @doc ~s(A share as the design says it: "98.9%", "100%", or "n/a" with none.)
  @spec share(float() | nil) :: String.t()
  def share(nil), do: gettext("n/a")

  def share(value), do: WorkflowParts.percent(value)

  ## A block that could not be read

  @doc """
  The short error of one block whose read failed: what could not be read, that the rest of the
  page is still correct, and "Try again", which reads that block again (`"retry"`, `panel`).
  """
  attr(:panel, :string, required: true)
  attr(:title, :string, required: true)
  attr(:class, :any, default: nil)

  def failed(assigns) do
    ~H"""
    <section
      role="alert"
      class={[
        "mk-in box-border flex flex-col items-center justify-center gap-2 rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-5 py-4 text-center",
        @class
      ]}
      data-testid={"overview-#{@panel}-error"}
    >
      <span class="text-[12.5px] font-bold text-[#a23a52]">{@title}</span>
      <span class="text-[11.5px] font-medium text-[#5c5a54]">
        {gettext("The rest of the page is still correct.")}
      </span>
      <button
        type="button"
        phx-click="retry"
        phx-value-panel={@panel}
        class="mk-b2 inline-flex h-[30px] cursor-pointer items-center rounded-[10px] border border-[#f0d5dc] bg-white px-[13px] text-xs font-bold text-[#a23a52]"
        data-testid={"overview-#{@panel}-retry"}
      >
        {gettext("Try again")}
      </button>
    </section>
    """
  end

  ## The pages a person may open

  @doc """
  The pages of Automation a person may open (`MishkaAutomationWeb.SidebarMenu.opened/1`), for one who
  may not open Workflows: a link to each, or who can open more when there is none.
  """
  attr(:pages, :list, required: true)

  def opened(assigns) do
    assigns = assign(assigns, card: @card, title: @title)

    ~H"""
    <section class={[@card, "p-5 max-[640px]:p-3.5"]} data-testid="overview-opened">
      <h2 class={[@title, Components.space_font()]}>{gettext("What you may open")}</h2>
      <p class="mt-[3px] text-xs font-medium text-[#6f6d68]">
        {gettext(
          "Someone who manages this site's people and roles can open more of Automation to you."
        )}
      </p>
      <div :if={@pages != []} class="mt-3.5 flex flex-wrap gap-2">
        <Components.action_button
          :for={page <- @pages}
          navigate={page.path}
          class="h-10 text-[13px] max-[640px]:h-11"
          data-testid={"overview-opened-" <> page.key}
        >
          {Gettext.gettext(MishkaCmsCore.Gettext, page.label)}
        </Components.action_button>
      </div>
    </section>
    """
  end

  ## The band

  @doc """
  The dark band of six numbers, each a link to the list it counts. Below 640px it keeps the four
  of the phone design: running now, waiting for you, runs today and failed today, a tile's
  `phone_note` there in place of its note when it has one. A tile's
  `from` is a line under its note that says what its number counts.
  """
  attr(:tiles, :list, required: true)

  def band(assigns) do
    ~H"""
    <div
      class={[
        Components.dark_block_class(),
        "grid grid-cols-6 overflow-hidden rounded-[18px] max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2 max-[640px]:gap-2 max-[640px]:rounded-2xl max-[640px]:p-3.5"
      ]}
      data-testid="overview-band"
    >
      <.link
        :for={{tile, index} <- Enum.with_index(@tiles)}
        navigate={tile.navigate}
        class={[
          "mk-btn relative block min-w-0 px-5 pt-5 pb-[18px] no-underline max-[640px]:border-0 max-[640px]:p-1",
          (index == 0 && "border-l border-transparent") || "border-l border-white/[0.08]",
          index in [3] && "max-[1100px]:border-transparent max-[640px]:border-0",
          tile[:phone] == false && "max-[640px]:hidden"
        ]}
        data-testid={"overview-band-#{tile.key}"}
      >
        <span class="block text-[10px] font-bold tracking-[0.12em] text-[#a8a5a0] uppercase max-[640px]:text-[9.5px] max-[640px]:tracking-[0.1em]">
          {tile.label}
        </span>
        <span class={[
          "mt-[9px] flex min-h-[31px] flex-wrap items-center gap-x-2 gap-y-1 overflow-hidden text-[31px] leading-none font-semibold tracking-[-0.03em] text-white max-[640px]:mt-1 max-[640px]:min-h-6 max-[640px]:text-2xl",
          Components.space_font()
        ]}>
          <span class="mk-tick" id={"overview-band-#{tile.key}-#{tile.value}"} data-role="value">
            {tile.value}
          </span>
          <Components.sample_chip
            :if={tile[:sample]}
            title={tile.sample}
            testid="overview-band-sample"
          />
        </span>
        <span class={[
          "mt-[11px] flex items-center gap-1.5 text-[11px] font-semibold max-[640px]:mt-1.5 max-[640px]:text-[10.5px]",
          tile.fg
        ]}>
          <span class={["h-1.5 w-1.5 flex-none rounded-full", tile.dot, tile[:blink] && "mk-blink"]}></span>
          <span class={["min-w-0", tile[:phone_note] && "max-[640px]:hidden"]} data-role="note">
            <DecisionParts.time_left
              :if={tile[:until]}
              id={"overview-band-#{tile.key}-left"}
              until={tile.until}
              text={tile.note}
            />
            <%= if !tile[:until] do %>
              {tile.note}
            <% end %>
          </span>
          <span :if={tile[:phone_note]} class="hidden min-w-0 max-[640px]:inline">
            {tile.phone_note}
          </span>
        </span>
        <span
          :if={tile[:from]}
          class="mt-1 block text-[11px] leading-snug font-medium text-[#a8a5a0] max-[640px]:text-[10.5px]"
          data-role="from"
        >
          {tile.from}
        </span>
      </.link>
    </div>
    """
  end

  ## The floor

  @doc """
  The floor: one square for each workflow, grouped by project, level or site. A chip lights a
  state (`light/1`): the floor then draws only the squares of that state, its groups and their
  pages following it; `lit` is the state the address names. A group opens its workflows (a site,
  for a master on All sites, is picked).

  Only what the reader opened is drawn (`MishkaAutomationWeb.Overview.Page.floor_view/4`): two
  rows of groups and a "Show more groups" press adds two rows more; each group is drawn whole up
  to 25 lines of squares, and only a larger one has "Show N more". The first failing workflow,
  named with a link to the others, stays in the card right under the groups.
  """
  attr(:floor, :string, required: true)
  attr(:floors, :list, required: true)
  attr(:lit, :atom, required: true)
  attr(:counts, :map, required: true)
  attr(:total, :integer, required: true)
  attr(:groups, :list, required: true)
  attr(:hidden_groups, :integer, default: 0)
  attr(:next_groups, :integer, default: 0)
  attr(:failing, :map, default: nil)
  attr(:loading?, :boolean, default: false)

  def floor_card(assigns) do
    assigns =
      assigns
      |> assign(:card, @card)
      |> assign(:title, @title)
      |> assign(:cols, cols(assigns.floor))
      |> assign(:per_row, columns(assigns.floor))

    ~H"""
    <section
      id="overview-floor"
      class={[@card, "flex flex-col p-5 max-[640px]:hidden"]}
      data-lit={@lit}
      data-testid="overview-floor"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="flex items-center gap-[11px]">
          <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#5b57d6]">
            <Components.glyph name="grid" size={17} />
          </span>
          <div>
            <h2 class={[@title, Components.space_font()]}>{gettext("The floor")}</h2>
            <div class="text-xs font-medium text-[#6f6d68]">
              {gettext(
                "One square for each workflow, in the state of its newest run: a workflow with runs going may wait or fail. Press a state to light only those, press a group to open it."
              )}
            </div>
          </div>
        </div>
        <Components.segmented
          options={@floors}
          value={@floor}
          event="floor"
          param="floor"
          label={gettext("Group the floor")}
          testid="overview-floor-by"
        />
      </div>

      <div class="mt-3.5 flex flex-wrap gap-1.5" data-testid="overview-floor-states">
        <button
          :for={chip <- chips(!@loading? && @counts, @total)}
          type="button"
          phx-click={light(chip.key)}
          aria-pressed={to_string(@lit == chip.key)}
          data-chip={chip.key}
          data-testid={"overview-floor-state-#{chip.key}"}
          class="inline-flex h-[30px] cursor-pointer items-center gap-[7px] rounded-[9px] border border-[#ecebe6] bg-white px-[11px] text-[11.5px] font-bold text-[#3a382f] transition-[background] duration-150 aria-pressed:border-[#17161a] aria-pressed:bg-[#17161a] aria-pressed:text-white"
        >
          <span class={["h-2 w-2 rounded-[2px]", chip.dot]}></span>
          {chip.label}
          <Components.count_loading :if={is_nil(chip.count)} />
          <span
            :if={chip.count}
            class={[Components.mono_font(), "text-[10.5px] font-medium opacity-75"]}
            data-role="count"
          >
            {number(chip.count)}
          </span>
        </button>
      </div>

      <div class="mt-3 flex h-2 gap-0.5 overflow-hidden rounded-[4px]" data-testid="overview-share">
        <span
          :for={{state, count} <- share_parts(@counts)}
          class={["min-w-[3px]", share_class(state)]}
          style={"flex: #{count} 1 0"}
          data-state={state}
        ></span>
      </div>

      <div
        :if={@loading?}
        class={["mt-4 grid items-start gap-x-4 gap-y-3.5", @cols]}
        data-testid="overview-floor-loading"
      >
        <div :for={{w, h} <- skeleton(@floor)}>
          <div class="mk-skel mb-[9px] h-3 rounded-[7px]" style={"width: #{w}"}></div>
          <div class="mk-skel rounded-[7px]" style={"height: #{h}"}></div>
        </div>
      </div>

      <div
        :if={!@loading? and @groups != []}
        class="mt-4"
        data-testid="overview-floor-scroll"
      >
        <div class={["grid items-start gap-x-4 gap-y-3.5", @cols]} data-testid="overview-floor-groups">
          <.floor_group
            :for={group <- @groups}
            group={group}
            floor={@floor}
            per_row={@per_row}
          />
        </div>

        <div :if={@hidden_groups > 0} class="mt-3.5 flex justify-center">
          <button
            type="button"
            phx-click="more_groups"
            class="inline-flex h-[30px] cursor-pointer items-center gap-1.5 rounded-[9px] border border-[#ecebe6] bg-white px-3 text-xs font-bold text-[#3a382f]"
            data-testid="overview-floor-more-groups"
          >
            {gettext(
              ".input {$count :number}\n.match $count\none {{Show 1 more group}}\n* {{Show {$count} more groups}}",
              count: number(@next_groups),
              count: @next_groups
            )}
            <span
              :if={@hidden_groups > @next_groups}
              class={[Components.mono_font(), "text-[10.5px] font-medium text-[#6f6d68]"]}
            >
              {gettext(
                ".input {$count :number}\n.match $count\none {{of 1 hidden group}}\n* {{of {$count} hidden groups}}",
                count: number(@hidden_groups),
                count: @hidden_groups
              )}
            </span>
          </button>
        </div>
      </div>

      <div
        :if={!@loading? and @groups == [] and @total == 0}
        class="mt-4 rounded-xl border border-dashed border-[#e4e2dc] px-4 py-6 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="overview-floor-empty"
      >
        {gettext("No workflow yet. Each one you make gets its square here.")}
      </div>

      <div
        :if={!@loading? and @groups == [] and @total > 0}
        class="mt-4 rounded-xl border border-dashed border-[#e4e2dc] px-4 py-6 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="overview-floor-none"
      >
        {gettext("No workflow is in this state.")}
      </div>

      <div class="min-h-4 flex-[1_1_16px]"></div>

      <.link
        :if={@failing}
        navigate={Routes.workflow_path(@failing.id)}
        class="mk-card flex flex-wrap items-center gap-3 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-[11px] text-[#1b1a18] no-underline"
        data-testid="overview-failing"
      >
        <span class="h-2.5 w-2.5 flex-none rounded-[2px] bg-[#c8546d] shadow-[0_0_0_3px_rgba(200,84,109,0.2)]"></span>
        <span class="min-w-0 flex-[1_1_240px]">
          <span class="block text-[13px] font-bold text-[#17161a]">
            {@failing.name} · {@failing.project}
          </span>
          <span class="block text-xs font-medium text-[#5c5a54]">{@failing.line}</span>
        </span>
        <span class="text-xs font-bold text-[#a23a52]">{gettext("Open the workflow →")}</span>
      </.link>

      <div :if={@failing && @failing.more > 0} class="mt-2 flex justify-end">
        <.link
          navigate={Routes.workflows_path(state: "failing")}
          class="text-xs font-bold text-[#a23a52] no-underline"
          data-testid="overview-failing-more"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 more is failing. See them all}}\n* {{{$count} more are failing. See them all}}",
            count: @failing.more
          )}
        </.link>
      </div>
    </section>
    """
  end

  attr(:group, :map, required: true)
  attr(:floor, :string, required: true)
  attr(:per_row, :string, required: true)

  defp floor_group(assigns) do
    ~H"""
    <div data-testid="overview-floor-cell">
      <.group_link group={@group} floor={@floor}>
        <span class="mb-[7px] flex items-baseline justify-between gap-1.5">
          <span class="min-w-0 truncate text-xs font-extrabold text-[#17161a]">
            {@group.name}
            <span class={[Components.mono_font(), "text-[10.5px] font-medium text-[#6f6d68]"]}>
              {number(@group.total)}
            </span>
          </span>
          <span class={["flex-none text-[10.5px] font-bold", flag_class(@group)]} data-role="flag">
            {flag(@group)}
          </span>
        </span>
        <span class={["grid gap-0.5", @per_row]}>
          <span
            :for={square <- @group.squares}
            title={square.name}
            data-role="square"
            data-state={square.state}
            class={[
              "h-[9px] rounded-[2px] transition-[background] duration-500",
              square_class(square.state),
              square.state == :running && "mk-blink"
            ]}
          ></span>
        </span>
      </.group_link>
      <button
        :if={@group.left > 0}
        type="button"
        phx-click="more_squares"
        phx-value-group={@group.key}
        class="mt-1.5 inline-flex h-6 cursor-pointer items-center gap-1.5 rounded-[7px] border border-[#ecebe6] bg-white px-2 text-[11px] font-bold text-[#3a382f]"
        data-testid="overview-floor-more"
      >
        {gettext("Show {$count} more", count: number(@group.next))}
        <span
          :if={@group.left > @group.next}
          class={[Components.mono_font(), "text-[10px] font-medium text-[#6f6d68]"]}
        >
          {gettext("{$count} left", count: number(@group.left))}
        </span>
      </button>
    </div>
    """
  end

  attr(:group, :map, required: true)
  attr(:floor, :string, required: true)
  slot(:inner_block, required: true)

  defp group_link(%{floor: "site"} = assigns) do
    ~H"""
    <button
      type="button"
      phx-click="site"
      phx-value-site={@group.key}
      class="mk-card block w-full cursor-pointer rounded-lg border-0 bg-transparent p-0 text-left text-inherit"
      data-testid="overview-floor-group"
      title={gettext("Look at this site")}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp group_link(assigns) do
    ~H"""
    <.link
      navigate={group_path(@floor, @group)}
      class="mk-card block rounded-lg text-inherit no-underline"
      data-testid="overview-floor-group"
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp group_path("level", group), do: Routes.workflows_path(level: group.key)
  defp group_path(_project, %{key: nil}), do: Routes.workflows_path()
  defp group_path(_project, group), do: Routes.workflows_path(project: group.key)

  defp cols("level"), do: "grid-cols-2 max-[1100px]:grid-cols-2"
  defp cols("site"), do: "grid-cols-1"
  defp cols(_project), do: "grid-cols-3 max-[760px]:grid-cols-2"

  @doc false
  @spec columns(String.t()) :: String.t()
  def columns("level"), do: "grid-cols-[repeat(32,minmax(0,1fr))]"
  def columns("site"), do: "grid-cols-[repeat(52,minmax(0,1fr))]"
  def columns(_project), do: "grid-cols-[repeat(20,minmax(0,1fr))]"

  defp skeleton("level"), do: [{"38%", "74px"}, {"52%", "58px"}, {"44%", "66px"}, {"36%", "50px"}]
  defp skeleton("site"), do: [{"38%", "74px"}, {"52%", "58px"}, {"44%", "66px"}]

  defp skeleton(_project),
    do: [
      {"38%", "74px"},
      {"52%", "58px"},
      {"44%", "66px"},
      {"36%", "50px"},
      {"48%", "62px"},
      {"40%", "54px"}
    ]

  @doc """
  What a state chip of the floor does: it asks the page to light `state` (`"light"`, which puts
  `state=` in the address), and the chip shows pressed at once. `:all` lights them all.
  """
  @spec light(atom()) :: JS.t()
  def light(state) do
    "light"
    |> JS.push(value: %{state: to_string(state)})
    |> JS.set_attribute({"aria-pressed", "false"}, to: "#overview-floor [data-chip]")
    |> JS.set_attribute({"aria-pressed", "true"})
  end

  defp square_class(state), do: Map.get(@square, state, "bg-[#e4e2dc]")
  defp share_class(state), do: Map.fetch!(@share, state)

  defp flag(%{failing: failing}) when failing > 0, do: gettext("{$n} failing", n: failing)
  defp flag(%{waiting: waiting}) when waiting > 0, do: gettext("{$n} waiting", n: waiting)
  defp flag(%{total: 0}), do: gettext("none")
  defp flag(_group), do: gettext("all well")

  defp flag_class(%{failing: failing}) when failing > 0, do: "text-[#a23a52]"
  defp flag_class(%{waiting: waiting}) when waiting > 0, do: "text-[#8a5a00]"
  defp flag_class(%{total: 0}), do: "text-[#6f6d68]"
  defp flag_class(_group), do: "text-[#177a53]"

  # A count is nil until the floor is read.
  defp chips(counts, total) do
    [%{key: :all, label: gettext("All"), count: if(counts, do: total), dot: @chip_dot.all}] ++
      for state <- [:healthy, :running, :waiting, :failing, :paused, :draft] do
        %{
          key: state,
          label: Design.workflow_state(state).label |> chip_label(state),
          count: if(counts, do: Map.get(counts, state, 0)),
          dot: Map.fetch!(@chip_dot, state)
        }
      end
  end

  defp chip_label(_label, :waiting), do: gettext("Waiting")
  defp chip_label(label, _state), do: label

  defp share_parts(counts) do
    for state <- [:healthy, :running, :waiting, :failing, :paused, :draft],
        Map.get(counts, state, 0) > 0,
        do: {state, Map.get(counts, state, 0)}
  end

  ## The pulse

  @doc """
  The pulse: the runs of each hour of the last 24 hours (or each six hours of the last 7 days),
  finished well, asked a person, finished with a warning or failed, the bar of now blinking, and the three numbers under
  it, each a link to the Runs list in the same span.
  """
  attr(:pulse, :string, required: true)
  attr(:bars, :list, required: true)
  attr(:runs, :map, default: nil)
  attr(:held, :any, default: nil)
  attr(:loading?, :boolean, default: false)
  attr(:failed?, :boolean, default: false)

  def pulse(assigns) do
    range = MishkaAutomationWeb.Overview.Page.pulse_range(assigns.pulse)

    assigns =
      assigns
      |> assign(:card, @card)
      |> assign(:title, @title)
      |> assign(:range, range)
      |> assign(:top, bars_top(assigns.bars))
      |> assign(:axis, axis(assigns.bars, assigns.pulse))

    ~H"""
    <section class={[@card, "p-5 max-[640px]:hidden"]} data-testid="overview-pulse">
      <div class="flex items-center justify-between gap-2.5">
        <div class="flex items-center gap-[11px]">
          <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#e9f6ef] text-[#1f9d6b]">
            <Components.glyph name="pulse" size={17} />
          </span>
          <div>
            <h2 class={[@title, Components.space_font()]}>{gettext("Pulse")}</h2>
            <div class="text-xs font-medium text-[#6f6d68]" data-testid="overview-pulse-sub">
              {pulse_sub(@pulse)}
            </div>
          </div>
        </div>
        <div class="flex items-center gap-2">
          <Components.segmented
            options={[%{value: "24h", label: gettext("24 h")}, %{value: "7d", label: gettext("7 d")}]}
            value={@pulse}
            event="pulse"
            param="pulse"
            label={gettext("The span of the pulse")}
            testid="overview-pulse-span"
          />
          <button
            type="button"
            phx-click={if @held, do: "live_release", else: "live_hold"}
            aria-pressed={to_string(is_nil(@held))}
            title={if @held, do: gettext("Resume live"), else: gettext("Pause live")}
            data-testid="overview-live"
            class={[
              "inline-flex cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[20px] border-0 px-[11px] py-1 text-[10.5px] font-bold",
              is_nil(@held) && "bg-[#edf7f1] text-[#177a53]",
              @held && "bg-[#fdf3dc] text-[#8a5a00]"
            ]}
          >
            <span class={[
              "h-1.5 w-1.5 rounded-full",
              is_nil(@held) && "mk-pulse-g bg-[#1f9d6b]",
              @held && "bg-[#e0a23a]"
            ]}></span>
            {if @held, do: gettext("Paused"), else: gettext("Live")}
          </button>
        </div>
      </div>

      <div
        :if={@loading?}
        class="mk-skel mt-4 h-28 rounded-[7px]"
        data-testid="overview-pulse-loading"
      >
      </div>

      <div
        :if={@failed? and !@loading?}
        role="alert"
        class="mk-in mt-4 box-border flex h-28 flex-col items-center justify-center gap-2 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-2.5 text-center"
        data-testid="overview-pulse-error"
      >
        <span class="text-[12.5px] font-bold text-[#a23a52]">
          {if @pulse == "7d",
            do: gettext("The last 7 days could not be read: the server took too long."),
            else: gettext("The last 24 hours could not be read: the server took too long.")}
        </span>
        <span class="text-[11.5px] font-medium text-[#5c5a54]">
          {gettext("The rest of the page is still correct.")}
        </span>
        <button
          type="button"
          phx-click="retry"
          phx-value-panel="pulse"
          class="mk-b2 inline-flex h-[30px] cursor-pointer items-center rounded-[10px] border border-[#f0d5dc] bg-white px-[13px] text-xs font-bold text-[#a23a52]"
          data-testid="overview-pulse-retry"
        >
          {gettext("Try again")}
        </button>
      </div>

      <div :if={!@loading? and !@failed?}>
        <div
          class="mt-4 flex h-28 items-end gap-1 border-b border-[#ecebe6] px-0.5"
          data-testid="overview-pulse-bars"
        >
          <span
            :for={bar <- @bars}
            title={bar_tip(bar, @pulse)}
            class="flex flex-[1_1_0] flex-col-reverse gap-px"
            data-role="bar"
            data-ok={bar.ok}
            data-asked={bar.asked}
            data-warned={bar.warned}
            data-failed={bar.failed}
          >
            <span
              class={[
                "rounded-t-[2px] transition-[height] duration-500",
                bar.now? && "bg-[#6d69e6]",
                bar.now? && is_nil(@held) && "mk-blink",
                !bar.now? && "bg-[#8fcfab]"
              ]}
              style={"height: #{height(bar.ok, @top)}px"}
            ></span>
            <span class="bg-[#e0a23a]" style={"height: #{height(bar.asked, @top)}px"}></span>
            <span class="bg-[#b9770e]" style={"height: #{height(bar.warned, @top)}px"}></span>
            <span
              class="rounded-t-[2px] bg-[#c8546d]"
              style={"height: #{height(bar.failed, @top)}px"}
            ></span>
          </span>
        </div>
        <div
          :if={@pulse != "7d"}
          class={["mt-1.5 flex justify-between text-[10px] text-[#6f6d68]", Components.mono_font()]}
        >
          <span :for={label <- @axis}>{label}</span>
        </div>
        <%!-- The bars' columns, so a day's name stands under the day's own bars. --%>
        <div
          :if={@pulse == "7d"}
          class={["mt-1.5 grid gap-1 px-0.5 text-[10px] text-[#6f6d68]", Components.mono_font()]}
          style={"grid-template-columns: repeat(#{length(@bars)}, minmax(0, 1fr))"}
          data-testid="overview-pulse-days"
        >
          <span
            :for={{label, bars} <- @axis}
            class={[
              "flex justify-center whitespace-nowrap",
              label == gettext("today") && "justify-end!"
            ]}
            style={"grid-column: span #{bars}"}
          >
            {label}
          </span>
        </div>
      </div>

      <div class="mt-3.5 grid grid-cols-3 gap-2" data-testid="overview-pulse-tiles">
        <.link
          navigate={Routes.runs_path(state: "finished", range: @range)}
          class="mk-card block rounded-xl bg-[#edf7f1] px-3 py-2.5 no-underline"
          data-testid="overview-pulse-well"
        >
          <span class="block text-[10.5px] font-bold text-[#177a53]">
            {gettext("Finished well")}
            <span class="font-medium opacity-80" data-role="window">{window(@pulse)}</span>
          </span>
          <span
            class={[
              "mt-[3px] block text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
            data-role="value"
          >
            {@runs && share(@runs.well_share)}
          </span>
        </.link>
        <.link
          navigate={Routes.runs_path(state: "asked", range: @range)}
          class="mk-card block rounded-xl bg-[#fbf1df] px-3 py-2.5 no-underline"
          data-testid="overview-pulse-asked"
        >
          <span class="block text-[10.5px] font-bold text-[#8a5a00]">
            {gettext("Asked a person")}
            <span class="font-medium opacity-80" data-role="window">{window(@pulse)}</span>
          </span>
          <span
            class={[
              "mt-[3px] block text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
            data-role="value"
          >
            {@runs && number(@runs.asked)}
          </span>
        </.link>
        <.link
          navigate={Routes.runs_path(state: "failed", range: @range)}
          class="mk-card block rounded-xl bg-[#fbeef1] px-3 py-2.5 no-underline"
          data-testid="overview-pulse-failed"
        >
          <span class="block text-[10.5px] font-bold text-[#a23a52]">
            {gettext("Failed")}
            <span class="font-medium opacity-80" data-role="window">{window(@pulse)}</span>
          </span>
          <span
            class={[
              "mt-[3px] block text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
            data-role="value"
          >
            {@runs && number(@runs.failed)}
          </span>
        </.link>
      </div>
    </section>
    """
  end

  defp window("7d"), do: gettext("· 7 days")
  defp window(_day), do: gettext("· 24 h")

  defp pulse_sub("7d"), do: gettext("Runs each 6 hours, last 7 days")
  defp pulse_sub(_day), do: gettext("Runs each hour, last 24 hours")

  defp bars_top(bars),
    do: bars |> Enum.map(&(&1.ok + &1.asked + &1.warned + &1.failed)) |> Enum.max(fn -> 0 end)

  # A bar's part in px, the tallest bar 100px high; a part that holds a run is at least 2px.
  defp height(0, _top), do: 0
  defp height(_count, 0), do: 0
  defp height(count, top), do: max(2, round(count / top * 100))

  defp axis([], _pulse), do: []

  # Each day of the bars with how many are its own. The oldest day may hold one bar, too narrow
  # for a name.
  defp axis(bars, "7d") do
    {earlier, [today]} =
      bars |> Enum.chunk_by(&DateTime.to_date(&1.at)) |> Enum.split(-1)

    days =
      for [first | _rest] = day <- earlier,
          do: {(match?([_one], day) && "") || weekday(first.at), length(day)}

    days ++ [{gettext("today"), length(today)}]
  end

  defp axis(bars, _day) do
    hours = for index <- [0, 6, 12, 18], bar = Enum.at(bars, index), do: clock(bar.at)
    hours ++ [gettext("now")]
  end

  defp bar_tip(bar, pulse) do
    at =
      case {bar.now?, pulse} do
        {true, "7d"} -> gettext("These 6 hours, so far")
        {true, _day} -> gettext("This hour, so far")
        {false, "7d"} -> weekday(bar.at) <> " " <> clock(bar.at)
        {false, _day} -> clock(bar.at)
      end

    gettext(
      "{$at}: {$ok} finished well, {$asked} asked a person, {$warned} finished with a warning, {$failed} failed",
      at: at,
      ok: bar.ok,
      asked: bar.asked,
      warned: bar.warned,
      failed: bar.failed
    )
  end

  defp clock(at), do: Calendar.strftime(at, "%H:00")

  # `at` is already on the site's clock, and a date is not moved again.
  defp weekday(at), do: at |> DateTime.to_date() |> Localized.date(:E)

  ## The cards waiting

  @doc """
  The cards waiting for the reader: the first three of their deck on Decisions with the time each
  has left, "Open the deck", or "Nothing waits for you".
  """
  attr(:waiting, :map, required: true)

  def waiting(assigns) do
    assigns = assign(assigns, :title, @title)

    ~H"""
    <section
      class="rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[640px]:p-3.5"
      data-testid="overview-waiting"
    >
      <div class="flex items-center justify-between gap-2.5">
        <div class="flex items-center gap-[11px]">
          <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#fbf0e3] text-[#8a5a00] max-[640px]:hidden">
            <Components.glyph name="user" size={17} />
          </span>
          <div>
            <h2 class={[@title, Components.space_font(), "max-[640px]:text-[15px]"]}>
              {gettext("Waiting for you")}
            </h2>
            <div
              class="text-xs font-medium text-[#6f6d68] max-[640px]:hidden"
              data-testid="overview-waiting-sub"
            >
              {waiting_sub(@waiting.count)}
            </div>
          </div>
        </div>
        <.link
          navigate={Routes.decisions_path()}
          class="inline-flex items-center text-xs font-extrabold whitespace-nowrap text-[#4f4bcc] no-underline max-[640px]:min-h-11 max-[640px]:min-w-11 max-[640px]:justify-end"
          data-testid="overview-waiting-deck"
        >
          <span class="max-[640px]:hidden">{gettext("Open the deck")}</span>
          <span class="hidden max-[640px]:inline">{gettext("Open")}</span>
        </.link>
      </div>

      <div class="mt-3.5 flex flex-col gap-2 max-[640px]:mt-2.5 max-[640px]:gap-[7px]">
        <.link
          :for={{card, index} <- Enum.with_index(@waiting.cards)}
          navigate={Routes.decisions_path(card.id)}
          class={[
            "mk-card mk-in flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-white px-3 py-2.5 text-[#1b1a18] no-underline max-[640px]:gap-2.5 max-[640px]:px-[11px]",
            index == 2 && "max-[640px]:hidden"
          ]}
          data-testid="overview-waiting-card"
        >
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{card.title}</span>
            <span
              :if={card.from != ""}
              class="block text-[11.5px] font-medium text-[#5c5a54] max-[640px]:hidden"
            >
              {card.from}
            </span>
          </span>
          <DecisionParts.time_left
            :if={card.until}
            id={"overview-left-" <> card.id}
            until={card.until}
            warn={DecisionParts.warn()}
            class={[
              "flex-none rounded-[20px] bg-[#f2f1ec] px-[9px] py-[3px] text-[10.5px] font-semibold whitespace-nowrap text-[#3a382f] data-[warning]:bg-[#fdf3dc] data-[warning]:text-[#8a5a00] max-[640px]:px-2 max-[640px]:py-0.5 max-[640px]:text-[10px]",
              Components.mono_font()
            ]}
            data-role="left"
          />
        </.link>

        <div
          :if={@waiting.cards == []}
          class="flex flex-col items-center gap-1.5 px-3 py-[22px] text-center"
          data-testid="overview-waiting-empty"
        >
          <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#edf7f1] text-[#177a53]">
            <Components.glyph name="check" size={17} />
          </span>
          <div class="text-[13px] font-bold text-[#17161a]">{gettext("Nothing waits for you")}</div>
          <div class="text-xs font-medium text-[#6f6d68]">
            {gettext("Every card is answered. Runs that need a person will show here.")}
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp waiting_sub(0), do: gettext("No decision is open")

  defp waiting_sub(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 decision only a person can make}}\n* {{{$count} decisions only a person can make}}",
        count: count
      )

  ## The lanes

  @doc """
  The lanes that need the reader first: the first six rows of the Workflows list, each with its
  level, its newest run and its last 20 runs, a link to the workflow. Below 640px each is a card.
  With no workflow the card says so on every width, with nothing of the table round it.
  """
  attr(:lanes, :list, required: true)
  attr(:total, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:all_sites, :boolean, default: false)

  def lanes(%{lanes: []} = assigns) do
    assigns = assign(assigns, card: @card, title: @title)

    ~H"""
    <section class={[@card, "px-5 py-[18px] max-[640px]:px-4"]} data-testid="overview-lanes">
      <h2 class={[@title, Components.space_font()]}>{gettext("Lanes that need you first")}</h2>
      <div
        class="flex flex-col items-center gap-1.5 px-3 py-[22px] text-center"
        data-testid="overview-lanes-empty"
      >
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#4f4bcc]">
          <Components.glyph name="flow" size={17} />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("No workflow yet")}</div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("Make one, or start from a template. The ones that need you show here first.")}
        </div>
      </div>
    </section>
    """
  end

  def lanes(assigns) do
    assigns =
      assigns
      |> assign(:card, @card)
      |> assign(:title, @title)
      |> assign(:grid, @lanes_grid)

    ~H"""
    <h2 class={[
      @title,
      Components.space_font(),
      "hidden text-[15px] max-[640px]:block"
    ]}>
      {gettext("Lanes that need you first")}
    </h2>
    <section
      class={[@card, "overflow-hidden max-[640px]:hidden"]}
      data-testid="overview-lanes"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3.5">
        <div>
          <h2 class={[@title, Components.space_font()]}>{gettext("Lanes that need you first")}</h2>
          <div class="text-xs font-medium text-[#6f6d68]">
            {gettext(
              "Sorted by what needs attention. Each lane shows its level, its latest run and its last 20 runs. Press one to open it."
            )}
          </div>
        </div>
        <.link
          navigate={Routes.workflows_path()}
          class="mk-b2 inline-flex h-[34px] cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"
          data-testid="overview-lanes-all"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{All {$n} workflow}}\n* {{All {$n} workflows}}",
            n: number(@total),
            count: @total
          )}
        </.link>
      </div>

      <div class="overflow-x-auto">
        <div class="min-w-[900px]">
          <div class={[
            "grid items-center gap-3.5 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
            @grid
          ]}>
            <span>{gettext("Workflow")}</span>
            <span>{gettext("Level")}</span>
            <span>{gettext("Latest run")}</span>
            <span>{gettext("Last 20 runs")}</span>
            <span class="text-right">{gettext("Finished well")}</span>
            <span class="text-right">{gettext("Cost a run")}</span>
          </div>
          <.link
            :for={workflow <- @lanes}
            navigate={Routes.workflow_path(workflow.id)}
            class={[
              "mk-row grid items-center gap-3.5 border-b border-[#f0efea] px-5 py-[13px] text-[#1b1a18] no-underline",
              @grid
            ]}
            data-testid="overview-lane"
            data-state={workflow.shown_state}
          >
            <span class="flex min-w-0 items-center gap-[11px]">
              <span class={[
                "h-2.5 w-2.5 flex-none rounded-[3px]",
                lane_dot(shown(workflow)),
                WorkflowParts.moving?(workflow) && "mk-pulse-i"
              ]}></span>
              <span class="min-w-0">
                <span class="block truncate text-[13.5px] font-bold text-[#17161a]">
                  {workflow.name}
                </span>
                <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
                  {lane_where(workflow, @all_sites)}
                </span>
              </span>
            </span>
            <span><Chrome.level level={workflow.level} bar="w-[9px]" /></span>
            <span class="min-w-0">
              <Chrome.segments segments={WorkflowParts.segments(workflow)} />
              <span class={[
                "mt-[5px] block truncate text-[11.5px] font-semibold",
                lane_now(shown(workflow))
              ]}>
                {WorkflowParts.now_line(workflow, @user)}
              </span>
            </span>
            <Chrome.history history={WorkflowParts.history(workflow)} bar="w-1.5" />
            <span class={[
              "text-right text-sm font-semibold tracking-[-0.02em]",
              Components.space_font(),
              (workflow.shown_state == :failing && "text-[#a23a52]") || "text-[#17161a]"
            ]}>
              {WorkflowParts.well(workflow)}
            </span>
            <span
              class={["text-right text-[11.5px] text-[#3a382f]", Components.mono_font()]}
              title={WorkflowParts.cost_title(workflow)}
              data-testid="overview-lane-cost"
            >
              {WorkflowParts.cost(workflow)}
            </span>
          </.link>
        </div>
      </div>

      <div class="flex flex-wrap items-center justify-between gap-2 px-5 py-3 text-xs font-medium text-[#6f6d68]">
        <span class="inline-flex items-center gap-1.5" data-testid="overview-lanes-foot">
          {gettext("Showing {$shown} of {$total}",
            shown: length(@lanes),
            total: number(@total)
          )}
        </span>
        <span>
          {gettext(
            "Squares: green finished well · amber asked a person · brown finished with a warning · rose failed · grey did not run"
          )}
        </span>
      </div>
    </section>

    <.link
      :for={workflow <- Enum.take(@lanes, 3)}
      navigate={Routes.workflow_path(workflow.id)}
      class="hidden rounded-[14px] border border-[#ecebe6] bg-white p-3 text-left text-[#1b1a18] no-underline max-[640px]:block"
      data-testid="overview-lane-card"
    >
      <span class="flex items-center gap-2">
        <span class={[
          "h-[9px] w-[9px] flex-none rounded-[3px]",
          lane_dot(shown(workflow)),
          WorkflowParts.moving?(workflow) && "mk-pulse-i"
        ]}></span>
        <span class="min-w-0 flex-auto truncate text-[13.5px] font-bold text-[#17161a]">
          {workflow.name}
        </span>
        <span class={["text-[10.5px] font-semibold text-[#3a382f]", Components.mono_font()]}>
          L{workflow.level}
        </span>
      </span>
      <span class="mt-[9px] block">
        <Chrome.segments segments={WorkflowParts.segments(workflow)} height="h-1.5" />
      </span>
      <span class={[
        "mt-1.5 block truncate text-[11.5px] font-semibold",
        lane_now(shown(workflow))
      ]}>
        {WorkflowParts.now_line(workflow, @user)}
      </span>
    </.link>
    """
  end

  defp lane_dot(state), do: Map.get(@lane_dot, state, "bg-[#d6d3cb]")

  # Something waits in it for a tool that is off: the colour of what waits, as its pill has in the list.
  defp shown(workflow) do
    case Needs.look(workflow) do
      nil -> workflow.shown_state
      _waits -> :waiting
    end
  end

  defp lane_now(state), do: Map.get(@lane_now, state, "text-[#6f6d68]")

  defp lane_where(workflow, all_sites?) do
    project = (workflow.project && workflow.project.name) || gettext("No project")
    starts = workflow |> WorkflowParts.starts() |> Helpers.lower_first()

    site =
      case all_sites? and match?(%{name: _name}, workflow.site) do
        true -> [workflow.site.name]
        false -> []
      end

    Enum.join(site ++ [project, starts], " · ")
  end

  ## The trust ladder

  @doc """
  How many workflows stand on each level, each bar a link to the Workflows list of that level, and
  a note with the requests to go up and the drops of today, a link to Autonomy levels.
  """
  attr(:levels, :map, required: true)
  attr(:trust, :map, default: nil)

  def ladder(assigns) do
    assigns =
      assigns
      |> assign(:card, @card)
      |> assign(:title, @title)
      |> assign(:top, assigns.levels |> Map.values() |> Enum.max(fn -> 0 end))

    ~H"""
    <section class={[@card, "p-5 max-[640px]:hidden"]} data-testid="overview-ladder">
      <h2 class={[@title, Components.space_font()]}>{gettext("The trust ladder")}</h2>
      <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
        {gettext("How many workflows stand on each level")}
      </div>
      <div class="mt-4 grid grid-cols-4 items-end gap-1.5">
        <.link
          :for={level <- Design.levels()}
          navigate={Routes.workflows_path(level: level)}
          class="mk-card block rounded-[10px] text-inherit no-underline"
          data-testid={"overview-ladder-#{level}"}
        >
          <span
            class={[
              "mb-1.5 block text-lg font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
            data-role="value"
          >
            {number(Map.get(@levels, level, 0))}
          </span>
          <span
            class={["flex items-end rounded-t-[10px] rounded-b-[4px] p-2", ladder_bar(level)]}
            style={"height: #{ladder_height(level)}px"}
          >
            <span class={["text-[10.5px] font-extrabold", ladder_text(level)]}>
              {Design.level(level).label}
            </span>
          </span>
          <span class="mt-1.5 block text-[10.5px] leading-[1.35] font-semibold text-[#6f6d68]">
            {Design.level(level).rule}
          </span>
        </.link>
      </div>
      <div
        :if={@trust}
        class="mt-3.5 rounded-[11px] bg-[#faf9f6] px-3 py-[9px] text-xs font-medium text-[#3a382f]"
        data-testid="overview-ladder-note"
      >
        <.link
          navigate={Routes.trust_path()}
          class="font-extrabold text-[#4f4bcc] no-underline"
          data-testid="overview-ladder-asks"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 asks to move up}}\n* {{{$count} ask to move up}}",
            count: @trust.asks
          )}
        </.link>
        {gettext(
          ".input {$count :number}\n.match $count\none {{with its run numbers.}}\n* {{with their run numbers.}}",
          count: @trust.asks
        )}
        <.link
          navigate={Routes.trust_path(tab: "history", kind: "dropped", by_itself: "today")}
          class="font-extrabold text-[#a23a52] no-underline"
          data-testid="overview-ladder-dropped"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 dropped}}\n* {{{$count} dropped}}",
            count: @trust.dropped
          )}
        </.link>
        {dropped_why(@trust)}
      </div>
    </section>
    """
  end

  # The design's steps, its 8px padding on each side included: the bars climb by level, whatever
  # the counts.
  defp ladder_height(level), do: 34 + level * 28

  defp ladder_bar(level), do: Design.level(level).dot

  defp dropped_why(%{dropped: all, by_checks: all}) when all > 0,
    do: gettext("by itself today after failed checks.")

  defp dropped_why(%{by_checks: some}) when some > 0,
    do:
      gettext(
        "by itself today: {$n} after failed checks, the others when a raise ended or runs failed in a row.",
        n: some
      )

  defp dropped_why(_trust),
    do: gettext("by itself today, when its raise ended or its runs failed in a row.")

  defp ladder_text(1), do: "text-[#5c4413]"
  defp ladder_text(_high), do: "text-white"

  ## Fuel

  @doc """
  Fuel for the month (`MishkaAutomation.Spend.Page.month/3`): what the site spent of its month
  budget, the day line with the projection, and the parts spent on models, tools and coding
  agents, three across; a part with no call says so, and a site with no budget says it has no
  limit. What Knowledge and the evals spent is a line each under them, in a month they made a call.
  """
  attr(:month, :map, required: true)
  attr(:name, :string, required: true)

  def fuel(assigns) do
    assigns =
      assigns
      |> assign(:card, @card)
      |> assign(:title, @title)
      |> assign(:parts, Enum.reject(assigns.month.parts, &(&1.kind in [:knowledge, :eval])))
      |> assign(
        :lines,
        Enum.filter(assigns.month.parts, &(&1.kind in [:knowledge, :eval] and &1.calls > 0))
      )

    ~H"""
    <section class={[@card, "p-5 max-[640px]:hidden"]} data-testid="overview-fuel">
      <h2 class={[@title, Components.space_font(), "flex flex-wrap items-center gap-2"]}>
        {gettext("Fuel for {$month}", month: @name)}
      </h2>
      <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
        {gettext("Model and tool spend. Calls stop at the limit.")}
      </div>
      <div class="mt-3.5 flex items-baseline gap-2">
        <span
          class={[
            "text-[30px] font-semibold tracking-[-0.02em] text-[#17161a]",
            Components.space_font()
          ]}
          data-testid="overview-fuel-spent"
        >
          {Words.cost(@month.spent, @month.unpriced_calls)}
        </span>
        <span class="text-[13px] font-semibold text-[#5c5a54]" data-testid="overview-fuel-cap">
          {fuel_cap(@month.cap)}
        </span>
      </div>
      <div class="relative mt-3 h-3.5 overflow-hidden rounded-[7px] bg-[#f0efea]">
        <div
          class="h-3.5 rounded-[7px] bg-[linear-gradient(90deg,#8b87ea,#4f4bcc)] transition-[width] duration-500"
          style={"width: #{@month.pct}%"}
        >
        </div>
        <div :if={@month.cap} class="absolute top-0 left-[95%] h-3.5 w-0.5 bg-[#17161a]"></div>
      </div>
      <div class={["mt-[5px] flex justify-between text-[10px] text-[#6f6d68]", Components.mono_font()]}>
        <span>{Localized.date(@month.start, :MMMd)}</span>
        <span>{gettext("today, day {$day}", day: @month.today.day)}</span>
        <span data-testid="overview-fuel-projected">
          {gettext("projected {$sum}", sum: projected(@month))}
        </span>
      </div>
      <div class="mt-3.5 grid grid-cols-3 gap-2">
        <div
          :for={part <- @parts}
          class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-[9px]"
          data-testid={"overview-fuel-#{part.kind}"}
        >
          <div class="text-[10.5px] font-bold text-[#6f6d68]">{part_label(part.kind)}</div>
          <div
            :if={part.calls > 0}
            class={[
              "mt-0.5 text-base font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
          >
            {Words.cost(part.cost, part.unpriced_calls)}
          </div>
          <div :if={part.calls == 0} class="mt-0.5 text-xs font-medium text-[#6f6d68]">
            {gettext("No calls yet")}
          </div>
        </div>
      </div>
      <div
        :for={line <- @lines}
        class="mt-2 flex items-center justify-between gap-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-1.5"
        data-testid={"overview-fuel-#{line.kind}"}
      >
        <span class="text-[10.5px] font-bold text-[#6f6d68]">{part_label(line.kind)}</span>
        <span class={["text-[12.5px] font-semibold text-[#17161a]", Components.space_font()]}>
          {Words.cost(line.cost, line.unpriced_calls)}
        </span>
      </div>
      <.link
        navigate={Routes.trust_path()}
        class="mt-3 inline-block text-xs font-extrabold whitespace-nowrap text-[#4f4bcc] no-underline"
        data-testid="overview-fuel-budgets"
      >
        {gettext("Open budgets")}
      </.link>
    </section>
    """
  end

  defp projected(month) do
    case Words.unknown?(month.spent, month.unpriced_calls) do
      true -> gettext("n/a")
      false -> SpendPage.money(month.projected, 0)
    end
  end

  defp fuel_cap(nil), do: gettext("no limit set")
  defp fuel_cap(cap), do: gettext("of {$cap}", cap: SpendPage.money(cap))

  defp part_label(:model), do: gettext("Models")
  defp part_label(:knowledge), do: gettext("Knowledge")
  defp part_label(:tool), do: gettext("Tools")
  defp part_label(:agent), do: gettext("Coding agents")
  defp part_label(:eval), do: gettext("Evals")

  ## Bots

  @doc "The bots on duty, by team (`MishkaAutomationWeb.Bots.Duty.read/1`)."
  attr(:bots, :map, required: true)

  def bots(assigns) do
    assigns =
      assigns
      |> assign(:card, @card)
      |> assign(:title, @title)

    ~H"""
    <section class={[@card, "p-5 max-[640px]:hidden"]} data-testid="overview-bots">
      <h2 class={[@title, Components.space_font()]}>{gettext("Bots on duty")}</h2>
      <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">{Duty.line(@bots)}</div>
      <div class="mt-3 flex flex-col">
        <.link
          :for={team <- @bots.teams}
          navigate={Routes.team_path(team.id)}
          class="mk-row flex items-center gap-[11px] rounded-lg border-t border-[#f0efea] px-1.5 py-[9px] text-inherit no-underline"
          data-testid="overview-bot-team"
          data-team={team.id}
        >
          <% stands = BotsPage.team_state(team) %>
          <span class={[
            "relative flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px]",
            team_class(stands)
          ]}>
            <Components.glyph name="users" size={17} />
            <span class={[
              "absolute -right-[3px] -bottom-[3px] box-border h-2.5 w-2.5 rounded-full border-2 border-white",
              (stands == :held && "bg-[#e0a23a]") || "bg-[#1f9d6b]"
            ]}></span>
          </span>
          <span class="min-w-0 flex-auto">
            <span class="block truncate text-[13px] font-bold text-[#17161a]">{team.name}</span>
            <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
              {BotWords.team(stands).label} · {BotWords.bots(team.numbers.bots)}
            </span>
          </span>
          <span class="w-[118px] flex-none">
            <BotParts.budget_bar budget={List.first(team.numbers.budgets)} />
          </span>
        </.link>
        <p :if={@bots.teams == []} class="m-0 py-2 text-xs font-medium text-[#6f6d68]">
          {gettext("No team yet. A bot on its own is on the Bots page.")}
        </p>
      </div>
      <.link
        navigate={Routes.bots_path()}
        class="mt-2 inline-block text-xs font-extrabold whitespace-nowrap text-[#4f4bcc] no-underline"
        data-testid="overview-bots-all"
      >
        {gettext("All teams")}
      </.link>
    </section>
    """
  end

  defp team_class(:on_duty), do: "bg-[#e9f6ef] text-[#177a53]"
  defp team_class(:held), do: "bg-[#fbf0e3] text-[#8a5a00]"
  defp team_class(_new), do: "bg-[#f2f1fc] text-[#4f4bcc]"
end
