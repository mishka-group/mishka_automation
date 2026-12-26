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

  `bot-overview`, `bot-words`, `bot-holds`, `bot-hold`, `bot-latest`, `bot-latest-wake`, `bot-account`,
  `bot-owner`, `bot-mail`, `bot-wakes`, `bot-wakes-<all|asked|stopped>`, `bot-uses`, `bot-tool`,
  `bot-settings`, `bot-settings-save`, `bot-settings-discard`, `bot-archive`; the items' own in `MishkaAutomationWeb.Templates.BotItems`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotItem}
  alias MishkaAutomation.Bots.{Page, Tools}
  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.Bots.{Parts, Words}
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
      |> assign(:holding, Enum.filter(latest, &(&1.state in [:waiting, :taken, :person])))
      |> assign(:woke, Enum.reject(latest, &is_nil(&1.taken_at)))
      |> assign(:runs?, Roster.owner?(assigns.context.actor))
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
            class="mt-[7px] whitespace-pre-line px-[13px] py-[11px] text-[12.5px] font-medium leading-[1.55] text-[#3a382f] [overflow-wrap:anywhere]"
            testid="bot-words"
          >
            {@record.words ||
              gettext("None was written. It has its job, and the rules every bot has.")}
          </Components.soft>
        </div>
        <div>
          <div class={@label}>{gettext("Model and persona")}</div>
          <div class="mt-[7px] flex flex-wrap gap-1.5">
            <Components.chip>
              <Components.glyph name="spark" size={11} />
              {Page.model_text(@record)}
            </Components.chip>
            <Components.chip :if={@record.persona}>
              {gettext("persona: {$persona}", persona: @record.persona)}
            </Components.chip>
          </div>
        </div>
        <div>
          <div class={@label}>{gettext("It wakes when")}</div>
          <ul class="m-0 mt-[7px] flex list-none flex-col gap-1.5 p-0 text-[12.5px] font-semibold text-[#3a382f]">
            <li class="flex items-center gap-2">
              <Components.glyph name="chat" size={14} class="text-[#4f4bcc]" />
              {gettext("a person talks to it here")}
            </li>
            <li class="flex items-center gap-2 text-[#8a877f]" data-role="later">
              <Components.glyph name="clock" size={14} />
              {gettext("a schedule, a signal or a chat reaches it: not built yet")}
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
              patch={Routes.bot_path(@record.id, "mail")}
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
              <span class="min-w-0 flex-auto truncate font-semibold text-[#3a382f]">
                {Words.writer(item, @actor)}: {item.text}
              </span>
              <Components.pill entry={Words.item(item)} />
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
              patch: Routes.bot_path(@record.id, "wakes")
            },
            %{
              value: "asked",
              label: gettext("Asked a person"),
              patch: Routes.bot_path(@record.id, "wakes") <> "&result=asked"
            },
            %{
              value: "stopped",
              label: gettext("Stopped"),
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

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def uses(assigns) do
    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="bot-uses"
    >
      <Components.card class="overflow-hidden" body_class="p-0">
        <.head
          title={gettext("Tools it may call")}
          text={gettext("No other tool answers it. You choose them in Settings.")}
        />
        <div
          :for={tool <- @record.tools}
          class="flex items-center gap-3 border-t border-[#f0efea] px-5 py-3"
          data-testid="bot-tool"
        >
          <span class="min-w-0 flex-auto">
            <span class={["block text-xs font-semibold text-[#17161a]", Components.mono_font()]}>
              {tool}
            </span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{Page.tool_label(tool)}</span>
          </span>
          <Components.chip>{gettext("Only reads, runs alone")}</Components.chip>
        </div>
        <div :if={@record.tools == []} class="border-t border-[#f0efea] px-5 py-6 text-center">
          <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("It has no tool")}</div>
          <p class="mt-1 mb-0 text-xs font-medium text-[#6f6d68]">
            {gettext("It can only think and answer. Give it a tool to let it read.")}
          </p>
        </div>
        <p class="m-0 border-t border-[#f0efea] px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            ".input {$count :number}\n.match $count\none {{There is 1 tool a bot may be given for now. The strictest rule wins: the tool's own on this site, then this.}}\n* {{There are {$count} tools a bot may be given for now. The strictest rule wins: the tool's own on this site, then this.}}",
            count: length(Tools.all())
          )}
        </p>
      </Components.card>
      <div class="flex min-w-0 flex-col gap-4">
        <Components.later
          icon="wand"
          title={gettext("Skills")}
          text={gettext("Written instructions it loads when the work calls for them.")}
          why={gettext("Not built yet.")}
          testid="bot-later-skills"
        />
        <Components.later
          icon="book"
          title={gettext("Memories it may read")}
          text={
            gettext(
              "For now it searches what its account may read: the notes shared with the whole site."
            )
          }
          why={gettext("Picking single memories is not built yet.")}
          testid="bot-later-memories"
        />
        <Components.later
          icon="chat"
          title={gettext("Where it may talk")}
          text={gettext("The rooms of a chat where people reach it.")}
          why={gettext("Not built yet. For now people talk to it here.")}
          testid="bot-later-rooms"
        />
      </div>
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def settings(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "bot-settings-form-#{assigns.context.round}")
      |> assign(:resource, Bot)

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="bot-settings"
    >
      <Components.card>
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Settings of the bot")}
        </h2>
        <p class="mt-[3px] mb-4 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "Who it is, what it may use and its limits. A change takes effect on its next wake."
          )}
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
              {(@record.archived_at &&
                  gettext("It is archived. Restore it at the top of this page.")) ||
                gettext(
                  "It never wakes again, what it is doing stops, and its account loses every right and key. Its wakes stay."
                )}
            </span>
          </span>
          <Components.action_button
            variant={:danger_outline}
            phx-click="ask_archive"
            disabled={not is_nil(@record.archived_at)}
            data-testid="bot-archive"
          >
            {gettext("Archive")}
          </Components.action_button>
        </Components.soft>
      </Components.card>
    </div>
    """
  end
end
