# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Show do
  @moduledoc """
  One bot (#59, design board Bot) at `/admin/dashboard/automation/bots/:id?tab=&result=`: what it is, what it
  holds, its mailbox and its wakes, what it may use, and "Talk to it".

  Its tabs and buttons are parts of `automation.bot` (`MishkaAutomation.Events.bot_page/0`) on
  `"dashboard:page_parts"`: Automation's own from `MishkaAutomation.Hooks.BotPage`, and an extension adds its
  own the same way. Every write runs the bot's own action as the person, so its policies decide.

    * Pause asks why (a few words, if they like); a run that goes finishes.
    * Archive asks why and needs an answer: the bot's account loses what it holds.
    * "Move to another team" takes what waits for it along (`MishkaAutomation.Bots.Page.BotMoveForm`).
    * Edit opens the bot's form, which the Settings tab holds too, and "Talk to it" the form of an item
      of its mailbox.

  A site admin opens their site's bots, a master any site's. Another site's bot or a wrong id reads as "not
  here".

  Live: it follows the site's bots (`MishkaAutomation.Topics.bots/1`), so an answer shows as it comes. A
  change of this bot or its items reads the page's facts again, once for a burst.

  ## Test ids

  `automation-bot-page`, `bot-not-here`, `bot-state`, `bot-note`, `bot-head-<key>`, `bot-restore`,
  `bot-numbers`; the tabs' own in `MishkaAutomationWeb.Bots.Tabs`, the windows' in
  `MishkaAutomationWeb.Bots.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.bot")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :bot})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Bot, BotItem, BotRule, ChannelRoom, Scope, Topics}
  alias MishkaAutomation.Bots.{Page, Rooms}
  alias MishkaAutomation.Bots.Page.BotMoveForm
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomationWeb.Bots.{ItemActs, Levels, Parts, Rules, Tabs, Uses, Words}
  alias MishkaAutomationWeb.{Components, RecordSite, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  alias MishkaCmsCoreWeb.Live.Admin.{
    Ask,
    Leave,
    LivePage,
    PageParts,
    RecordPage,
    UrlNames,
    Windows
  }

  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.bot_page()
  @names [prefix: "bi", filters: [:bot, :view, :result]]
  @windows %{edit: "bot-window", talk: "bot-talk-window", move: "bot-move-window"}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(
        page_title: gettext("Bot"),
        id: id,
        reader: user,
        params: %{},
        uri: nil,
        tab: nil,
        level: nil
      )
      |> assign(window: nil, form_round: 0, settings_round: 0, may_write?: Page.may_write?(user))
      |> Ask.attach()
      |> Windows.attach(inline: [Tabs.settings_form()], start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> ItemActs.attach("bot-items-table", &load/1)
      |> Uses.attach(&load/1)
      |> Levels.attach(&load/1)
      |> Rules.attach(&load/1)
      |> load()
      |> MishkaAutomationWeb.Live.tables(&Topics.bots/1, &load/1, halt: false)

    {:ok, new_socket}
  end

  defp load(%{assigns: %{reader: user, id: id}} = socket) do
    case Page.bot(user, id) do
      nil ->
        assign(socket, bot: nil, tabs: [], header_parts: [], latest: [])

      bot ->
        context = %{actor: user, site_id: user.site_id, record: bot}

        new_socket =
          assign(socket,
            bot: bot,
            page_title: bot.name,
            latest: Page.latest(bot, user),
            share: Page.budget_share(bot),
            tabs: PageParts.all(@page, :tab, context),
            header_parts: PageParts.all(@page, :header_action, context)
          )

        read_tab(new_socket)
    end
  end

  # What the open tab alone shows: where it stands and what moved it, or the rooms people reach it in.
  defp read_tab(%{assigns: %{bot: %Bot{} = bot, tab: %{key: key}, reader: user}} = socket) do
    assign(socket,
      wakes: if(key == "wakes", do: Page.wakes(bot, user)),
      level: if(key == "settings", do: Levels.facts(bot, [bot], user)),
      rooms: if(key in ["overview", "uses"], do: Rooms.of(bot, user), else: [])
    )
  end

  defp read_tab(socket), do: assign(socket, level: nil, rooms: [], wakes: nil)

  @impl true
  def handle_params(params, uri, socket) do
    tab = RecordPage.tab(socket.assigns.tabs, params)
    result = Helpers.pick(params["result"], ~w(all asked stopped), "all")

    kept =
      case tab do
        %{key: "wakes"} -> %{"bot" => socket.assigns.id, "view" => "wakes", "result" => result}
        _mail -> %{"bot" => socket.assigns.id, "view" => "mail"}
      end

    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab"]), tab: tab, result: result)
      |> assign(url_state: UrlNames.decode(kept, uri, BotItem, @names))
      |> read_tab()

    {:noreply, new_socket}
  end

  ## The buttons of the head

  @doc "Asks why it is paused, then pauses it: the `handle` of the head's Pause."
  @spec pause(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def pause(%{assigns: %{bot: bot}} = socket, _params) do
    Ask.ask(
      socket,
      [
        title: gettext("Pause {$name}?", name: bot.name),
        body:
          gettext(
            "It starts nothing until it is on again. What it is doing now finishes, and new messages wait in its mailbox."
          ),
        tone: :warn,
        confirm_label: gettext("Pause it"),
        reason: [
          label: gettext("Why, for the others"),
          placeholder: gettext("Its notes are out of date")
        ]
      ],
      bot,
      "do_pause"
    )
  end

  @doc "Turns it on again: the `handle` of the head's Turn it on again."
  @spec resume(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def resume(socket, _params),
    do: act(socket, :resume, %{}, gettext("It is on again, and takes what waited for it."))

  @doc "Opens its form."
  @spec edit(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit(socket, _params), do: window(socket, :edit)

  @doc ~s(Opens "Talk to it".)
  @spec talk(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def talk(socket, _params), do: window(socket, :talk)

  @doc "Opens \"Move to another team\", or says why it stays: a bot that leads its team goes nowhere."
  @spec move(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def move(%{assigns: %{bot: bot}} = socket, _params) do
    case Page.leads(bot) do
      nil -> window(socket, :move)
      team -> stays(socket, bot, team)
    end
  end

  defp stays(socket, bot, team) do
    Toast.push(
      socket,
      :warn,
      gettext("{$bot} leads {$team}. Choose another lead on the Settings tab of the team first.",
        bot: bot.name,
        team: team.name
      )
    )
  end

  defp window(socket, which) do
    socket
    |> assign(:window, which)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@windows[which])
  end

  @impl true
  def handle_event("head_" <> key, params, %{assigns: %{bot: %Bot{}}} = socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("do_pause", params, %{assigns: %{bot: %Bot{}}} = socket),
    do:
      {:noreply,
       act(socket, :pause, %{pause_note: why(params["reason"])}, gettext("It is paused."))}

  def handle_event("ask_archive", _params, %{assigns: %{bot: %Bot{} = bot}} = socket) do
    confirm = [
      title: gettext("Archive {$name}?", name: bot.name),
      body:
        gettext(
          "It never wakes again. What it is doing now is stopped, what waits for it ends without an answer, and its account loses every right and key it has. Its wakes stay, and you can restore it."
        ),
      tone: :danger,
      confirm_label: gettext("Archive it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Another bot does this job now"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, bot, "do_archive")}
  end

  def handle_event("do_archive", params, %{assigns: %{bot: %Bot{}}} = socket) do
    new_socket =
      case why(params["reason"]) do
        nil -> Toast.push(socket, :error, gettext("Say why it is archived."))
        why -> act(socket, :archive, %{archive_note: why}, gettext("It is archived."))
      end

    {:noreply, new_socket}
  end

  def handle_event("discard", _params, socket) do
    new_socket =
      socket
      |> settings_again()
      |> Toast.push(:info, gettext("Your changes were discarded."))

    {:noreply, new_socket}
  end

  def handle_event("restore", _params, %{assigns: %{bot: %Bot{}}} = socket),
    do:
      {:noreply,
       act(socket, :restore, %{}, gettext("It is back, asleep. Its keys stay revoked."))}

  def handle_event("item_do_" <> act, params, socket),
    do: {:noreply, ItemActs.confirmed(socket, act, params, &load/1)}

  def handle_event("do_take_tool", params, %{assigns: %{bot: %Bot{}}} = socket),
    do: {:noreply, Uses.take(socket, params, &load/1)}

  def handle_event("do_drop_" <> what, params, %{assigns: %{bot: %Bot{}}} = socket)
      when what in ["skill", "memory", "signal"],
      do: {:noreply, Uses.drop(socket, params, &load/1)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp act(%{assigns: %{may_write?: false}} = socket, _action, _params, _done), do: socket

  defp act(%{assigns: %{bot: bot, reader: user}} = socket, action, params, done) do
    case written(bot, action, params, user) do
      {:ok, _bot} ->
        socket |> load() |> Toast.push(:ok, done)

      {:error, error} ->
        socket |> load() |> Toast.push(:error, Raised.refusal(error, "a change of a bot"))
    end
  end

  defp written(bot, :archive, params, user), do: Scope.archive(bot, params, user)
  defp written(bot, action, params, user), do: Scope.update(bot, action, params, user)

  defp why(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      words -> String.slice(words, 0, 200)
    end
  end

  defp why(_none), do: nil

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :update, %Bot{name: name}}, socket) do
    new_socket =
      socket
      |> closed()
      |> settings_again()
      |> load()
      |> Toast.push(:ok, gettext("{$name} was saved. Its next wake uses it.", name: name))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %BotItem{} = item}, socket) do
    new_socket =
      socket
      |> closed()
      |> load()
      |> Toast.push(:ok, Rules.sent(item))
      |> push_patch(to: Routes.bot_path(socket.assigns.id, "mail"))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %BotMoveForm{}}, socket),
    do: {:noreply, socket |> closed() |> load() |> Toast.push(:ok, gettext("It was moved."))}

  def handle_info({:form_cancelled, resource}, socket)
      when resource in [Bot, BotItem, BotMoveForm],
      do: {:noreply, closed(socket)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{data: data}} = message,
        %{assigns: %{id: id}} = socket
      ) do
    case data do
      %Bot{id: ^id} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      %BotItem{bot_id: ^id} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      %BotRule{} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      %ChannelRoom{} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      _another -> {:noreply, socket}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp closed(socket), do: Parts.closed(socket, @windows)

  # The form of the settings tab starts over with what is kept.
  defp settings_again(socket) do
    Leave.forget(Tabs.settings_form(socket.assigns.settings_round))
    update(socket, :settings_round, &(&1 + 1))
  end

  ## Drawing

  @impl true
  def render(%{bot: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-bot-page">
      <RecordPage.not_here
        title={gettext("This bot is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may belong to another site, or the address may be wrong.")
          )
        }
        back={gettext("Back to Bots")}
        navigate={Routes.bots_path()}
        testid="bot-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    %{bot: bot, tabs: tabs, params: params} = assigns

    assigns =
      assigns
      |> assign(
        :site,
        is_nil(assigns.reader.site_id) && MishkaAutomationWeb.Helpers.site_name(bot)
      )
      |> assign(:tab_links, RecordPage.tab_links(tabs, bot, Routes.bot_path(bot.id), params))
      |> assign(:context, %{
        actor: assigns.reader,
        site_id: assigns.reader.site_id,
        record: bot,
        latest: assigns.latest,
        level: assigns.level,
        rooms: assigns.rooms,
        may_write?: assigns.may_write?,
        result: assigns.result,
        wakes: assigns.wakes,
        url_state: assigns.url_state,
        dirty?: Windows.inline_dirty?(assigns),
        round: assigns.settings_round
      })

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="automation-bot-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.frame
        title={@bot.name}
        trail={
          [
            %{label: gettext("Automation"), navigate: Routes.overview_path()},
            %{label: gettext("Bots"), navigate: Routes.bots_path()}
          ] ++ of_team(@bot.team) ++ [%{label: @bot.name}]
        }
        title_class={Components.serif_font()}
        testid="bot"
      >
        <:pill>
          <Components.pill entry={Words.place(@bot)} testid="bot-role" />
          <Components.pill entry={Words.state(@bot.state)} testid="bot-state" />
          <Components.level_pill level={@bot.level} />
          <Components.site_label :if={@site} name={@site} testid="bot-site" />
        </:pill>
        <:sub>{@bot.job}</:sub>
        <:actions>
          <.head_part :for={part <- @header_parts} part={part} />
        </:actions>

        <.note bot={@bot} may_write?={@may_write?} />
        <.numbers bot={@bot} share={@share} user={@reader} />
        <RecordPage.tabs
          tabs={@tab_links}
          tab={@tab && @tab.key}
          guard={Windows.inline_dirty?(assigns)}
        />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"bot-tab-" <> @tab.key}
          record={@bot}
          context={@context}
        />
      </RecordPage.frame>

      <Parts.bot_window :if={@window == :edit} user={@reader} round={@form_round} bot={@bot} />
      <Parts.talk_window :if={@window == :talk} user={@reader} round={@form_round} bot={@bot} />
      <Parts.form_window
        :if={@window == :move}
        id="bot-move-window"
        icon="swap"
        title={gettext("Move {$name} to a team", name: @bot.name)}
        sub={gettext("A bot is in one team, or on its own.")}
        resource={BotMoveForm}
        round={@form_round}
        user={@reader}
        defaults={%{record_id: @bot.id, site_id: @bot.site_id, own_team_id: @bot.team_id}}
        save={gettext("Move it")}
        testid="bot-move-save"
      />
      <ItemActs.window act={@item_act} user={@reader} />
      <Levels.window act={@level_act} user={@reader} />
      <Uses.window gives={@gives} bot={@bot} user={@reader} />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp of_team(nil), do: []
  defp of_team(team), do: [%{label: team.name, navigate: Routes.team_path(team.id)}]

  attr(:part, :map, required: true)

  defp head_part(assigns) do
    ~H"""
    <Components.action_button
      variant={(@part.key == "talk" && :primary) || :secondary}
      class="h-10!"
      icon={@part.icon}
      phx-click={"head_" <> @part.key}
      data-testid={"bot-head-" <> @part.key}
    >
      {Gettext.dgettext(MishkaCmsCore.Gettext, "default", @part.label)}
    </Components.action_button>
    """
  end

  attr(:bot, :map, required: true)
  attr(:may_write?, :boolean, required: true)

  defp note(%{bot: %{archived_at: %DateTime{}}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="lock" testid="bot-note">
      {gettext("It is archived: {$why}. It never wakes, and its account holds nothing.",
        why: @bot.archive_note
      )}
      <:actions>
        <Components.action_button
          :if={@may_write?}
          icon="undo"
          phx-click="restore"
          data-testid="bot-restore"
        >
          {gettext("Restore it")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  defp note(%{bot: %{paused_at: %DateTime{}}} = assigns) do
    ~H"""
    <Components.banner tone={:warn} icon="pause" testid="bot-note">
      {(@bot.pause_note &&
          gettext("It is paused: {$why}. What reaches it waits in its mailbox.", why: @bot.pause_note)) ||
        gettext("It is paused. What reaches it waits in its mailbox.")}
    </Components.banner>
    """
  end

  defp note(%{bot: %{state: :held, team: %{} = team}} = assigns) do
    assigns = assign(assigns, :team, team)

    ~H"""
    <Components.banner tone={:warn} icon="pause" testid="bot-note">
      {gettext("Its team {$team} is held, so it starts nothing. What reaches it waits.",
        team: @team.name
      )}
      <:actions>
        <Components.action_button
          navigate={Routes.team_path(@team.id)}
          data-testid="bot-note-team"
        >
          {gettext("Open the team")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  defp note(assigns), do: ~H""

  defp level(1), do: gettext("asks before each wake and tool")
  defp level(_two), do: gettext("reads alone")

  defp of_budget(nil), do: gettext("what its wakes cost")
  defp of_budget(share), do: gettext("{$share}% of the team's budget", share: share)

  attr(:bot, :map, required: true)
  attr(:share, :any, required: true)
  attr(:user, :map, required: true)

  # Each number opens what it counts, for whoever may open that page.
  defp numbers(assigns) do
    ~H"""
    <div
      class="grid grid-cols-5 gap-3 max-[980px]:grid-cols-3 max-[640px]:grid-cols-2"
      data-testid="bot-numbers"
    >
      <Components.stat_tile
        label={gettext("Wakes today")}
        tone={:ok}
        value={@bot.numbers.woke_today}
        note={gettext("of {$most} a day", most: @bot.wakes_a_day)}
        navigate={Routes.bot_path(@bot.id, "wakes")}
        testid="bot-number-wakes"
      />
      <Components.stat_tile
        label={gettext("Asked a person")}
        tone={:warn}
        value={@bot.numbers.asked_today}
        note={gettext("today")}
        navigate={Routes.bot_path(@bot.id, "wakes") <> "&result=asked"}
        testid="bot-number-asked"
      />
      <Components.stat_tile
        label={gettext("Holds now")}
        tone={:blue}
        value={@bot.numbers.holds}
        note={gettext("items it did not finish yet")}
        navigate={Routes.bot_path(@bot.id, "mail")}
        testid="bot-number-holds"
      />
      <Components.stat_tile
        label={gettext("Spend this month")}
        tone={:info}
        value={Words.cost(@bot.numbers.spent)}
        note={of_budget(@share)}
        navigate={@bot.team_id && Routes.team_path(@bot.team_id, "budget")}
        testid="bot-number-spend"
      />
      <Components.stat_tile
        label={gettext("Level")}
        tone={:mute}
        value={"L#{@bot.level}"}
        note={level(@bot.level)}
        navigate={if SidebarMenu.opens?(@user, "automation.trust"), do: Routes.trust_path()}
        testid="bot-number-level"
      />
    </div>
    """
  end
end
