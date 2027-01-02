# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BotItems do
  @moduledoc """
  One bot's mailbox and its wakes (#59, design board Bot), the template of `MishkaAutomation.BotItem`'s
  table (`MishkaAutomation.Resources.Fragments.BotItemAdmin`), by its filter `view`:

    * `mail`: one card an item, what was asked and by whom, its state, then the answer with the notes it
      came from, or why there is none;
    * `wakes`: one row a wake, when, what woke it, what it did, how it ended and what it cost.

  An answer is a model's text: it is drawn as text, never as markup. A source is a note the bot's own
  search found, so its link stays on the admin. The run of a wake opens for whoever may read runs
  (`MishkaAutomation.People.Roster.owner?/1`), and the card it waits on for whoever may read Decisions.

  ## Test ids

  `bot-item` (with `data-item`, `data-state`), `bot-item-answer`, `bot-item-source`, `bot-item-note`,
  `bot-item-run`, `bot-item-card`, `bot-wake` (with `data-item`), `bot-items-loading`, `bot-items-error`,
  `bot-items-empty`, `bot-items-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.{AnsweredBy, Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Bots.{Parts, Words}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[110px_96px_minmax(0,2fr)_150px_84px] items-center gap-3"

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
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:wakes?, wakes?(state))
      |> assign(:shown, counts.shown)
      |> assign(:more?, counts.more?)
      |> assign(:result, Helpers.filter_value(state, :result))
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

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
          class={[!@wakes? && "flex flex-col gap-3 px-5 pb-4", @loading? && "opacity-60"]}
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
          title={empty_title(@wakes?, @result)}
          text={empty_text(@wakes?, @result)}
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

  defp wakes?(state), do: Helpers.filter_value(state, :view) == "wakes"

  defp empty_title(true, "asked"), do: gettext("It asked nobody")
  defp empty_title(true, "stopped"), do: gettext("No wake was stopped")
  defp empty_title(true, _all), do: gettext("It has never woken")
  defp empty_title(false, _result), do: gettext("Nothing in its mailbox")

  defp empty_text(true, "asked"),
    do: gettext("At level 1 it asks before each wake, at level 2 it reads alone.")

  defp empty_text(true, "stopped"), do: gettext("Every wake here ended with an answer.")
  defp empty_text(true, _all), do: gettext("It wakes when something reaches it.")

  defp empty_text(false, _result),
    do: gettext("Talk to it: what you write and what it answers stay here.")

  @impl true
  def render_item(assigns) do
    item = assigns.record
    reader = assigns.state.current_user

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:entry, Words.item(item))
      |> assign(:writer, Words.writer(item, reader))
      |> assign(:run, item.run_id && Roster.owner?(reader) && Routes.run_path(item.run_id))
      |> assign(:card, card(item, reader))
      |> assign(:new?, TableTemplate.just_arrived?(item))

    if wakes?(assigns.state), do: wake(assigns), else: mail(assigns)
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
      <p class="mt-2 mb-0 whitespace-pre-line text-[13px] font-semibold text-[#17161a] [overflow-wrap:anywhere]">
        {@record.text}
      </p>
      <div
        :if={@record.answer}
        class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
        data-testid="bot-item-answer"
      >
        <p class="m-0 whitespace-pre-line text-[13px] font-medium leading-[1.6] text-[#3a382f] [overflow-wrap:anywhere]">
          {@record.answer}
        </p>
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
          :if={@record.sources == []}
          class="mt-2 mb-0 text-[11.5px] font-medium text-[#8a5a00]"
          data-testid="bot-item-unsourced"
        >
          {gettext("It named no note, so check it before you use it.")}
        </p>
      </div>
      <p
        :if={note(@record)}
        class="mt-2.5 mb-0 text-[12px] font-medium text-[#6f6d68]"
        data-testid="bot-item-note"
      >
        {note(@record)}
      </p>
      <footer
        :if={@run || @card || @record.ended_at}
        class="mt-2.5 flex flex-wrap items-center gap-3 text-[11px] font-medium text-[#6f6d68]"
      >
        <AnsweredBy.line
          :if={@record.ended_at}
          id={"#{@id}-by"}
          by={@record.answered_by}
          at={@record.ended_at}
          cost={@record.cost}
          site_id={@record.site_id}
          testid="bot-item-by"
        />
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

  defp note(%{note: note}) when is_binary(note), do: Gettext.gettext(MishkaCmsCore.Gettext, note)

  defp note(%{state: :waiting, not_before: %DateTime{}}),
    do: gettext("The bot used its wakes of today. It reads this tomorrow.")

  defp note(%{state: :waiting, wake: false}),
    do: gettext("It reads this when something else wakes it.")

  defp note(_item), do: nil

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
        <span title={note(@record)}><Components.pill entry={@entry} /></span>
      </span>
      <span class={[
        "text-end text-[11.5px] text-[#5c5a54] max-[980px]:text-start",
        Components.mono_font(),
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("Cost")}</Components.card_label>
        {Words.cost(@record.cost)}
        <span
          :if={model = AnsweredBy.model_name(@record.answered_by)}
          class="block truncate text-[10.5px]"
          title={model}
          data-testid="bot-wake-model"
        >
          {model}
        </span>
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
