# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Parts do
  @moduledoc """
  What the Bots page and one bot's page draw (#38, #59, design boards Bots and Bot).

  ## Test ids

  `bots-tiles`, `bots-tile-<teams|bots|mail|asked>`, `bots-search`, `bots-state`, `bot-window`,
  `bot-save`, `bot-talk-window`, `bot-talk-send`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotItem}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @doc "The numbers over the list. Teams are pale until they are built."
  attr(:numbers, :map, default: nil)

  def tiles(assigns) do
    ~H"""
    <div class="grid grid-cols-4 gap-3.5 max-[980px]:grid-cols-2" data-testid="bots-tiles">
      <div
        class="opacity-60"
        title={gettext("Teams are not built yet. They come after the first bots.")}
      >
        <Components.stat_tile
          label={gettext("Teams")}
          value="-"
          note={gettext("not built yet")}
          testid="bots-tile-teams"
        />
      </div>
      <Components.stat_tile
        label={gettext("Bots")}
        value={(@numbers && @numbers.bots) || "-"}
        note={gettext("{$count} awake now", count: (@numbers && @numbers.awake) || "-")}
        testid="bots-tile-bots"
      />
      <Components.stat_tile
        label={gettext("In the mailboxes")}
        value={(@numbers && @numbers.mail) || "-"}
        note={gettext("items no bot finished yet")}
        testid="bots-tile-mail"
      />
      <Components.stat_tile
        label={gettext("Asked a person today")}
        value={(@numbers && @numbers.asked) || "-"}
        note={gettext("before they went on")}
        testid="bots-tile-asked"
      />
    </div>
    """
  end

  @doc """
  The section "All bots": its search, its states and the table (`MishkaAutomationWeb.Templates.BotRows`).
  """
  attr(:user, :map, required: true)
  attr(:q, :string, default: nil)
  attr(:state, :string, required: true)
  attr(:url_state, :map, default: nil)

  def table(assigns) do
    assigns = assign(assigns, bot: Bot, search: MishkaAutomation.Bots.Search)

    ~H"""
    <Components.card class="overflow-hidden" body_class="p-0">
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3">
        <div>
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("All bots")}
          </h2>
          <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
            {(@user.site_id &&
                gettext(
                  "Every bot of this site with its state and what it holds. Press one to open it."
                )) ||
              gettext(
                "Every bot of every site with its state and what it holds. Press one to open it."
              )}
          </p>
        </div>
        <div class="flex flex-wrap items-center gap-2 max-[640px]:w-full">
          <div
            class={[
              "relative w-[230px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
              "[&_input]:h-[34px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
              "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
            ]}
            data-testid="bots-search"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="bots-search-form"
              resource={@search}
              current_user={@user}
              submit={:external}
              defaults={%{q: @q}}
            />
            <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68]">
              <Components.glyph name="search" size={14} />
            </span>
          </div>
          <Components.segmented
            options={[
              %{value: "all", label: gettext("All")},
              %{value: "awake", label: gettext("Awake")},
              %{value: "asleep", label: gettext("Asleep")},
              %{value: "held", label: gettext("Paused or archived")}
            ]}
            value={@state}
            event="state"
            param="state"
            label={gettext("Which bots")}
            testid="bots-state"
          />
        </div>
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="bots-table"
        resource={@bot}
        current_user={@user}
        url_state={@url_state}
      />
      <p class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("A bot acts under its own account, and its owner answers for it.")}
      </p>
    </Components.card>
    """
  end

  @doc "The window that makes a bot, or changes `bot`."
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:bot, :any, default: nil)
  attr(:defaults, :map, default: %{})

  def bot_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "bot-form-#{assigns.round}")
      |> assign(:resource, Bot)

    ~H"""
    <UIAdapter.window
      id="bot-window"
      icon="bot"
      title={(@bot && gettext("Edit {$name}", name: @bot.name)) || gettext("New bot")}
      sub={
        (@bot && gettext("A change takes effect on its next wake.")) ||
          gettext("One narrow job, its own limits, and a person who answers for it.")
      }
      request_close={Windows.ask_close("bot-window")}
      class="sm:w-[min(780px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        record_id={@bot && @bot.id}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {if(is_nil(@bot), do: gettext("It is asleep until something reaches it."))}
        </span>
        <Components.action_button phx-click={Windows.ask_close("bot-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="bot-save"
        >
          {(@bot && gettext("Save the bot")) || gettext("Create the bot")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc ~s(The window "Talk to <the bot>".)
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:bot, :map, required: true)

  def talk_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "bot-item-form-#{assigns.round}")
      |> assign(:resource, BotItem)

    ~H"""
    <UIAdapter.window
      id="bot-talk-window"
      icon="chat"
      title={gettext("Talk to {$name}", name: @bot.name)}
      sub={gettext("You see the answer in its mailbox and in your notifications.")}
      request_close={Windows.ask_close("bot-talk-window")}
      class="sm:w-[min(620px,calc(100vw-48px))]"
    >
      <Components.banner :if={@bot.paused_at} tone={:warn} icon="pause" testid="bot-talk-paused">
        {gettext("It is paused. Your message waits in its mailbox until it is on again.")}
      </Components.banner>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={%{bot_id: @bot.id, site_id: @bot.site_id}}
        notify_dirty
      />
      <p class="mt-3 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "Who can read it: you, and whoever may read this site's Knowledge here. Its text is sent to the bot's model."
        )}
      </p>
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("bot-talk-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="bot-talk-send"
        >
          {gettext("Send it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc "A moment as how long ago it was, with the whole time as its title."
  attr(:at, :any, required: true)

  def moment(assigns) do
    ~H"""
    <time :if={@at} datetime={DateTime.to_iso8601(@at)} title={Localized.datetime(@at)}>
      {WorkflowParts.ago(@at)}
    </time>
    """
  end
end
