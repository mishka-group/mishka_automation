# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.TeamTabs do
  @moduledoc """
  The tabs of the page of one team of bots (#58, design board Team), each a `:tab` part of `automation.team`
  (`MishkaAutomation.Hooks.BotTeamPage`) drawn with the team as `record` and `%{actor:, site_id:, record:, members:,
  may_write?:, …}` as its context: the mailbox's `folder`, `folders`, `kind`, `q`, `item` and `url_state`, the
  activity's `result`, the budget's `days` and `changes`, and `round` for the forms.

  What a tab names that is not built yet is pale (`MishkaAutomationWeb.Components.later/1`).

  ## Test ids

  `team-overview`, `team-flow`, `team-member` (with `data-bot`), `team-add`, `team-mail`, `team-folder-<key>`, `team-kind`,
  `team-mail-search`, `team-item` (with `data-item`), `team-item-none`, `team-budget`, `team-budget-raise`, `team-days`,
  `team-changes`, `team-change`, `team-activity`, `team-result`, `team-settings`, `team-settings-save`,
  `team-settings-discard`, `team-archive`; the items' own in `MishkaAutomationWeb.Templates.BotItems` and
  `MishkaAutomationWeb.Bots.ItemActs`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{BotItem, BotTeam}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.MailSearch
  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.Bots.{ItemActs, Levels, Parts, Rules, Words}
  alias MishkaAutomationWeb.Channels.Parts, as: Channels
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaCmsCore.Localized

  @label "text-[10.5px] font-bold uppercase tracking-[0.05em] text-[#6f6d68]"
  @line "flex items-center justify-between gap-2.5 border-t border-[#f0efea] py-[9px]"

  @doc "How many items of its mailbox are open: the number beside Mailbox."
  @spec open_items(map()) :: non_neg_integer() | nil
  def open_items(%{numbers: %{mail: 0}}), do: nil
  def open_items(%{numbers: %{mail: count}}), do: count

  ## Overview

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def overview(assigns) do
    members = assigns.context.members

    assigns =
      assigns
      |> assign(label: @label, line: @line, members: members)
      |> assign(:lead, Enum.find(members, &(&1.id == assigns.record.lead_id)))
      |> assign(:others, Enum.reject(members, &(&1.id == assigns.record.lead_id)))
      |> assign(:people?, SidebarMenu.opens?(assigns.context.actor, "automation.people"))

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)] items-start gap-4 max-[1100px]:grid-cols-1"
      data-testid="team-overview"
    >
      <Components.card
        title={gettext("How the team works")}
        sub={
          gettext(
            "What comes in goes to the lead. The lead does it, or hands a part to a member and gets it back."
          )
        }
        testid="team-flow"
      >
        <div class="grid grid-cols-[minmax(0,0.9fr)_20px_minmax(0,1fr)_20px_minmax(0,1.25fr)] items-center gap-1.5 max-[640px]:grid-cols-1">
          <div class="min-w-0">
            <div class={@label}>{gettext("Comes in")}</div>
            <div class="mt-2">
              <Components.chip>{gettext("People in the admin")}</Components.chip>
            </div>
            <Parts.reached rooms={@context.rooms} />
          </div>
          <.then />
          <div class="min-w-0 rounded-[14px] border border-[#c3c1f0] bg-[#faf9ff] p-3 text-center">
            <div class={[@label, "text-[#4f4bcc]!"]}>{gettext("The lead")}</div>
            <.link
              :if={@lead}
              navigate={Routes.bot_path(@lead.id)}
              class="mt-2 flex flex-col items-center gap-1.5 text-[13px] font-bold text-[#17161a] no-underline"
              data-testid="team-lead-card"
            >
              <Parts.bot_tile name={@lead.name} state={@lead.state} lead? />
              <span class="[overflow-wrap:anywhere]">{@lead.name}</span>
            </.link>
            <p :if={is_nil(@lead)} class="mt-2 mb-0 text-[13px] font-bold text-[#17161a]">
              {gettext("No lead yet")}
            </p>
            <p class="mt-1 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
              {(@lead && @lead.job) || gettext("Add a bot, then pick it in Settings.")}
            </p>
          </div>
          <.then />
          <div class="flex min-w-0 flex-col gap-1.5">
            <div class={@label}>{gettext("Hands work to")}</div>
            <.link
              :for={bot <- @others}
              navigate={Routes.bot_path(bot.id)}
              class="mk-card flex items-center gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-2.5 py-2 text-inherit no-underline"
            >
              <Parts.bot_tile name={bot.name} state={bot.state} />
              <span class="min-w-0">
                <span class="block truncate text-xs font-bold text-[#17161a]">{bot.name}</span>
                <span class="line-clamp-2 text-[11px] font-medium text-[#6f6d68]">{bot.job}</span>
              </span>
            </.link>
            <p :if={@others == []} class="m-0 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext("No member yet. The lead does everything itself.")}
            </p>
          </div>
        </div>
        <p
          class="mt-3 mb-0 flex items-start gap-2 rounded-xl border border-[#cfe9dc] bg-[#edf7f1] px-3 py-2.5 text-xs font-semibold leading-[1.55] text-[#177a53]"
          data-testid="team-results"
        >
          <Components.glyph name="loop" size={14} class="mt-px flex-none" />
          <span>
            {gettext(
              "Each member gives its result back to the lead. The lead answers where the question came from: here, or in the chat that asked. {$name} answers for the team.",
              name: Words.owner(@record)
            )}
          </span>
        </p>
        <h3 class={["mt-4 mb-0", @label]}>{gettext("The rules every team keeps")}</h3>
        <ul class="mt-2 mb-0 grid list-none grid-cols-2 gap-x-3 gap-y-2.5 p-0 text-xs font-semibold leading-[1.5] text-[#3a382f] max-[640px]:grid-cols-1">
          <li
            :for={{icon, tone, rule} <- rules(@record)}
            class="flex gap-2.5"
            data-testid="team-rule-kept"
          >
            <span
              class={["flex h-6 w-6 flex-none items-center justify-center rounded-[7px]", tone]}
              aria-hidden="true"
            >
              <Components.glyph name={icon} size={12} />
            </span>
            {rule}
          </li>
        </ul>
      </Components.card>

      <div class="flex min-w-0 flex-col gap-4">
        <Components.card
          title={gettext("Members")}
          sub={gettext("Press a bot to open its page.")}
        >
          <:tools>
            <Components.action_button
              :if={@context.may_write? and is_nil(@record.archived_at)}
              icon="plus"
              phx-click="add_bot"
              data-testid="team-add"
            >
              {gettext("Add a bot")}
            </Components.action_button>
          </:tools>
          <div class="flex flex-col gap-1.5">
            <.link
              :for={bot <- @members}
              navigate={Routes.bot_path(bot.id)}
              class="mk-card flex items-center gap-2.5 rounded-xl border border-[#ecebe6] bg-white px-[11px] py-[9px] text-inherit no-underline"
              data-testid="team-member"
              data-bot={bot.id}
            >
              <Parts.bot_tile
                name={bot.name}
                state={bot.state}
                lead?={bot.id == @record.lead_id}
              />
              <span class="min-w-0 flex-auto">
                <span class="flex flex-wrap items-center gap-1.5 text-[13px] font-bold text-[#17161a]">
                  {bot.name}
                  <Components.pill entry={Words.role(bot, @record)} />
                </span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{bot.job}</span>
              </span>
              <Components.level_pill level={bot.level} />
              <span class={["flex-none text-end text-[11px] text-[#5c5a54]", Components.mono_font()]}>
                <span class="block font-semibold text-[#17161a]">{Words.holds(bot.numbers.holds)}</span>
                {Words.cost(bot.numbers.spent)}
              </span>
              <Components.glyph name="chevr" size={13} class="flex-none text-[#a8a5a0]" />
            </.link>
          </div>
          <p :if={@members == []} class="m-0 text-xs font-medium text-[#6f6d68]">
            {gettext("No bot is in this team. It takes no work until one is.")}
          </p>
        </Components.card>

        <Components.card title={gettext("In short")} icon="info">
          <div class="flex flex-col">
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Answers for it")}</span>
              <.link
                :if={@people? and @record.owner_id}
                navigate={Routes.person_path(@record.owner_id)}
                class="text-[12.5px] font-bold text-[#17161a] no-underline"
                data-testid="team-owner"
              >
                {Words.owner(@record)}
              </.link>
              <span
                :if={!(@people? and @record.owner_id)}
                class="text-[12.5px] font-bold text-[#17161a]"
                data-testid="team-owner"
              >
                {Words.owner(@record)}
              </span>
            </div>
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Project")}</span>
              <span class="text-[12.5px] font-bold text-[#17161a]">
                {Words.project(@record)}
              </span>
            </div>
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Open mail")}</span>
              <.link
                patch={Routes.team_path(@record.id, "mail")}
                class="text-end text-[12.5px] font-bold text-[#4f4bcc] no-underline"
                data-testid="team-short-mail"
              >
                {Words.holds(@record.numbers.mail)}
                <span :if={@record.numbers.person > 0}>
                  {gettext("· {$count} for a person", count: @record.numbers.person)}
                </span>
              </.link>
            </div>
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Wakes today")}</span>
              <.link
                patch={Routes.team_path(@record.id, "activity")}
                class="text-[12.5px] font-bold text-[#4f4bcc] no-underline"
                data-testid="team-short-wakes"
              >
                {gettext("{$count} · {$asked} asked a person",
                  count: @record.numbers.woke_today,
                  asked: @record.numbers.asked_today
                )}
              </.link>
            </div>
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Lives in")}</span>
              <.link
                patch={Routes.team_path(@record.id, "rooms")}
                class="text-end text-[12.5px] font-bold text-[#4f4bcc] no-underline"
                data-testid="team-short-rooms"
              >
                {lives_in(@context.rooms)}
              </.link>
            </div>
          </div>
          <div class="mt-3"><Parts.budget_bar budget={of_month(@record)} /></div>
          <.link
            patch={Routes.team_path(@record.id, "budget")}
            class="mt-2.5 inline-flex min-h-[28px] items-center text-xs font-bold text-[#4f4bcc] no-underline"
            data-testid="team-short-budget"
          >
            {gettext("Budget and level")}
          </.link>
        </Components.card>
      </div>
    </div>
    """
  end

  # From one box of the picture to the next: to the side, or down on a phone.
  defp then(assigns) do
    ~H"""
    <span class="flex justify-center text-[#a8a5a0] max-[640px]:rotate-90" aria-hidden="true">
      <Components.glyph name="chevr" size={16} />
    </span>
    """
  end

  defp rules(team),
    do: [
      {"branch", "bg-[#eeedfb] text-[#4f4bcc]",
       gettext("A handoff goes at most {$depth} deep and never in a circle.", depth: team.depth)},
      {"key", "bg-[#eef1fb] text-[#3d55b8]",
       gettext("One bot holds an item at a time, so nothing is answered twice.")},
      {"coin", "bg-[#fbf0e3] text-[#8a5a00]",
       gettext("The team has one budget and one level. A member can be lower, never higher.")},
      {"loop", "bg-[#e9f6ef] text-[#177a53]",
       gettext("The same reason twice is one wake, and the item counts how often it came.")},
      {"clock", "bg-[#f2f1ec] text-[#5c5a54]", stuck(team)},
      {"users", "bg-[#fbeef1] text-[#a23a52]",
       gettext(
         "When a person takes a talk over, the bot is silent in it until it is given back or a day passed."
       )},
      {"pause", "bg-[#fdf3dc] text-[#8a5a00]",
       gettext("A held team starts nothing and loses no mail.")}
    ]

  defp stuck(%{stuck: :lead}),
    do:
      gettext(
        "Three wakes on one item with no answer: the bot gives the item back to the lead, and the lead asks a person."
      )

  defp stuck(_asks),
    do: gettext("Three wakes on one item with no answer: the bot stops and asks a person.")

  defp of_month(%{numbers: %{budgets: budgets}}), do: List.first(budgets)

  # The chat platforms of its rooms, by their names.
  defp lives_in([]), do: gettext("no room yet")

  defp lives_in(rooms) do
    rooms
    |> Enum.map(& &1.account.platform)
    |> Enum.uniq()
    |> Enum.map_join(", ", &platform_name/1)
  end

  defp platform_name(key) do
    case Channels.platform(key) do
      {_module, %{label: label}} -> label
      nil -> key
    end
  end

  ## Mailbox

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def mail(assigns) do
    assigns = assign(assigns, resource: BotItem, search: MailSearch, label: @label)

    ~H"""
    <Components.card body_class="p-5 max-[640px]:p-3.5" testid="team-mail">
      <div class="mb-4 flex flex-wrap items-center justify-between gap-3">
        <div class="min-w-0 flex-[1_1_320px]">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("The team's mailbox")}
          </h2>
          <p class="mt-[3px] mb-0 text-xs font-medium leading-[1.5] text-[#6f6d68]">
            {gettext(
              "What reaches the team lands here first. One bot holds an item at a time, and nothing is lost while they sleep."
            )}
          </p>
        </div>
        <div class="flex min-w-0 max-w-full flex-wrap items-center gap-2 max-[640px]:w-full">
          <div
            class={[
              "relative w-[190px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
              "[&_input]:h-[34px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
              "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
            ]}
            data-testid="team-mail-search"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="team-mail-search-form"
              resource={@search}
              current_user={@context.actor}
              submit={:external}
              defaults={%{q: @context.q}}
            />
            <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68]">
              <Components.glyph name="search" size={14} />
            </span>
          </div>
          <Components.segmented
            options={
              for {value, label} <- kinds(),
                  do: %{
                    value: value,
                    label: label,
                    patch: mail_path(@record, @context, %{"kind" => value})
                  }
            }
            value={@context.kind}
            label={gettext("Which items")}
            testid="team-kind"
          />
        </div>
      </div>
      <div class="grid grid-cols-[180px_minmax(0,1fr)_minmax(0,1.15fr)] items-start gap-4 max-[1180px]:grid-cols-[170px_minmax(0,1fr)] max-[980px]:grid-cols-1">
        <div class="flex min-w-0 flex-col gap-4">
          <nav
            class="flex flex-col gap-0.5 max-[980px]:flex-row max-[980px]:flex-wrap"
            aria-label={gettext("Folders of the mailbox")}
          >
            <.link
              :for={folder <- BotItem.folders()}
              patch={mail_path(@record, @context, %{"folder" => folder})}
              class={[
                "flex items-center justify-between gap-2 rounded-[9px] px-2.5 py-2 text-[12.5px] font-bold no-underline",
                (folder == @context.folder && "bg-[#f2f1fc] text-[#4f4bcc]") || "text-[#3a382f]"
              ]}
              aria-current={folder == @context.folder && "page"}
              data-testid={"team-folder-" <> folder}
            >
              <span class="inline-flex min-w-0 items-center gap-2.5">
                <Components.glyph name={folder_icon(folder)} size={14} />
                {Words.folder(folder)}
              </span>
              <span class="text-[11px] font-semibold text-[#6f6d68]">
                {@context.folders[folder]}
                <span
                  :if={folder == "sent" and @context.folders["undelivered"] > 0}
                  class="font-bold text-[#a23a52]"
                  data-testid="team-folder-undelivered"
                >
                  {gettext("· {$count} not delivered", count: @context.folders["undelivered"])}
                </span>
              </span>
            </.link>
          </nav>
          <Components.soft class="p-3.5 text-[11.5px] font-medium leading-[1.55] text-[#6f6d68] max-[980px]:hidden">
            <div class={@label}>{gettext("How it is sorted")}</div>
            <p class="mt-2 mb-0">
              {gettext(
                "What is written to the team goes to its lead, the oldest first. A person can give an item to another bot, put it away, or answer it."
              )}
            </p>
            <div :if={@context.rooms != []} class="mt-3">
              <div class={@label}>{gettext("Rooms it listens in")}</div>
              <Parts.reached rooms={@context.rooms} />
            </div>
          </Components.soft>
        </div>

        <div class="min-w-0">
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id="team-mail-table"
            resource={@resource}
            current_user={@context.actor}
            url_state={@context.url_state}
          />
        </div>

        <div class="min-w-0 max-[1180px]:col-span-full">
          <.item :if={@context.item} item={@context.item} context={@context} />
          <Components.card
            :if={is_nil(@context.item)}
            testid="team-item-none"
            class="max-[980px]:hidden"
          >
            <Components.list_state
              status={:empty}
              title={gettext("Nothing is open")}
              text={gettext("Press an item to read what was said and what can be done with it.")}
              testid="team-item-empty"
            />
          </Components.card>
        </div>
      </div>
    </Components.card>
    """
  end

  defp folder_icon("inbox"), do: "inbox"
  defp folder_icon("working"), do: "pulse"
  defp folder_icon("person"), do: "user"
  defp folder_icon("later"), do: "clock"
  defp folder_icon("done"), do: "checkc"
  defp folder_icon("sent"), do: "send"

  defp kinds,
    do: [
      {"all", gettext("All")},
      {"question", gettext("Questions")},
      {"work", gettext("Work")},
      {"rule", gettext("Rules")},
      {"handoff", gettext("Handoffs")}
    ]

  @doc "The address of the mailbox of `team` with `changes` to what the page shows; another folder or kind closes the open item."
  @spec mail_path(map(), map(), map()) :: String.t()
  def mail_path(team, context, changes) do
    query =
      %{"folder" => context.folder, "kind" => context.kind, "q" => context.q}
      |> Map.merge(changes)
      |> Map.reject(fn {_key, value} -> value in [nil, "", "all", "inbox"] end)
      |> Map.put("tab", "mail")
      |> Enum.sort()
      |> URI.encode_query()

    Routes.team_path(team.id) <> "?" <> query
  end

  attr(:item, :map, required: true)
  attr(:context, :map, required: true)

  defp item(assigns) do
    %{item: item, context: %{actor: actor}} = assigns

    assigns =
      assigns
      |> assign(:thread, thread(item, actor))
      |> assign(:depth, Words.depth(item, assigns.context.record))
      |> assign(:family, Page.family(item, actor))
      |> assign(:run, item.run_id && Roster.owner?(actor) && Routes.run_path(item.run_id))
      |> assign(
        :card,
        item.card_id && SidebarMenu.opens?(actor, "automation.decisions") &&
          Routes.decisions_path(item.card_id)
      )

    ~H"""
    <Components.card testid="team-item" body_class="p-4">
      <header
        class="flex flex-wrap items-center gap-2 text-[11.5px] font-medium text-[#6f6d68]"
        data-item={@item.id}
      >
        <Components.chip>{Words.kind(@item)}</Components.chip>
        <span>{gettext("held by {$bot}", bot: @item.bot_name)}</span>
        <span :if={@depth} data-testid="team-item-depth">{@depth}</span>
        <Components.chip :if={@item.times > 1}>
          {gettext("came {$count} times", count: @item.times)}
        </Components.chip>
        <span class="ms-auto"><Components.pill entry={Words.item(@item)} /></span>
      </header>
      <div class="mt-3 flex flex-col gap-2.5" data-testid="team-thread">
        <div
          :for={line <- @thread}
          class={[
            "rounded-xl border px-3.5 py-3",
            (line.bot? && "border-[#dcdbf5] bg-[#faf9ff]") || "border-[#ecebe6] bg-white"
          ]}
        >
          <div class="flex flex-wrap items-center gap-2 text-[11.5px] font-medium text-[#6f6d68]">
            <span class="font-bold text-[#17161a]">{line.who}</span>
            <span :if={line.did}>{line.did}</span>
            <Parts.moment at={line.at} />
          </div>
          <Parts.said
            :if={line.text}
            text={line.text}
            class="mt-1.5 mb-0 text-[13px] font-medium leading-[1.6] text-[#3a382f]"
          />
        </div>
      </div>
      <div :if={@family != []} class="mt-3 flex flex-col gap-1.5" data-testid="team-item-parts">
        <.link
          :for={{role, one} <- @family}
          patch={mail_path(@context.record, @context, %{"item" => one.id})}
          class="mk-row flex items-center gap-2 rounded-xl border border-[#ecebe6] px-3 py-2 text-inherit no-underline"
          data-testid={"team-item-#{role}"}
          data-item={one.id}
        >
          <span class="flex-none text-[11px] font-bold text-[#6f6d68]">
            {(role == :whole && gettext("Part of")) || one.bot_name}
          </span>
          <span class="min-w-0 flex-auto truncate text-xs font-semibold text-[#3a382f]">{one.text}</span>
          <Components.pill entry={Words.item(one)} />
        </.link>
      </div>
      <p
        :if={Words.note(@item)}
        class="mt-3 mb-0 text-xs font-medium text-[#6f6d68]"
        data-testid="team-item-note"
      >
        {Words.note(@item)}
      </p>
      <p
        :if={@item.state == :taken and @item.asks != true}
        class="mk-in mt-3 mb-0 flex items-center gap-2 text-xs font-semibold text-[#5c5a54]"
        role="status"
        data-testid="team-item-working"
      >
        <span class="inline-flex gap-1" aria-hidden="true">
          <span
            :for={delay <- ["", "[animation-delay:.2s]", "[animation-delay:.4s]"]}
            class={["mk-blink h-1.5 w-1.5 rounded-full bg-[#6d69e6]", delay]}
          ></span>
        </span>
        {gettext("{$bot} works on it", bot: @item.bot_name)}
      </p>
      <div :if={@item.undelivered} class="mt-3">
        <Components.banner tone={:bad} icon="warn" testid="team-item-undelivered">
          {gettext("The chat did not take the answer.")}
          <span :if={@context.lost && @context.lost.note}>{@context.lost.note}</span>
        </Components.banner>
      </div>
      <div class="mt-3.5 flex flex-wrap items-center gap-2">
        <ItemActs.buttons :if={@context.may_write?} item={@item} user={@context.actor} />
        <.link
          :if={@card}
          navigate={@card}
          class="text-xs font-bold text-[#4f4bcc] no-underline"
          data-testid="team-item-card"
        >
          {gettext("Open the card")}
        </.link>
        <.link
          :if={@run}
          navigate={@run}
          class="text-xs font-bold text-[#4f4bcc] no-underline"
          data-testid="team-item-run"
        >
          {gettext("Open the run")}
        </.link>
      </div>
    </Components.card>
    """
  end

  # What was said and done, in the order it happened: the message, what people did, then the answer. An
  # answer of a person is the line of what they did, so it is not drawn twice.
  defp thread(item, actor) do
    first = %{
      who: Words.writer(item, actor),
      did: nil,
      at: item.inserted_at,
      text: item.text,
      bot?: false
    }

    done =
      for line <- item.trail || [] do
        {:ok, at, _offset} = DateTime.from_iso8601(line["at"])

        %{
          who: line["who"] || gettext("The site"),
          did: Words.did(line),
          at: at,
          text: line["words"],
          bot?: false
        }
      end

    [first | done] ++ answer(item)
  end

  defp answer(%{answer: text, answered_by_id: nil} = item) when is_binary(text),
    do: [%{who: item.bot_name, did: nil, at: item.ended_at, text: text, bot?: true}]

  defp answer(_none_or_by_a_person), do: []

  ## Budget and level

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def budget(assigns) do
    budget = of_month(assigns.record)
    days = assigns.context.days

    assigns =
      assigns
      |> assign(budget: budget, label: @label, line: @line, days: days)
      |> assign(:split, split(assigns.context.members))
      |> assign(:cents, Enum.map(days, fn {_day, cost} -> cents(cost) end))
      |> assign(
        :total,
        Enum.reduce(days, Decimal.new(0), fn {_day, cost}, sum -> Decimal.add(cost, sum) end)
      )
      |> assign(:trust?, SidebarMenu.opens?(assigns.context.actor, "automation.trust"))

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="team-budget"
    >
      <div class="flex min-w-0 flex-col gap-4">
        <Components.card title={gettext("Budget of the month")} icon="coin">
          <:tools>
            <Components.action_button
              :if={@budget && @trust?}
              navigate={Routes.trust_path(budget: @budget.id)}
              data-testid="team-budget-raise"
            >
              {(@budget.state == :held && gettext("Raise the budget")) || gettext("Change the budget")}
            </Components.action_button>
          </:tools>
          <p
            :if={@budget}
            class="mt-0 mb-2 flex flex-wrap items-baseline gap-2"
            data-testid="team-spent-sum"
          >
            <span class={[
              "text-[30px] font-semibold leading-none tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}>
              {Words.cost(@budget.spent)}
            </span>
            <span class="text-[12.5px] font-semibold text-[#5c5a54]">
              {gettext("of {$cap} this month", cap: Words.cost(@budget.cap))}
            </span>
          </p>
          <Parts.budget_bar budget={@budget} bare?={true} />
          <p :if={@budget} class="mt-2.5 mb-0 text-xs font-medium leading-[1.55] text-[#6f6d68]">
            {gettext(
              "Its owner is warned at {$warn}%. When it is spent, the team is held and one card in Decisions asks for more.",
              warn: @budget.warn_at
            )}
          </p>
          <p :if={is_nil(@budget)} class="mt-2.5 mb-0 text-xs font-medium text-[#6f6d68]">
            {gettext("Nothing of its own limits what it spends. The site's budget still does.")}
          </p>
          <h3 :if={@split != []} class={["mt-5 mb-0", @label]}>{gettext("Who spends it")}</h3>
          <div
            :if={Enum.any?(@split, &(&1.share > 0))}
            class="mt-2 flex h-2.5 gap-[2px] overflow-hidden rounded-full bg-[#f0efea]"
            aria-hidden="true"
            data-testid="team-split"
          >
            <span
              :for={%{share: share} = part <- @split}
              :if={share > 0}
              class={["block h-full", part.tone]}
              style={"width: #{share}%"}
            ></span>
          </div>
          <div class="mt-2 flex flex-col">
            <div
              :for={%{bot: bot} = part <- @split}
              class={[@line, "flex-wrap"]}
              data-testid="team-split-row"
              data-bot={bot.id}
            >
              <.link
                navigate={Routes.bot_path(bot.id)}
                class="flex min-w-0 flex-[1_1_160px] items-center gap-2 text-[12.5px] font-bold text-[#17161a] no-underline"
              >
                <span class={["h-2.5 w-2.5 flex-none rounded-[3px]", part.tone]} aria-hidden="true"></span>
                <span class="min-w-0 truncate">{bot.name}</span>
              </.link>
              <span
                class="min-w-0 truncate text-[11.5px] font-medium text-[#6f6d68]"
                data-role="model"
              >
                {Page.model_text(bot)}
              </span>
              <span class={["w-[110px] text-end text-xs text-[#5c5a54]", Components.mono_font()]}>
                {gettext("{$cost} · {$share}%",
                  cost: Words.cost(bot.numbers.spent),
                  share: part.share
                )}
              </span>
            </div>
          </div>
        </Components.card>
        <Components.card
          title={gettext("The last 14 days")}
          icon="trend"
          sub={gettext("{$cost} in all", cost: Words.cost(@total))}
          body_class="px-0 pt-4 pb-0"
        >
          <Components.spark
            bars={@cents}
            from={@days |> List.first() |> elem(0) |> Localized.date()}
            to={gettext("today")}
            testid="team-days"
          />
        </Components.card>
      </div>
      <div class="flex min-w-0 flex-col gap-4">
        <Levels.card
          record={@record}
          standing={@context.level.standing}
          members={@context.members}
          user={@context.actor}
          may_write?={@context.may_write?}
        />
        <Components.card
          :if={@context.level.moves != []}
          title={gettext("What moved a level")}
          icon="clock"
        >
          <Levels.moves moves={@context.level.moves} />
        </Components.card>
        <Components.card title={gettext("Who held it")} icon="pause" testid="team-changes">
          <:tools>
            <.link
              :if={@budget && @trust?}
              navigate={Routes.trust_path(budget: @budget.id)}
              class="text-xs font-bold text-[#4f4bcc] no-underline"
              data-testid="team-ledger"
            >
              {gettext("Changes of its budget")}
            </.link>
          </:tools>
          <div
            :for={change <- changes(@context.changes)}
            class="border-t border-[#f0efea] py-2.5 text-xs font-medium text-[#5c5a54]"
            data-testid="team-change"
          >
            <span class="font-bold text-[#17161a]">{change.who}</span>
            {change.did}
            <span :if={change.note}>: {change.note}</span>
            <span class="block text-[11px] text-[#6f6d68]"><Parts.moment at={change.at} /></span>
          </div>
          <p :if={@context.changes == []} class="m-0 text-xs font-medium text-[#6f6d68]">
            {gettext("Nobody ever held it.")}
          </p>
        </Components.card>
      </div>
    </div>
    """
  end

  @tones ~w(bg-[#5b57d6] bg-[#3d8bd4] bg-[#2f9e6e] bg-[#d99a2b] bg-[#c2556e] bg-[#8d8a83])

  # What each bot spent of what they all did, in whole percents, with its colour in the bar.
  defp split(members) do
    all = Enum.reduce(members, Decimal.new(0), &Decimal.add(&1.numbers.spent, &2))

    members
    |> Enum.zip(Stream.cycle(@tones))
    |> Enum.map(fn {bot, tone} ->
      %{bot: bot, tone: tone, share: percent(bot.numbers.spent, all)}
    end)
  end

  defp percent(part, all) do
    case Decimal.gt?(all, 0) do
      true ->
        part |> Decimal.div(all) |> Decimal.mult(100) |> Decimal.round() |> Decimal.to_integer()

      false ->
        0
    end
  end

  defp cents(cost), do: cost |> Decimal.mult(100) |> Decimal.round(0, :up) |> Decimal.to_integer()

  defp changes(holds) do
    holds
    |> Enum.flat_map(fn hold ->
      [
        %{
          at: hold.inserted_at,
          who: hold.by_name || gettext("Somebody"),
          did: gettext("held the team"),
          note: hold.note
        }
        | lifted(hold)
      ]
    end)
    |> Enum.sort_by(& &1.at, {:desc, DateTime})
  end

  defp lifted(%{lifted_at: nil}), do: []

  defp lifted(hold),
    do: [
      %{
        at: hold.lifted_at,
        who: hold.lifted_by_name || gettext("Somebody"),
        did: gettext("lifted the hold of {$name}", name: hold.by_name || gettext("somebody")),
        note: hold.lift_note
      }
    ]

  ## Activity

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def activity(assigns) do
    assigns = assign(assigns, :resource, BotItem)

    ~H"""
    <Components.card class="overflow-hidden" body_class="p-0" testid="team-activity">
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
        <div>
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Wakes of the team")}
          </h2>
          <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
            {gettext("A wake is one run of one bot, and it always has a reason.")}
          </p>
        </div>
        <Components.segmented
          options={
            for {value, label} <- results(),
                do: %{
                  value: value,
                  label: label,
                  count: @context.wakes[value],
                  patch: activity_path(@record, value)
                }
          }
          value={@context.result}
          label={gettext("Which wakes")}
          testid="team-result"
        />
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="team-wakes-table"
        resource={@resource}
        current_user={@context.actor}
        url_state={@context.url_state}
      />
      <p
        class="m-0 border-t border-[#f0efea] px-5 py-3 text-xs font-medium text-[#6f6d68]"
        data-testid="team-activity-foot"
      >
        {gettext("The latest wake is first.")}
        <.link
          :if={Roster.owner?(@context.actor)}
          navigate={Routes.runs_path()}
          class="font-bold text-[#4f4bcc] no-underline"
        >
          {gettext("Every run of the site is in Runs.")}
        </.link>
      </p>
    </Components.card>
    """
  end

  defp results,
    do: [
      {"all", gettext("All")},
      {"asked", gettext("Asked a person")},
      {"stopped", gettext("Stopped")}
    ]

  defp activity_path(team, "all"), do: Routes.team_path(team.id, "activity")

  defp activity_path(team, result),
    do: Routes.team_path(team.id, "activity") <> "&result=" <> result

  ## Settings

  @doc "The id of the settings form, which starts over with each `round`; without one, what they all begin with."
  @spec settings_form(non_neg_integer() | nil) :: String.t()
  def settings_form(round \\ nil), do: "team-settings-form-#{round}"

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def settings(assigns) do
    assigns =
      assigns
      |> assign(:form_id, settings_form(assigns.context.round))
      |> assign(:resource, BotTeam)

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="team-settings"
    >
      <Components.card
        title={gettext("Settings of the team")}
        icon="sliders"
        sub={gettext("A bot is edited on its own page. These hold for the whole team.")}
      >
        <:tools>
          <Parts.unsaved dirty?={@context.dirty?} testid="team-settings-dirty" />
        </:tools>
        <p :if={@record.archived_at} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
          {gettext("It is archived, so nothing of it can change.")}
        </p>
        <div :if={is_nil(@record.archived_at)}>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={@resource}
            current_user={@context.actor}
            record_id={@record.id}
            submit={:external}
            notify_dirty
          />
          <div class="mt-[18px] flex justify-end gap-2">
            <Components.action_button phx-click="discard" data-testid="team-settings-discard">
              {gettext("Discard")}
            </Components.action_button>
            <Components.action_button
              variant={:primary}
              type="submit"
              form={@form_id <> "-form"}
              data-testid="team-settings-save"
            >
              {gettext("Save changes")}
            </Components.action_button>
          </div>
        </div>
      </Components.card>
      <div class="flex min-w-0 flex-col gap-4">
        <Components.card title={gettext("The lead")} icon="users">
          <:tools>
            <Components.action_button
              :if={@context.may_write? and is_nil(@record.archived_at)}
              phx-click="lead"
              data-testid="team-lead"
            >
              {gettext("Pick another")}
            </Components.action_button>
          </:tools>
          <p class="m-0 text-[12.5px] font-bold text-[#17161a]" data-testid="team-lead-name">
            {(@record.lead && @record.lead.name) || gettext("No lead yet")}
          </p>
          <p class="mt-1 mb-0 text-xs font-medium leading-[1.55] text-[#6f6d68]">
            {gettext("It gets what is written to the team, and stays in it until another leads.")}
          </p>
        </Components.card>
        <Rules.card record={@record} user={@context.actor} />
        <Components.card class="border-[#f0d5dc]!" title={gettext("Danger zone")}>
          <Components.soft class="flex items-center gap-3 px-3 py-[11px]">
            <span class="flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {gettext("Archive this team")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {gettext("It takes no more work, for good. Its mail and its wakes stay.")}
              </span>
            </span>
            <Components.action_button
              variant={:danger_outline}
              phx-click="archive"
              disabled={not is_nil(@record.archived_at)}
              data-testid="team-archive"
            >
              {gettext("Archive")}
            </Components.action_button>
          </Components.soft>
        </Components.card>
      </div>
    </div>
    """
  end
end
