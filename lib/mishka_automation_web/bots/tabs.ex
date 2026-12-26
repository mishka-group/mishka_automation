# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Tabs do
  @moduledoc """
  The tabs of one bot's page (#59, design board Bot), each a `:tab` part of `automation.bot`
  (`MishkaAutomation.Hooks.BotPage`) drawn with the bot as `record` and `%{actor:, site_id:, record:,
  latest:, url_state:, round:}` as its context. What a tab names that is not built yet is pale, with what it waits
  for (`MishkaAutomationWeb.Components.later/1`).

  ## Test ids

  `bot-overview`, `bot-signal` (with `data-signal`), `bot-words`, `bot-holds`, `bot-hold`, `bot-latest`, `bot-latest-wake`, `bot-account`,
  `bot-owner`, `bot-mail`, `bot-wakes`, `bot-wakes-<all|asked|stopped>`,
  `bot-settings`, `bot-settings-save`, `bot-settings-discard`, `bot-archive`, `bot-leads`; the items' own in `MishkaAutomationWeb.Templates.BotItems`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotItem}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.Bots.{Levels, Parts, TeamTabs, Words}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}

  @label "text-[10.5px] font-bold uppercase tracking-[0.05em] text-[#6f6d68]"
  @line "flex items-center justify-between gap-2.5 border-t border-[#f0efea] py-[9px]"

  @doc "How many items it did not finish yet: the number beside Mailbox."
  @spec open_items(map()) :: non_neg_integer() | nil
  def open_items(%{numbers: %{holds: 0}}), do: nil
  def open_items(%{numbers: %{holds: count}}), do: count

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def overview(assigns) do
    latest = assigns.context.latest
    assigns = assign(assigns, label: @label, line: @line, actor: assigns.context.actor)

    assigns =
      assigns
      |> assign(:holding, Enum.filter(latest, &(&1.state in BotItem.open_states())))
      |> assign(:woke, Enum.reject(latest, &is_nil(&1.taken_at)))
      # A room of a team is its lead's to hear.
      |> assign(:heard?, is_nil(assigns.record.team_id) or not is_nil(Page.leads(assigns.record)))
      |> assign(
        :may_write?,
        Page.may_write?(assigns.context.actor) and is_nil(assigns.record.archived_at)
      )
      |> assign(:runs?, Roster.owner?(assigns.context.actor))
      |> assign(:models?, SidebarMenu.opens?(assigns.context.actor, "automation.settings"))
      |> assign(:people?, SidebarMenu.opens?(assigns.context.actor, "automation.people"))

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="bot-overview"
    >
      <Components.card body_class="flex flex-col gap-4 p-5">
        <div>
          <div class={@label}>{gettext("Its role, in its own words")}</div>
          <Components.soft
            class="mt-[7px] px-[13px] py-[11px] text-[12.5px] font-medium leading-[1.55] text-[#3a382f]"
            testid="bot-words"
          >
            <Parts.said
              text={
                @record.words ||
                  gettext("None was written. It has its job, and the rules every bot has.")
              }
              class="m-0"
            />
          </Components.soft>
        </div>
        <div>
          <div class={@label}>{gettext("Model and persona")}</div>
          <div class="mt-[7px] flex flex-wrap gap-1.5">
            <.link
              :if={@models?}
              navigate={Routes.settings_path("models")}
              class="no-underline"
              data-testid="bot-model"
            >
              <Components.chip>
                <Components.glyph name="spark" size={11} />
                {Page.model_text(@record)}
              </Components.chip>
            </.link>
            <Components.chip :if={!@models?} testid="bot-model">
              <Components.glyph name="spark" size={11} />
              {Page.model_text(@record)}
            </Components.chip>
            <Components.chip testid="bot-fallback">
              {Page.fallback_text(@record)}
            </Components.chip>
            <Components.chip :if={@record.persona}>
              {gettext("persona: {$persona}", persona: @record.persona)}
            </Components.chip>
          </div>
        </div>
        <div>
          <div class="flex items-center justify-between gap-2">
            <div class={@label}>{gettext("It wakes when")}</div>
            <Components.action_button
              :if={@may_write? and length(@record.signals) < 10}
              phx-click="give_signal"
              data-testid="bot-give-signal"
            >
              {gettext("Add a signal")}
            </Components.action_button>
          </div>
          <ul class="m-0 mt-[7px] flex list-none flex-col gap-1.5 p-0 text-[12.5px] font-semibold text-[#3a382f]">
            <li class="flex items-center gap-2">
              <.why icon="chat" />
              {gettext("a person talks to it here")}
              <.now>{waiting(@record.numbers.holds)}</.now>
            </li>
            <li :if={@record.team_id} class="flex items-center gap-2">
              <.why icon="users" />
              {gettext("another bot of its team hands it a part, or a workflow gives its team work")}
              <.now>{handed(@record)}</.now>
            </li>
            <li :if={@record.schedule} class="flex items-center gap-2" data-testid="bot-schedule">
              <.why icon="clock" />
              {Page.schedule_text(@record.schedule)}
            </li>
            <li
              :for={name <- @record.signals}
              class="flex items-center gap-2"
              data-testid="bot-signal"
              data-signal={name}
            >
              <.why icon="pulse" />
              <span class="min-w-0 [overflow-wrap:anywhere]">
                {gettext("the signal {$name} comes", name: name)}
              </span>
              <button
                :if={@may_write?}
                type="button"
                phx-click="ask_drop_signal"
                phx-value-signal={name}
                aria-label={gettext("Stop waking it on {$signal}", signal: name)}
                class="inline-flex h-5 w-5 flex-none cursor-pointer items-center justify-center rounded border-0 bg-transparent p-0 text-[#6f6d68]"
                data-testid="bot-signal-drop"
              >
                <Components.glyph name="x" size={11} />
              </button>
            </li>
            <li
              :if={@heard? and @context.rooms != []}
              class="flex items-center gap-2"
              data-testid="bot-chat"
            >
              <.why icon="hash" />
              {gettext("somebody writes to it in a room of a chat")}
              <.now>
                {gettext(
                  ".input {$count :number}\n.match $count\none {{1 room}}\n* {{{$count} rooms}}",
                  count: length(@context.rooms)
                )}
              </.now>
            </li>
            <li class="flex items-center gap-2">
              <.why icon="loop" />
              {gettext("something it waits for comes back: a part, or an item put away")}
              <.now>{gettext("when it comes")}</.now>
            </li>
          </ul>
          <div class="mt-[9px] flex flex-wrap gap-1.5">
            <Components.chip>
              {gettext("{$count} at once", count: @record.at_once)}
            </Components.chip>
            <Components.chip>
              {gettext("{$count} wakes a day", count: @record.wakes_a_day)}
            </Components.chip>
            <Components.chip>
              {gettext("{$count} minutes a run", count: @record.run_minutes)}
            </Components.chip>
          </div>
        </div>
        <Components.soft class="px-3 py-2.5 text-xs font-semibold leading-[1.55] text-[#5c5a54]">
          {gettext(
            "A bot cannot raise its own level, give itself a tool, or read a secret. It has its own account, so everything it does shows under its name."
          )}
        </Components.soft>
      </Components.card>

      <div class="flex min-w-0 flex-col gap-4">
        <Components.card>
          <div class="flex items-center justify-between gap-2.5">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("It holds now")}
            </h2>
            <.link
              patch={Routes.bot_path(@record.id, "mail")}
              class="text-xs font-bold text-[#4f4bcc] no-underline"
            >
              {gettext("The mailbox")}
            </.link>
          </div>
          <div class="mt-2.5 flex flex-col gap-1.5" data-testid="bot-holds">
            <.link
              :for={item <- @holding}
              navigate={item_path(item, @record)}
              class="mk-card flex items-center gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-[9px] text-inherit no-underline"
              data-testid="bot-hold"
            >
              <Components.chip>{Words.kind(item)}</Components.chip>
              <span class="min-w-0 flex-auto truncate text-[12.5px] font-bold text-[#17161a]">
                {item.text}
              </span>
              <Components.pill entry={Words.item(item)} />
            </.link>
            <p :if={@holding == []} class="m-0 py-1.5 text-xs font-medium text-[#6f6d68]">
              {gettext("Nothing waits for it.")}
            </p>
          </div>
          <div class="mt-3 flex flex-col">
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Answers for it")}</span>
              <.link
                :if={@people? and @record.owner_id}
                navigate={Routes.person_path(@record.owner_id)}
                class="flex items-center gap-2 text-[12.5px] font-bold text-[#17161a] no-underline"
                data-testid="bot-owner"
              >
                <Components.avatar name={Words.owner(@record)} />
                {Words.owner(@record)}
              </.link>
              <span
                :if={!(@people? and @record.owner_id)}
                class="flex items-center gap-2 text-[12.5px] font-bold text-[#17161a]"
                data-testid="bot-owner"
              >
                <Components.avatar name={Words.owner(@record)} />
                {Words.owner(@record)}
              </span>
            </div>
            <div class={@line}>
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Team")}</span>
              <.link
                :if={@record.team}
                navigate={Routes.team_path(@record.team.id)}
                class="text-[12.5px] font-bold text-[#4f4bcc] no-underline"
                data-testid="bot-team"
              >
                {@record.team.name}
              </.link>
              <span :if={is_nil(@record.team)} class="text-[12.5px] font-bold text-[#17161a]">
                {gettext("On its own")}
              </span>
            </div>
            <div class={@line} data-testid="bot-account">
              <span class="text-xs font-medium text-[#6f6d68]">{gettext("Its account")}</span>
              <span class="text-end text-[12.5px] font-bold text-[#17161a]">
                {gettext("{$name}, a bot", name: @record.name)}
                <span class="block text-[11px] font-medium text-[#6f6d68]">
                  {gettext("nobody can sign in to it")}
                </span>
              </span>
            </div>
          </div>
        </Components.card>
        <Components.card>
          <div class="flex items-center justify-between gap-2.5">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Latest wakes")}
            </h2>
            <.link
              patch={Routes.bot_path(@record.id, "wakes")}
              class="text-xs font-bold text-[#4f4bcc] no-underline"
            >
              {gettext("All its wakes")}
            </.link>
          </div>
          <div class="mt-2.5 flex flex-col" data-testid="bot-latest">
            <.link
              :for={item <- Enum.take(@woke, 4)}
              {opens(item, @record, @runs?)}
              class="mk-row flex items-center gap-2.5 border-t border-[#f0efea] px-1.5 py-2 text-xs text-inherit no-underline"
              data-testid="bot-latest-wake"
            >
              <span
                class={["size-2 flex-none rounded-full", Words.item(item).dot]}
                title={Words.item(item).label}
                role="img"
                aria-label={Words.item(item).label}
              ></span>
              <span class="min-w-0 flex-auto truncate font-semibold text-[#3a382f]">
                {Words.writer(item, @actor)}: {item.text}
              </span>
              <Components.chip>{Words.kind(item)}</Components.chip>
              <span class="flex-none text-[11px] text-[#6f6d68]"><Parts.moment at={item.taken_at} /></span>
            </.link>
            <p :if={@woke == []} class="m-0 py-1.5 text-xs font-medium text-[#6f6d68]">
              {gettext("It has never woken. It wakes when something reaches it.")}
            </p>
          </div>
        </Components.card>
      </div>
    </div>
    """
  end

  attr(:icon, :string, required: true)

  defp why(assigns) do
    ~H"""
    <span
      class="flex h-[26px] w-[26px] flex-none items-center justify-center rounded-lg bg-[#f2f1fc] text-[#4f4bcc]"
      aria-hidden="true"
    >
      <Components.glyph name={@icon} size={13} />
    </span>
    """
  end

  slot(:inner_block, required: true)

  defp now(assigns) do
    ~H"""
    <span class="ms-auto flex-none ps-2 text-[11.5px] font-medium text-[#6f6d68]">
      {render_slot(@inner_block)}
    </span>
    """
  end

  defp waiting(0), do: gettext("none now")
  defp waiting(count), do: gettext("{$count} now", count: count)

  defp handed(bot) do
    case Page.leads(bot) do
      nil -> gettext("by its lead")
      _team -> gettext("by a member")
    end
  end

  # An item opens where its thread is: in the mailbox of the team, or in the bot's own.
  defp item_path(%{team_id: nil}, bot), do: Routes.bot_path(bot.id, "mail")

  defp item_path(item, _bot) do
    TeamTabs.mail_path(
      %{id: item.team_id},
      %{folder: BotItem.folder_of(item), kind: "all", q: nil},
      %{"item" => item.id}
    )
  end

  # A wake opens its run, for whoever may read runs.
  defp opens(%{run_id: id}, _bot, true) when is_binary(id), do: [navigate: Routes.run_path(id)]
  defp opens(_item, bot, _runs?), do: [patch: Routes.bot_path(bot.id, "wakes")]

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def mail(assigns) do
    ~H"""
    <Components.card class="overflow-hidden" body_class="p-0" testid="bot-mail">
      <.head
        title={gettext("Its mailbox")}
        text={
          gettext(
            "What people wrote to it and what it answered. You see your own, and all of it if you may read the site's Knowledge."
          )
        }
      />
      <.items context={@context} />
    </Components.card>
    """
  end

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def wakes(assigns) do
    ~H"""
    <Components.card class="overflow-hidden" body_class="p-0" testid="bot-wakes">
      <.head
        title={gettext("Wakes of {$name}", name: @record.name)}
        text={gettext("Each wake is a run under its own account, with its reason.")}
      >
        <Components.segmented
          options={[
            %{
              value: "all",
              label: gettext("All"),
              count: @context.wakes["all"],
              patch: Routes.bot_path(@record.id, "wakes")
            },
            %{
              value: "asked",
              label: gettext("Asked a person"),
              count: @context.wakes["asked"],
              patch: Routes.bot_path(@record.id, "wakes") <> "&result=asked"
            },
            %{
              value: "stopped",
              label: gettext("Stopped"),
              count: @context.wakes["stopped"],
              patch: Routes.bot_path(@record.id, "wakes") <> "&result=stopped"
            }
          ]}
          value={@context.result}
          label={gettext("Which wakes")}
          testid="bot-wakes"
        />
      </.head>
      <.items context={@context} />
    </Components.card>
    """
  end

  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  slot(:inner_block)

  defp head(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
      <div>
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {@title}
        </h2>
        <p class="mt-[3px] mb-0 max-w-[640px] text-xs font-medium text-[#6f6d68]">{@text}</p>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr(:context, :map, required: true)

  defp items(assigns) do
    assigns = assign(assigns, :resource, BotItem)

    ~H"""
    <.live_component
      module={MishkaGervaz.Table.Web.Live}
      id="bot-items-table"
      resource={@resource}
      current_user={@context.actor}
      url_state={@context.url_state}
    />
    """
  end

  @doc "The id of the settings form, which starts over with each `round`; without one, what they all begin with."
  @spec settings_form(non_neg_integer() | nil) :: String.t()
  def settings_form(round \\ nil), do: "bot-settings-form-#{round}"

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def settings(assigns) do
    assigns =
      assigns
      |> assign(:form_id, settings_form(assigns.context.round))
      |> assign(:resource, Bot)
      |> assign(:leads, Page.leads(assigns.record))

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="bot-settings"
    >
      <Components.card>
        <div class="flex flex-wrap items-center justify-between gap-2.5">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Settings of the bot")}
          </h2>
          <Parts.unsaved dirty?={@context.dirty?} testid="bot-settings-dirty" />
        </div>
        <p class="mt-[3px] mb-4 text-xs font-medium text-[#6f6d68]">
          {gettext("Who it is, its level and its limits. A change takes effect on its next wake.")}
        </p>
        <p
          :if={@record.archived_at}
          class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="bot-settings-archived"
        >
          {gettext("It is archived. Restore it to change its settings.")}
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
            <Components.action_button phx-click="discard" data-testid="bot-settings-discard">
              {gettext("Discard")}
            </Components.action_button>
            <Components.action_button
              variant={:primary}
              type="submit"
              form={@form_id <> "-form"}
              data-testid="bot-settings-save"
            >
              {gettext("Save changes")}
            </Components.action_button>
          </div>
        </div>
      </Components.card>
      <div class="flex min-w-0 flex-col gap-4">
        <Levels.card
          :if={@context.level}
          record={@record}
          standing={@context.level.standing}
          user={@context.actor}
          may_write?={@context.may_write?}
        />
        <Components.card
          :if={@context.level && @context.level.moves != []}
          title={gettext("What moved its level")}
          icon="clock"
        >
          <Levels.moves moves={@context.level.moves} />
        </Components.card>
        <Components.card class="border-[#f0d5dc]!">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Danger zone")}
          </h2>
          <Components.soft class="mt-3 flex items-center gap-3 px-3 py-[11px]">
            <span class="flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {gettext("Archive this bot")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {archive_said(@record, @leads)}
                <.link
                  :if={@leads}
                  navigate={Routes.team_path(@leads.id, "settings")}
                  class="font-bold text-[#4541c4] no-underline"
                  data-testid="bot-leads"
                >
                  {gettext("Open the team")}
                </.link>
              </span>
            </span>
            <Components.action_button
              variant={:danger_outline}
              phx-click="ask_archive"
              disabled={not is_nil(@record.archived_at || @leads)}
              data-testid="bot-archive"
            >
              {gettext("Archive")}
            </Components.action_button>
          </Components.soft>
        </Components.card>
      </div>
    </div>
    """
  end

  defp archive_said(%{archived_at: %DateTime{}}, _leads),
    do: gettext("It is archived. Restore it at the top of this page.")

  defp archive_said(_bot, %{name: name}),
    do: gettext("It leads {$team}. Choose another lead first.", team: name)

  defp archive_said(_bot, nil),
    do:
      gettext(
        "It never wakes again, what it is doing stops, and its account loses every right and key. Its wakes stay."
      )
end
