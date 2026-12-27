# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BotItems do
  @moduledoc """
  One bot's mailbox and its wakes (#59, design board Bot), the template of `MishkaAutomation.BotItem`'s
  table (`MishkaAutomation.Resources.Fragments.BotItemAdmin`), by its filter `view`:

    * `mail`: one card an item, what was asked and by whom, its state, then the answer with the notes it
      came from, or why there is none;
    * `wakes`: one row a wake, when, what woke it, what it did, how it ended and what it cost, and which bot it was
      when the table is a team's;
    * `folder`: one row an item of a folder of a team's mailbox, a link that opens it beside the list.

  An answer is a model's text: it is drawn as text, never as markup. A source is a note the bot's own
  search found, so its link stays on the admin. The run of a wake opens for whoever may read runs
  (`MishkaAutomation.People.Roster.owner?/1`), and the card it waits on for whoever may read Decisions.

  ## Test ids

  `bot-item` (with `data-item`, `data-state`), `bot-item-answer`, `bot-item-source`, `bot-item-note`,
  `bot-item-run`, `bot-item-card`, `team-mail-row` (with `data-item`, `data-state`), `bot-wake` (with `data-item`), `bot-items-loading`, `bot-items-error`,
  `bot-items-empty`, `bot-items-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.Bots.{ItemActs, Parts, TeamTabs, Words}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @grid "grid grid-cols-[110px_96px_minmax(0,2fr)_150px_84px] items-center gap-3"
  @team_grid "grid grid-cols-[110px_minmax(0,1fr)_96px_minmax(0,2fr)_150px_84px] items-center gap-3"

  @impl true
  def name, do: :bot_items

  @impl true
  def label, do: gettext("Mailbox")

  @impl true
  def icon, do: "hero-inbox"

  @impl true
  def description, do: gettext("What people wrote to a bot, and what it answered")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> Parts.rows_shown()
      |> assign(:team?, team?(state))
      |> assign(:grid, grid(state))
      |> assign(:view, view(state))
      |> assign(:wakes?, view(state) == :wakes)
      |> assign(:result, Helpers.filter_value(state, :result))

    ~H"""
    <div id={@static.id}>
      <div class={@wakes? && Components.card_mode(:frame)}>
        <div
          :if={@wakes?}
          class={[
            @grid,
            "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
            Components.card_mode(:head)
          ]}
        >
          <span>{gettext("When")}</span>
          <span :if={@team?}>{gettext("Bot")}</span>
          <span>{gettext("Woke by")}</span>
          <span>{gettext("What it did")}</span>
          <span>{gettext("Result")}</span>
          <span class="text-end">{gettext("Cost")}</span>
        </div>
        <Components.list_state
          :if={@loading? and @shown == 0}
          status={:loading}
          testid="bot-items-loading"
        />
        <div
          id={"#{@static.id}-rows"}
          phx-update="stream"
          class={[
            @view == :mail && "flex flex-col gap-3 px-5 pb-4",
            @view == :folder && "flex flex-col gap-2",
            @loading? && "opacity-60"
          ]}
        >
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
          title={gettext("It could not be read")}
          text={gettext("Nothing was changed. Load the page again in a moment.")}
          testid="bot-items-error"
        />
        <Components.list_state
          :if={!@loading? and !@failed? and @shown == 0}
          status={:empty}
          title={empty_title(@view, @result)}
          text={empty_text(@view, @result)}
          testid="bot-items-empty"
        />
      </div>
      <div :if={@more?} class="flex justify-center py-3" data-testid="bot-items-more">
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

  defp view(state) do
    case Helpers.filter_value(state, :view) do
      "wakes" -> :wakes
      "folder" -> :folder
      _mail -> :mail
    end
  end

  defp team?(state), do: Helpers.filter_value(state, :team) not in [nil, ""]

  defp grid(state), do: if(team?(state), do: @team_grid, else: @grid)

  defp empty_title(:wakes, "asked"), do: gettext("It asked nobody")
  defp empty_title(:wakes, "stopped"), do: gettext("No wake was stopped")
  defp empty_title(:wakes, _all), do: gettext("It has never woken")
  defp empty_title(:folder, _result), do: gettext("Nothing here")
  defp empty_title(:mail, _result), do: gettext("Nothing in its mailbox")

  defp empty_text(:wakes, "asked"),
    do: gettext("At level 1 it asks before each wake and each tool, at level 2 it reads alone.")

  defp empty_text(:wakes, "stopped"), do: gettext("Every wake here ended with an answer.")
  defp empty_text(:wakes, _all), do: gettext("It wakes when something reaches it.")

  defp empty_text(:folder, _result),
    do: gettext("No item of this folder fits what you look for.")

  defp empty_text(:mail, _result),
    do: gettext("Talk to it: what you write and what it answers stay here.")

  @impl true
  def render_item(assigns) do
    item = assigns.record
    reader = assigns.state.current_user

    assigns =
      assigns
      |> assign(:grid, grid(assigns.state))
      |> assign(:reader, reader)
      |> assign(:team?, team?(assigns.state))
      |> assign(:may_write?, Page.may_write?(reader))
      |> assign(:entry, Words.item(item))
      |> assign(:writer, Words.writer(item, reader))
      |> assign(:run, item.run_id && Roster.owner?(reader) && Routes.run_path(item.run_id))
      |> assign(:card, card(item, reader))
      |> assign(:new?, TableTemplate.just_arrived?(item))

    case view(assigns.state) do
      :wakes -> wake(assigns)
      :folder -> row(assigns)
      :mail -> mail(assigns)
    end
  end

  # The page keeps the folder and the search in its address, so the link changes the item alone; the row that is open is
  # marked in the browser, as a stream draws a row only once.
  defp row(assigns) do
    ~H"""
    <.link
      id={@id}
      patch={open_path(@record, @state)}
      phx-click={
        JS.remove_attribute("aria-current", to: "[data-testid=team-mail-row]")
        |> JS.set_attribute({"aria-current", "true"})
        |> JS.patch(open_path(@record, @state))
      }
      class={[
        "mk-row flex gap-2.5 rounded-xl border border-[#ecebe6] bg-white px-3 py-2.5 text-inherit no-underline aria-[current=true]:border-[#8f8be8] aria-[current=true]:bg-[#fbfaff]",
        @new? && "mk-new"
      ]}
      data-testid="team-mail-row"
      data-item={@record.id}
      data-state={@record.state}
    >
      <Components.avatar name={@writer} class="mt-0.5 h-7! w-7! bg-[#f2f1fc] text-[#4f4bcc]" />
      <span class="min-w-0 flex-auto">
        <span class="flex items-center gap-1.5 text-[11.5px] font-medium text-[#6f6d68]">
          <span class="min-w-0 truncate font-bold text-[#17161a]">{@writer}</span>
          <Components.chip>{Words.kind(@record)}</Components.chip>
          <span class="ms-auto flex-none"><Parts.moment at={@record.inserted_at} /></span>
        </span>
        <span class="mt-1 line-clamp-2 text-[12.5px] font-semibold leading-[1.45] text-[#3a382f] [overflow-wrap:anywhere]">
          {@record.text}
        </span>
        <span class="mt-1.5 flex flex-wrap items-center gap-1.5">
          <Components.pill entry={@entry} />
          <span class="min-w-0 truncate text-[11px] font-medium text-[#6f6d68]">
            {Words.held(@record)}
          </span>
        </span>
      </span>
    </.link>
    """
  end

  defp open_path(item, state) do
    context = %{
      folder: Helpers.filter_value(state, :folder),
      kind: Helpers.filter_value(state, :kind),
      q: Helpers.filter_value(state, :q)
    }

    TeamTabs.mail_path(%{id: item.team_id}, context, %{"item" => item.id})
  end

  defp card(%{card_id: id}, reader) when is_binary(id),
    do: SidebarMenu.opens?(reader, "automation.decisions") && Routes.decisions_path(id)

  defp card(_item, _reader), do: nil

  defp mail(assigns) do
    ~H"""
    <article
      id={@id}
      class={[
        "rounded-[14px] border border-[#ecebe6] bg-white p-4",
        @new? && "mk-new"
      ]}
      data-testid="bot-item"
      data-item={@record.id}
      data-state={@record.state}
    >
      <header class="flex flex-wrap items-center gap-2 text-[11.5px] font-medium text-[#6f6d68]">
        <Components.chip>{Words.kind(@record)}</Components.chip>
        <span class="font-bold text-[#17161a]">{@writer}</span>
        <Parts.moment at={@record.inserted_at} />
        <span class="ms-auto"><Components.pill entry={@entry} /></span>
      </header>
      <Parts.said
        text={@record.text}
        class="mt-2 mb-0 text-[13px] font-semibold text-[#17161a]"
      />
      <div
        :if={@record.answer}
        class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
        data-testid="bot-item-answer"
      >
        <Parts.said
          text={@record.answer}
          class="m-0 text-[13px] font-medium leading-[1.6] text-[#3a382f]"
        />
        <div
          :if={@record.sources != []}
          class="mt-2.5 flex flex-wrap items-center gap-1.5 border-t border-[#ecebe6] pt-2.5"
        >
          <span class="text-[11px] font-bold text-[#6f6d68]">{gettext("From")}</span>
          <.link
            :for={source <- @record.sources}
            navigate={source["address"]}
            class="mk-b2 inline-flex max-w-full items-center gap-1.5 rounded-[7px] border border-[#ecebe6] bg-white px-2 py-[3px] text-[11px] font-semibold text-[#4f4bcc] no-underline"
            data-testid="bot-item-source"
          >
            <Components.glyph name="book" size={11} />
            <span class="truncate">{source["title"]}</span>
          </.link>
        </div>
        <p
          :if={@record.kind == :question and @record.sources == []}
          class="mt-2 mb-0 text-[11.5px] font-medium text-[#8a5a00]"
          data-testid="bot-item-unsourced"
        >
          {gettext("It named no note, so check it before you use it.")}
        </p>
      </div>
      <p
        :if={Words.note(@record)}
        class="mt-2.5 mb-0 text-[12px] font-medium text-[#6f6d68]"
        data-testid="bot-item-note"
      >
        {Words.note(@record)}
      </p>
      <div :if={@may_write?} class="mt-3 flex flex-wrap gap-2">
        <ItemActs.buttons item={@record} user={@reader} />
      </div>
      <footer
        :if={@run || @card || @record.cost}
        class="mt-2.5 flex flex-wrap items-center gap-3 text-[11px] font-medium text-[#6f6d68]"
      >
        <span :if={@record.cost} class={Components.mono_font()}>{Words.cost(@record.cost)}</span>
        <.link
          :if={@run}
          navigate={@run}
          class="font-bold text-[#4f4bcc] no-underline"
          data-testid="bot-item-run"
        >
          {gettext("Open the run")}
        </.link>
        <.link
          :if={@card}
          navigate={@card}
          class="font-bold text-[#4f4bcc] no-underline"
          data-testid="bot-item-card"
        >
          {gettext("Open the card")}
        </.link>
      </footer>
    </article>
    """
  end

  defp wake(assigns) do
    ~H"""
    <div
      id={@id}
      class={[
        @grid,
        "mk-row border-b border-[#f0efea] bg-white px-5 py-2.5 text-[#1b1a18]",
        Components.card_mode(:row),
        @new? && "mk-new"
      ]}
      data-testid="bot-wake"
      data-item={@record.id}
      data-state={@record.state}
    >
      <span class={["text-[12px] font-semibold", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("When")}</Components.card_label>
        <Parts.moment at={@record.taken_at} />
      </span>
      <span
        :if={@team?}
        class={["min-w-0 text-[12px] font-bold", Components.card_mode(:cell)]}
        data-role="bot"
      >
        <Components.card_label>{gettext("Bot")}</Components.card_label>
        <span class="flex min-w-0 items-center gap-2">
          <Components.avatar
            name={@record.bot_name || "-"}
            class="h-6! w-6! flex-none rounded-lg! bg-[#eef1fb] text-[#3d55b8]"
          />
          <span class="min-w-0 truncate">{@record.bot_name}</span>
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Woke by")}</Components.card_label>
        <Components.chip>{Words.kind(@record)}</Components.chip>
      </span>
      <span class={["min-w-0", Components.card_mode(:wide)]}>
        <.link
          :if={@run}
          navigate={@run}
          class="block truncate text-[12.5px] font-semibold text-[#3a382f] no-underline"
          data-testid="bot-item-run"
        >
          {@writer}: {@record.text}
        </.link>
        <span :if={!@run} class="block truncate text-[12.5px] font-medium text-[#3a382f]">
          {@writer}: {@record.text}
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("Result")}</Components.card_label>
        <span title={Words.note(@record)}><Components.pill entry={@entry} /></span>
      </span>
      <span class={[
        "text-end text-[11.5px] text-[#5c5a54] max-[980px]:text-start",
        Components.mono_font(),
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("Cost")}</Components.card_label>
        {Words.cost(@record.cost)}
      </span>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="bot-items-loading" />
    """
  end
end
