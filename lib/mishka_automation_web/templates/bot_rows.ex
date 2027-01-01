# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BotRows do
  @moduledoc """
  The rows of "All bots" (#38, design board Bots), the template of `MishkaAutomation.Bot`'s table
  (`MishkaAutomation.Resources.Fragments.BotAdmin`): one row a bot with its job, its level, its state, what
  it holds now, its wakes of today and what it spent this month. A press opens its page.

  The page draws the search and the states, and answers `clear`, `retry` and `new_bot`. Below 980px a
  row is a card (`MishkaAutomationWeb.Components.card_mode/1`).

  ## Test ids

  `bots-row` (with `data-bot`, `data-state`), `bots-loading`, `bots-error`, `bots-retry`, `bots-empty`,
  `bots-clear`, `bots-first`, `bots-more`; in a row the `data-role`s `name`, `holds`, `wakes`, `spend`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Bots.Words
  alias MishkaAutomationWeb.{Components, PageFilters, Routes}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[minmax(0,2.4fr)_minmax(0,1fr)_64px_minmax(0,1fr)_84px_84px_76px] items-center gap-3"

  @impl true
  def name, do: :bot_rows

  @impl true
  def label, do: gettext("Bots")

  @impl true
  def icon, do: "hero-cpu-chip"

  @impl true
  def description, do: gettext("One row a bot, with what it does now")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:shown, counts.shown)
      |> assign(:more?, counts.more?)
      |> assign(:q, Helpers.filter_value(state, :q))
      |> assign(:picked, Helpers.filter_value(state, :state))
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

    ~H"""
    <div id={@static.id}>
      <PageFilters.site
        table={%{state: @state, static: @static, myself: @myself}}
        class={["mx-5 mb-3", PageFilters.beside()]}
        testid="bots-site-filter"
      />
      <div class={Components.card_mode(:frame)}>
        <div class={[
          @grid,
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Bot")}</span>
          <span>{gettext("Team")}</span>
          <span>{gettext("Level")}</span>
          <span>{gettext("State")}</span>
          <span>{gettext("Holds now")}</span>
          <span class="text-end">{gettext("Wakes today")}</span>
          <span class="text-end">{gettext("Spend")}</span>
        </div>
        <Components.list_state
          :if={@loading? and @shown == 0}
          status={:loading}
          testid="bots-loading"
        />
        <div id={"#{@static.id}-rows"} phx-update="stream" class={[@loading? && "opacity-60"]}>
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
          />
        </div>
        <Components.list_state
          :if={@failed?}
          status={:error}
          title={gettext("The bots could not be read")}
          text={gettext("Nothing was changed. Try again in a moment.")}
          testid="bots-error"
        >
          <:action>
            <Components.action_button phx-click="retry" data-testid="bots-retry">
              {gettext("Try again")}
            </Components.action_button>
          </:action>
        </Components.list_state>
        <.empty
          :if={!@loading? and !@failed? and @shown == 0}
          q={@q}
          picked={Helpers.filter_value(@state, :site) || @picked}
        />
      </div>
      <div :if={@more?} class="flex justify-center py-3" data-testid="bots-more">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show 20 more")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  attr(:q, :any, required: true)
  attr(:picked, :any, required: true)

  defp empty(%{q: q, picked: picked} = assigns)
       when q in [nil, ""] and picked in [nil, "", "all"] do
    ~H"""
    <Components.list_state
      status={:empty}
      title={gettext("No bot yet")}
      text={
        gettext(
          "Make the first one: give it one narrow job, let it search your notes, and ask it something."
        )
      }
      testid="bots-first"
    />
    """
  end

  defp empty(assigns) do
    ~H"""
    <Components.list_state
      status={:empty}
      title={gettext("No bot matches")}
      text={
        (@q in [nil, ""] && gettext("No bot is in this state right now.")) ||
          gettext("No bot fits \"{$q}\". Try its name or a word of its job.", q: @q)
      }
      testid="bots-empty"
    >
      <:action>
        <Components.action_button phx-click="clear" data-testid="bots-clear">
          {gettext("Show all bots")}
        </Components.action_button>
      </:action>
    </Components.list_state>
    """
  end

  @impl true
  def render_item(assigns) do
    bot = assigns.record

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:numbers, bot.numbers)
      |> assign(:entry, Words.state(bot.state))
      |> assign(:new?, TableTemplate.just_arrived?(bot))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(bot, assigns.state))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.bot_path(@record.id)}
      class={[
        @grid,
        "mk-row border-b border-[#f0efea] bg-white px-5 py-[11px] text-[#1b1a18] no-underline",
        Components.card_mode(:row),
        @new? && "mk-new"
      ]}
      data-testid="bots-row"
      data-bot={@record.id}
      data-state={@record.state}
    >
      <span class={["flex min-w-0 items-center gap-2.5", Components.card_mode(:wide)]}>
        <span class="flex h-8 w-8 flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#4f4bcc]">
          <Components.glyph name="bot" size={16} />
        </span>
        <span class="min-w-0">
          <span class="block text-[13px] font-bold text-[#17161a]" data-role="name">
            {@record.name}
          </span>
          <span class="block truncate text-[11.5px] font-medium text-[#6f6d68] max-[980px]:whitespace-normal">
            <Components.site_label :if={@site} name={@site} class="me-1" />
            {@record.job}
          </span>
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Team")}</Components.card_label>
        <Components.chip>{gettext("On its own")}</Components.chip>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Level")}</Components.card_label>
        <Components.level_pill level={@record.level} />
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("State")}</Components.card_label>
        <Components.pill entry={@entry} />
      </span>
      <span
        class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}
        data-role="holds"
      >
        <Components.card_label>{gettext("Holds now")}</Components.card_label>
        {Words.holds(@numbers.holds)}
      </span>
      <span
        class={[
          "text-end text-[13px] font-semibold max-[980px]:text-start",
          Components.space_font(),
          Components.card_mode(:cell)
        ]}
        data-role="wakes"
      >
        <Components.card_label>{gettext("Wakes today")}</Components.card_label>
        {Localized.number(@numbers.woke_today)}
      </span>
      <span
        class={[
          "text-end text-[11.5px] text-[#5c5a54] max-[980px]:text-start",
          Components.mono_font(),
          Components.card_mode(:cell)
        ]}
        title={gettext("What its wakes cost this month")}
        data-role="spend"
      >
        <Components.card_label>{gettext("Spend")}</Components.card_label>
        {Words.cost(@numbers.spent)}
      </span>
    </.link>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="bots-loading" />
    """
  end
end
