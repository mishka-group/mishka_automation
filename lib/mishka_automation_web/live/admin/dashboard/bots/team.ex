# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team do
  @moduledoc """
  One team of bots (#58, design board Team) at
  `/admin/dashboard/automation/bots/teams/:id?tab=&folder=&kind=&q=&item=&result=`: how it works, its mailbox and what a
  person does with an item, its budget, its wakes and its settings. `/bots/teams` with no team leads to the
  Bots page, which lists them.

  Its tabs and buttons are parts of `automation.team` (`MishkaAutomation.Events.bot_team_page/0`) on
  `"dashboard:page_parts"`: Automation's own from `MishkaAutomation.Hooks.BotTeamPage`, and an extension adds its own the
  same way. Every write runs the record's own action as the person, so its policies decide.

    * "Pause the team" adds a hold with the person's name. The box of holds says who holds it and why, and
      a spent budget is one more, which more budget lifts.
    * Lifting another person's hold asks why.
    * Archiving cannot be taken back.

  A site admin opens their site's teams, a master any site's. Another site's team or a wrong id reads as "not here".

  Live: it follows the site's bots (`MishkaAutomation.Topics.bots/1`); a change of this team, its bots or its mail
  reads the page's facts again, once for a burst.

  ## Test ids

  `automation-team-page`, `team-not-here`, `team-state`, `team-held`, `team-hold-budget`, `team-new` (`team-new-rooms`, `team-new-bot`),
  `team-archived`,
  `team-head-<key>`, `team-menu-<add|budget|archive>`, `team-add-save`, `team-end-save`; the tabs' own in
  `MishkaAutomationWeb.Bots.TeamTabs`, the holds' in `MishkaAutomationWeb.Bots.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.team")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :team})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Bot, BotHold, BotItem, BotTeam, ChannelRoom, Scope, Topics}
  alias MishkaAutomation.Bots.{Page, Rooms}
  alias MishkaAutomation.Bots.Page.{AddForm, LeadForm, TeamEndForm}
  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomationWeb.Bots.{
    Holds,
    ItemActs,
    Levels,
    Parts,
    Rules,
    TeamRooms,
    TeamTabs,
    Words
  }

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

  @page MishkaAutomation.Events.bot_team_page()
  @names [prefix: "bi", filters: [:team, :view, :folder, :kind, :q, :result]]
  @windows %{
    edit: "team-window",
    talk: "bot-talk-window",
    add: "team-add-window",
    lead: "team-lead-window",
    archive: "team-end-window"
  }

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Team"), id: id, reader: user, params: %{}, tab: nil)
      |> assign(window: nil, lead: nil, form_round: 0, settings_round: 0, item: nil)
      |> assign(folder: "inbox", kind: "all", q: nil, result: "all", url_state: nil)
      |> assign(may_write?: Page.may_write?(user))
      |> Ask.attach()
      |> Windows.attach(inline: [TeamTabs.settings_form()], start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> Holds.attach(&load/1)
      |> ItemActs.attach("team-mail-table", &load/1)
      |> Levels.attach(&load/1)
      |> Rules.attach(&load/1)
      |> TeamRooms.attach(&load/1)
      |> attach_hook(:team_hold_undo, :handle_info, &unheld/2)
      |> load()
      |> MishkaAutomationWeb.Live.tables(&Topics.bots/1, &load/1, halt: false)

    {:ok, new_socket}
  end

  def mount(_no_team, _session, socket),
    do: {:ok, push_navigate(socket, to: Routes.bots_path())}

  defp load(%{assigns: %{reader: user, id: id}} = socket) do
    case Page.team(user, id) do
      nil ->
        assign(socket, team: nil, tabs: [], header_parts: [], facts: %{})

      team ->
        context = %{actor: user, site_id: user.site_id, record: team}

        new_socket =
          assign(socket,
            team: team,
            page_title: team.name,
            tabs: PageParts.all(@page, :tab, context),
            header_parts: PageParts.all(@page, :header_action, context)
          )

        read_tab(new_socket)
    end
  end

  # What the open tab shows beside the team: each reads its own, so a page asks only for what it draws.
  defp read_tab(%{assigns: %{team: %BotTeam{} = team, tab: tab, reader: user} = assigns} = socket) do
    facts =
      case tab do
        %{key: "overview"} ->
          %{members: Page.members(team, user), rooms: Rooms.of(team, user)}

        %{key: "rooms"} ->
          TeamRooms.facts(team, user, assigns.params["chan"])

        %{key: "mail"} ->
          %{folders: Page.folders(team, user), rooms: Rooms.of(team, user)}

        %{key: "budget"} ->
          members = Page.members(team, user)

          %{
            members: members,
            days: Page.days(team),
            changes: Page.changes(team, user),
            level: Levels.facts(team, members, user)
          }

        %{key: "activity"} ->
          %{wakes: Page.wakes(team, user)}

        _another ->
          %{}
      end

    item = open_item(assigns)
    assign(socket, facts: facts, item: item, lost: item && Page.lost(item, user))
  end

  defp read_tab(socket), do: assign(socket, facts: %{}, item: nil, lost: nil)

  defp open_item(%{tab: %{key: "mail"}, params: %{"item" => id}, reader: user, id: team_id}) do
    case Page.item(user, id) do
      %BotItem{team_id: ^team_id} = item -> item
      _another -> nil
    end
  end

  defp open_item(_assigns), do: nil

  @impl true
  def handle_params(params, uri, socket) do
    folder = Helpers.pick(params["folder"], BotItem.folders(), "inbox")
    kind = Helpers.pick(params["kind"], ~w(all question work rule handoff), "all")
    result = Helpers.pick(params["result"], ~w(all asked stopped), "all")
    q = Helpers.search_text(params["q"])
    tab = RecordPage.tab(socket.assigns.tabs, params)

    kept =
      case tab do
        %{key: "activity"} -> %{"view" => "wakes", "result" => result}
        _mail -> %{"view" => "folder", "folder" => folder, "kind" => kind, "q" => q}
      end

    kept =
      kept
      |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.put("team", socket.assigns.id)

    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab", "item", "chan"]), tab: tab)
      |> assign(folder: folder, kind: kind, q: q, result: result)
      |> assign(url_state: UrlNames.decode(kept, uri, BotItem, @names))
      |> read_tab()

    {:noreply, new_socket}
  end

  ## The buttons of the head

  @doc "Asks why, then holds it in the person's name: the `handle` of \"Pause the team\"."
  @spec hold(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def hold(%{assigns: %{team: team}} = socket, _params) do
    confirm = [
      title: gettext("Pause {$name}?", name: team.name),
      body:
        gettext(
          "This adds a hold with your name. The team starts nothing until you lift it. Mail keeps arriving and waits, and a run that is going now finishes."
        ),
      tone: :warn,
      confirm_label: gettext("Pause the team"),
      reason: [
        label: gettext("Why, shown on the hold"),
        placeholder: gettext("Until the pricing page is fixed")
      ]
    ]

    Ask.ask(socket, confirm, team, "do_hold")
  end

  @doc "Lifts the person's own hold: the `handle` of \"Lift your hold\"."
  @spec lift(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def lift(%{assigns: %{team: team, reader: user}} = socket, _params) do
    case Enum.find(team.holds, &(&1.by_id == user.id)) do
      nil -> load(socket)
      hold -> Holds.ask(socket, hold, team)
    end
  end

  @doc "Opens its form."
  @spec edit(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit(socket, _params), do: window(socket, :edit)

  @doc "Opens \"Talk to\" its lead."
  @spec talk(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def talk(%{assigns: %{team: team, reader: user}} = socket, _params) do
    case Page.bot(user, team.lead_id) do
      nil -> load(socket)
      lead -> socket |> assign(:lead, lead) |> window(:talk)
    end
  end

  defp window(%{assigns: %{may_write?: true}} = socket, which) do
    socket
    |> assign(:window, which)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@windows[which])
  end

  defp window(socket, _which), do: socket

  @impl true
  def handle_event("head_" <> key, params, %{assigns: %{team: %BotTeam{}}} = socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("add_bot", _params, %{assigns: %{team: %{archived_at: nil}}} = socket),
    do: {:noreply, window(socket, :add)}

  def handle_event("lead", _params, %{assigns: %{team: %{archived_at: nil}}} = socket),
    do: {:noreply, window(socket, :lead)}

  def handle_event("archive", _params, %{assigns: %{team: %{archived_at: nil}}} = socket),
    do: {:noreply, window(socket, :archive)}

  def handle_event("do_hold", params, %{assigns: %{team: %BotTeam{} = team}} = socket) do
    %{reader: user, may_write?: may?} = socket.assigns
    note = Helpers.search_text(params["reason"])

    new_socket =
      case may? and
             Scope.create(BotHold, :hold, %{team_id: team.id, note: note}, user, team.site_id) do
        false ->
          socket

        {:ok, hold} ->
          text = gettext("{$name} is held by you.", name: team.name)
          socket |> load() |> Toast.push(:ok, text, undo: {:bot_hold, hold.id})

        {:error, error} ->
          socket |> load() |> Toast.push(:error, Raised.refusal(error, "a hold of a team"))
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

  def handle_event("do_rest", _params, socket),
    do: {:noreply, TeamRooms.pause(socket, &load/1)}

  def handle_event("do_lift", params, socket),
    do: {:noreply, Holds.lift(socket, params, &load/1)}

  def handle_event("item_do_" <> act, params, socket),
    do: {:noreply, ItemActs.confirmed(socket, act, params, &load/1)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the page hears

  @impl true
  def handle_info(
        {:bots_q, text},
        %{assigns: %{team: %BotTeam{} = team, q: q} = assigns} = socket
      ) do
    new_socket =
      case Helpers.search_text(text) do
        ^q ->
          socket

        words ->
          push_patch(socket,
            to: TeamTabs.mail_path(team, assigns, %{"q" => words}),
            replace: true
          )
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :update, %BotTeam{name: name}}, socket) do
    new_socket =
      socket
      |> closed()
      |> settings_again()
      |> load()
      |> Toast.push(:ok, gettext("The team {$name} was saved.", name: name))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %BotItem{} = item}, socket) do
    new_socket =
      socket
      |> closed()
      |> load()
      |> Toast.push(:ok, Rules.sent(item))
      |> push_patch(to: Routes.team_path(socket.assigns.id, "mail"))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %AddForm{}}, socket),
    do:
      {:noreply,
       socket |> closed() |> load() |> Toast.push(:ok, gettext("The bot is in the team now."))}

  def handle_info({:form_saved, :create, %LeadForm{}}, socket),
    do:
      {:noreply,
       socket |> closed() |> load() |> Toast.push(:ok, gettext("The team has another lead."))}

  def handle_info({:form_saved, :create, %TeamEndForm{}}, socket),
    do:
      {:noreply,
       socket |> closed() |> load() |> Toast.push(:ok, gettext("The team was archived."))}

  def handle_info({:form_cancelled, resource}, socket)
      when resource in [BotTeam, BotItem, AddForm, LeadForm, TeamEndForm],
      do: {:noreply, closed(socket)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{data: data}} = message,
        %{assigns: %{id: id}} = socket
      ) do
    case data do
      %BotTeam{id: ^id} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      %{team_id: ^id} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      %Bot{} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      # A room that moved to another team says nothing of this one.
      %ChannelRoom{} -> {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}
      _another -> {:noreply, socket}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp closed(socket), do: Parts.closed(socket, @windows)

  # The form of the settings tab starts over with what is kept.
  defp settings_again(socket) do
    Leave.forget(TeamTabs.settings_form(socket.assigns.settings_round))
    update(socket, :settings_round, &(&1 + 1))
  end

  # The Undo of "Pause the team": the person's own hold needs no reason to go.
  defp unheld(
         {:toast_undo, {:bot_hold, id}},
         %{assigns: %{may_write?: true, reader: user}} = socket
       ) do
    with %BotHold{lifted_at: nil} = hold <- Page.hold(user, id),
         {:ok, _lifted} <- Scope.update(hold, :lift, %{}, user) do
      {:halt, socket |> load() |> Toast.push(:ok, gettext("The hold is lifted."))}
    else
      {:error, error} ->
        {:halt, socket |> load() |> Toast.push(:error, Raised.refusal(error, "a hold of a team"))}

      _lifted_or_gone ->
        {:halt, load(socket)}
    end
  end

  defp unheld(_message, socket), do: {:cont, socket}

  ## Drawing

  @impl true
  def render(%{team: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-team-page">
      <RecordPage.not_here
        title={gettext("This team is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may belong to another site, or the address may be wrong.")
          )
        }
        back={gettext("Back to Bots")}
        navigate={Routes.bots_path()}
        testid="team-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    %{team: team, tabs: tabs, params: params, reader: user} = assigns

    assigns =
      assigns
      |> assign(:site, is_nil(user.site_id) && MishkaAutomationWeb.Helpers.site_name(team))
      |> assign(:stands, Page.team_state(team))
      |> assign(:spent, Enum.find(team.numbers.budgets, &(&1.state == :held)))
      |> assign(
        :tab_links,
        RecordPage.tab_links(tabs, team, Routes.team_path(team.id), Map.take(params, ["tab"]))
      )
      |> assign(
        :context,
        assigns
        |> Map.take([:item, :lost, :folder, :kind, :q, :result, :url_state, :may_write?])
        |> Map.merge(assigns.facts)
        |> Map.merge(%{
          actor: user,
          site_id: user.site_id,
          record: team,
          dirty?: Windows.inline_dirty?(assigns),
          round: assigns.settings_round
        })
      )

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="automation-team-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.frame
        title={@team.name}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots"), navigate: Routes.bots_path()},
          %{label: Words.project(@team)},
          %{label: @team.name}
        ]}
        title_class={Components.serif_font()}
        testid="team"
      >
        <:pill>
          <Components.pill entry={Words.team(@stands)} testid="team-state" />
          <Components.level_pill level={@team.level} />
          <Components.chip>{Words.bots(@team.numbers.bots)}</Components.chip>
          <Components.site_label :if={@site} name={@site} testid="team-site" />
        </:pill>
        <:sub>{@team.job}</:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={(part.key == "talk" && :primary) || :secondary}
            class="h-10!"
            icon={part.icon}
            phx-click={"head_" <> part.key}
            data-testid={"team-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
          <RecordPage.more :if={@may_write? and is_nil(@team.archived_at)} id="team-more" icon_only>
            <button
              type="button"
              role="menuitem"
              phx-click="add_bot"
              data-testid="team-menu-add"
            >
              {gettext("Add a bot")}
            </button>
            <.link
              :if={@team.numbers.budgets != [] and SidebarMenu.opens?(@reader, "automation.trust")}
              navigate={Routes.trust_path(budget: hd(@team.numbers.budgets).id)}
              role="menuitem"
              class="no-underline"
              data-testid="team-menu-budget"
            >
              {gettext("Change the budget")}
            </.link>
            <button
              type="button"
              role="menuitem"
              class="text-[#a23a52]!"
              phx-click="archive"
              data-testid="team-menu-archive"
            >
              {gettext("Archive the team")}
            </button>
          </RecordPage.more>
        </:actions>

        <.standing
          team={@team}
          stands={@stands}
          spent={@spent}
          user={@reader}
          may_write?={@may_write?}
        />
        <RecordPage.tabs
          tabs={@tab_links}
          tab={@tab && @tab.key}
          guard={Windows.inline_dirty?(assigns)}
        />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"team-tab-" <> @tab.key}
          record={@team}
          context={@context}
        />
      </RecordPage.frame>

      <Parts.team_window :if={@window == :edit} user={@reader} round={@form_round} team={@team} />
      <Parts.talk_window
        :if={@window == :talk and @lead}
        user={@reader}
        round={@form_round}
        bot={@lead}
      />
      <Parts.form_window
        :if={@window == :add}
        id="team-add-window"
        icon="plus"
        title={gettext("Add a bot to {$name}", name: @team.name)}
        sub={gettext("What waits for it comes along.")}
        resource={AddForm}
        round={@form_round}
        user={@reader}
        defaults={%{team_id: @team.id, site_id: @team.site_id}}
        save={gettext("Add it")}
        testid="team-add-save"
      />
      <Parts.form_window
        :if={@window == :lead}
        id="team-lead-window"
        icon="users"
        title={gettext("Who leads {$name}?", name: @team.name)}
        sub={gettext("The lead gets what is written to the team.")}
        resource={LeadForm}
        round={@form_round}
        user={@reader}
        defaults={
          %{
            record_id: @team.id,
            site_id: @team.site_id,
            team_id: @team.id,
            holder_id: @team.lead_id
          }
        }
        save={gettext("Make it the lead")}
        testid="team-lead-save"
      />
      <Parts.form_window
        :if={@window == :archive}
        id="team-end-window"
        icon="trash"
        tone={:danger}
        title={gettext("Archive {$name}?", name: @team.name)}
        sub={gettext("It stops taking work. Its mail and its wakes are kept.")}
        note={gettext("This cannot be taken back.")}
        resource={TeamEndForm}
        round={@form_round}
        user={@reader}
        defaults={%{record_id: @team.id, site_id: @team.site_id, own_team_id: @team.id}}
        save={gettext("Archive the team")}
        testid="team-end-save"
      />
      <ItemActs.window act={@item_act} user={@reader} />
      <Levels.window act={@level_act} user={@reader} />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:team, :map, required: true)
  attr(:stands, :atom, required: true)
  attr(:spent, :any, required: true)
  attr(:user, :map, required: true)
  attr(:may_write?, :boolean, required: true)

  # Why it does not work now, with the button that changes it.
  defp standing(%{stands: :archived} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="lock" testid="team-archived">
      {gettext("It is archived: {$why}. It takes no more work, and this cannot be taken back.",
        why: @team.archive_note
      )}
    </Components.banner>
    """
  end

  defp standing(%{stands: :held} = assigns) do
    assigns =
      assign(assigns, :count, length(assigns.team.holds) + if(assigns.spent, do: 1, else: 0))

    ~H"""
    <section
      class="mk-in rounded-2xl border border-[#f0e1b8] bg-[#fdf9ee] px-5 py-4"
      data-testid="team-held"
    >
      <h2 class="m-0 text-[13.5px] font-bold text-[#8a5a00]">
        {gettext(
          ".input {$count :number}\n.match $count\none {{Held by 1 hold}}\n* {{Held by {$count} holds}}",
          count: @count
        )}
      </h2>
      <p class="mt-1 mb-2 text-xs font-medium leading-[1.55] text-[#6f6d68]">
        {gettext(
          "The team works again only when every hold is lifted. Mail keeps arriving and waits, and nothing wakes a held team."
        )}
      </p>
      <Parts.spent
        :if={@spent}
        budget={@spent}
        trust?={SidebarMenu.opens?(@user, "automation.trust")}
        testid="team-hold-budget"
      />
      <Parts.hold :for={hold <- @team.holds} hold={hold} user={@user} may_write?={@may_write?} />
    </section>
    """
  end

  defp standing(%{stands: :new} = assigns) do
    ~H"""
    <Components.banner tone={:info} icon="info" testid="team-new">
      {(@team.lead_id &&
          gettext("A new team: it has not started yet. Talk to its lead, and it wakes.")) ||
        gettext("A new team: it has no lead yet. Add a bot, then pick it in Settings.")}
      <:actions>
        <Components.action_button
          :if={@may_write?}
          icon="hash"
          patch={Routes.team_path(@team.id, "rooms")}
          data-testid="team-new-rooms"
        >
          {gettext("Choose its rooms")}
        </Components.action_button>
        <Components.action_button
          :if={@may_write? and is_nil(@team.lead_id)}
          icon="plus"
          phx-click="add_bot"
          data-testid="team-new-bot"
        >
          {gettext("Add a bot")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  defp standing(assigns), do: ~H""
end
