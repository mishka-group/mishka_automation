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
  `team-changes`, `team-change`, `team-rooms`, `team-activity`, `team-result`, `team-settings`, `team-settings-save`,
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
      class="grid grid-cols-[minmax(0,1.6fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="team-overview"
    >
      <div class="flex min-w-0 flex-col gap-4">
        <Components.card title={gettext("How the team works")} icon="route" testid="team-flow">
          <div class="grid grid-cols-3 items-stretch gap-3 max-[640px]:grid-cols-1">
            <Components.soft class="p-3.5">
              <div class={@label}>{gettext("Comes in")}</div>
              <p class="mt-2 mb-0 text-[12.5px] font-bold text-[#17161a]">
                {gettext("From people in the admin")}
              </p>
              <p class="mt-1 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
                {gettext("The lead gets what is written to the team.")}
              </p>
            </Components.soft>
            <Components.soft class="p-3.5">
              <div class={@label}>{gettext("The lead")}</div>
              <.link
                :if={@lead}
                navigate={Routes.bot_path(@lead.id)}
                class="mt-2 block text-[12.5px] font-bold text-[#17161a] no-underline"
              >
                {@lead.name}
              </.link>
              <p :if={is_nil(@lead)} class="mt-2 mb-0 text-[12.5px] font-bold text-[#17161a]">
                {gettext("No lead yet")}
              </p>
              <p class="mt-1 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
                {(@lead && @lead.job) || gettext("Add a bot, then pick it in Settings.")}
              </p>
            </Components.soft>
            <Components.soft class="p-3.5">
              <div class={@label}>{gettext("Hands work to")}</div>
              <.link
                :for={bot <- @others}
                navigate={Routes.bot_path(bot.id)}
                class="mt-2 block truncate text-[12.5px] font-bold text-[#17161a] no-underline"
              >
                {bot.name}
              </.link>
              <p :if={@others == []} class="mt-2 mb-0 text-[12.5px] font-bold text-[#17161a]">
                {gettext("Nobody")}
              </p>
              <p class="mt-1 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
                {gettext("The lead does the work, or hands a part to one of them and gets it back.")}
              </p>
            </Components.soft>
          </div>
          <ul class="mt-4 mb-0 flex list-none flex-col gap-2 p-0 text-xs font-medium leading-[1.55] text-[#5c5a54]">
            <li :for={rule <- rules(@record)} class="flex gap-2" data-testid="team-rule-kept">
              <span class="mt-px flex-none text-[#4f4bcc]"><Components.glyph name="check" size={13} /></span>
              {rule}
            </li>
          </ul>
        </Components.card>
        <Components.card
          title={gettext("Members")}
          icon="users"
          sub={gettext("Each bot has its own account, its own limits and one team.")}
          body_class="px-0 pt-3 pb-1"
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
          <.link
            :for={bot <- @members}
            navigate={Routes.bot_path(bot.id)}
            class="mk-row flex flex-wrap items-center gap-3 border-t border-[#f0efea] px-5 py-[11px] text-inherit no-underline"
            data-testid="team-member"
            data-bot={bot.id}
          >
            <span class="min-w-0 flex-[1_1_220px]">
              <span class="block text-[13px] font-bold text-[#17161a]">
                {bot.name}
                <Components.chip :if={bot.id == @record.lead_id}>{gettext("Lead")}</Components.chip>
              </span>
              <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">{bot.job}</span>
            </span>
            <Components.level_pill level={bot.level} />
            <Components.pill entry={Words.state(bot.state)} />
            <span class="w-[70px] text-xs font-medium text-[#6f6d68]">
              {Words.holds(bot.numbers.holds)}
            </span>
            <span class={["w-[62px] text-end text-[11.5px] text-[#5c5a54]", Components.mono_font()]}>
              {Words.cost(bot.numbers.spent)}
            </span>
          </.link>
          <p :if={@members == []} class="m-0 px-5 py-4 text-xs font-medium text-[#6f6d68]">
            {gettext("No bot is in this team. It takes no work until one is.")}
          </p>
        </Components.card>
      </div>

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
              {(@record.project && @record.project.name) || gettext("The site's first project")}
            </span>
          </div>
          <div class={@line}>
            <span class="text-xs font-medium text-[#6f6d68]">{gettext("Open mail")}</span>
            <.link
              patch={Routes.team_path(@record.id, "mail")}
              class="text-[12.5px] font-bold text-[#4f4bcc] no-underline"
            >
              {Words.holds(@record.numbers.mail)}
            </.link>
          </div>
          <div class={@line}>
            <span class="text-xs font-medium text-[#6f6d68]">{gettext("Wakes today")}</span>
            <.link
              patch={Routes.team_path(@record.id, "activity")}
              class="text-[12.5px] font-bold text-[#4f4bcc] no-underline"
            >
              {@record.numbers.woke_today}
            </.link>
          </div>
        </div>
        <div class="mt-3"><Parts.budget_bar budget={of_month(@record)} /></div>
      </Components.card>
    </div>
    """
  end

  defp rules(team),
    do: [
      gettext("A handoff goes at most {$depth} deep and never in a circle.", depth: team.depth),
      gettext("One bot holds an item at a time, so nothing is answered twice."),
      gettext("The team has one budget and one level. A member can be lower, never higher."),
      gettext("The same reason twice is one wake, and the item counts how often it came."),
      stuck(team),
      gettext(
        "When a person takes a talk over, the bot is silent in it until it is given back or a day passed."
      ),
      gettext("A held team starts nothing and loses no mail.")
    ]

  defp stuck(%{stuck: :lead}),
    do:
      gettext(
        "Three wakes on one item with no answer: the bot gives the item back to the lead, and the lead asks a person."
      )

  defp stuck(_asks),
    do: gettext("Three wakes on one item with no answer: the bot stops and asks a person.")

  defp of_month(%{numbers: %{budgets: budgets}}), do: List.first(budgets)

  ## Mailbox

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def mail(assigns) do
    assigns = assign(assigns, resource: BotItem, search: MailSearch, label: @label)

    ~H"""
    <div
      class="grid grid-cols-[190px_minmax(0,1fr)_minmax(0,1.15fr)] items-start gap-4 max-[1180px]:grid-cols-[170px_minmax(0,1fr)] max-[980px]:grid-cols-1"
      data-testid="team-mail"
    >
      <div class="flex min-w-0 flex-col gap-4">
        <Components.card body_class="flex flex-col gap-0.5 p-2 max-[980px]:flex-row max-[980px]:flex-wrap">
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
            {Words.folder(folder)}
            <span class="text-[11px] font-semibold text-[#6f6d68]">{@context.folders[folder]}</span>
          </.link>
        </Components.card>
        <Components.soft class="p-3.5 text-[11.5px] font-medium leading-[1.55] text-[#6f6d68] max-[980px]:hidden">
          <div class={@label}>{gettext("How it is sorted")}</div>
          <p class="mt-2 mb-0">
            {gettext(
              "What is written to the team goes to its lead, the oldest first. A person can give an item to another bot, put it away, or answer it."
            )}
          </p>
        </Components.soft>
      </div>

      <Components.card class="min-w-0 overflow-hidden" body_class="p-0">
        <div class="flex flex-wrap items-center gap-2 p-3">
          <div
            class={[
              "relative min-w-0 flex-[1_1_160px] [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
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
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="team-mail-table"
          resource={@resource}
          current_user={@context.actor}
          url_state={@context.url_state}
        />
      </Components.card>

      <div class="min-w-0 max-[1180px]:col-span-full">
        <.item :if={@context.item} item={@context.item} context={@context} />
        <Components.card :if={is_nil(@context.item)} testid="team-item-none">
          <Components.list_state
            status={:empty}
            title={gettext("Nothing is open")}
            text={gettext("Press an item to read what was said and what can be done with it.")}
            testid="team-item-empty"
          />
        </Components.card>
      </div>
    </div>
    """
  end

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
          <p
            :if={line.text}
            class="mt-1.5 mb-0 whitespace-pre-line text-[13px] font-medium leading-[1.6] text-[#3a382f] [overflow-wrap:anywhere]"
          >
            {line.text}
          </p>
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
      <div class="mt-3.5 flex flex-wrap items-center gap-2">
        <ItemActs.buttons :if={@context.may_write?} item={@item} />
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
      |> assign(budget: budget, line: @line, days: days)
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
          <Parts.budget_bar budget={@budget} />
          <p :if={@budget} class="mt-2.5 mb-0 text-xs font-medium leading-[1.55] text-[#6f6d68]">
            {gettext(
              "Its owner is warned at {$warn}%. When it is spent, the team is held and one card in Decisions asks for more.",
              warn: @budget.warn_at
            )}
          </p>
          <p :if={is_nil(@budget)} class="mt-2.5 mb-0 text-xs font-medium text-[#6f6d68]">
            {gettext("Nothing of its own limits what it spends. The site's budget still does.")}
          </p>
          <div class="mt-4 flex flex-col">
            <div :for={bot <- @context.members} class={@line}>
              <.link
                navigate={Routes.bot_path(bot.id)}
                class="min-w-0 truncate text-[12.5px] font-bold text-[#17161a] no-underline"
              >
                {bot.name}
              </.link>
              <span class={["text-xs text-[#5c5a54]", Components.mono_font()]}>
                {Words.cost(bot.numbers.spent)}
              </span>
            </div>
          </div>
        </Components.card>
        <Components.card
          title={gettext("The last 14 days")}
          icon="chart"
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

  ## Rooms

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def rooms(assigns) do
    ~H"""
    <div data-testid="team-rooms">
      <Components.later
        icon="chat"
        title={gettext("The rooms of a chat where people reach it")}
        text={
          gettext(
            "Who may talk to it there, what it may do for each of them, and who linked their account."
          )
        }
        why={gettext("Not built yet. For now people write to it in the admin.")}
        testid="team-later-rooms"
      />
    </div>
    """
  end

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
                do: %{value: value, label: label, patch: activity_path(@record, value)}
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

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def settings(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "team-settings-form-#{assigns.context.round}")
      |> assign(:resource, BotTeam)

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="team-settings"
    >
      <Components.card
        title={gettext("Settings of the team")}
        icon="gear"
        sub={gettext("A bot is edited on its own page. These hold for the whole team.")}
      >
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
