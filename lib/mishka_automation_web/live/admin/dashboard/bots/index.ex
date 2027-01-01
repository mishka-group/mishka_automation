# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Index do
  @moduledoc """
  Bots (#38, design board Bots) at `/admin/dashboard/automation/bots?q=&state=`: the bots of a site, their
  teams and the chat platforms people reach them on.

  The list is `MishkaAutomation.Bot`'s gervaz table (`MishkaAutomation.Resources.Fragments.BotAdmin`), whose
  search and state stay in the address, and "New bot" its form. The teams are `MishkaAutomation.BotTeam`'s
  (`MishkaAutomation.Resources.Fragments.BotTeamAdmin`), those a person holds on top with why and the button that lifts
  the hold, and "New team" its form. The chat platforms are every one this installation has
  (`MishkaAutomation.Channels.Platform`) and the ones still planned, each a link to its page.

  Whoever only holds the channels area sees the platforms alone.

  Live: it follows `MishkaAutomation.Topics.bots/1`; a change moves its row, and the numbers are read once
  for a burst.

  ## Test ids

  `automation-bots-page`, `bots-new`, `bots-new-team`; the lists' own in `MishkaAutomationWeb.Bots.Parts`,
  `MishkaAutomationWeb.Templates.BotRows` and `MishkaAutomationWeb.Templates.BotTeamRows`, the platforms' in
  `MishkaAutomationWeb.Channels.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.bots")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Bot, BotHold, BotItem, BotTeam, Topics}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.TeamForm
  alias MishkaAutomation.Channels.Accounts
  alias MishkaAutomationWeb.Bots.{Holds, Parts}
  alias MishkaAutomationWeb.Channels.Parts, as: Platforms
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Evals.Pill
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, UrlNames, Windows}
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast

  @names [prefix: "bo", filters: [:q, :state]]
  @states ~w(all awake asleep held)
  @windows %{bot: "bot-window", team: "team-window"}

  @impl true
  def mount(_params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Bots"), reader: user, numbers: nil, url_state: nil)
      |> assign(q: nil, state: "all", form_round: 0, making: nil, holds: [], spent: [])
      |> assign(accounts: accounts(user))
      |> assign(reads?: Page.may_read?(user), may_write?: Page.may_write?(user))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> Holds.attach(&read_numbers/1)
      |> MishkaAutomationWeb.Live.tables(&Topics.bots/1, &read_numbers/1, halt: false)
      |> read_numbers()

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, uri, socket) do
    q = Helpers.search_text(params["q"])
    state = Helpers.pick(params["state"], @states, "all")

    kept =
      Map.reject(%{"q" => q, "state" => state}, fn {_key, value} -> value in [nil, "all"] end)

    {:noreply,
     assign(socket, q: q, state: state, url_state: UrlNames.decode(kept, uri, Bot, @names))}
  end

  # An account of a chat is one site's: a master on All sites is told of none.
  defp accounts(%{site_id: nil}), do: nil

  defp accounts(user) do
    case SidebarMenu.opens?(user, "automation.channel") do
      true -> Accounts.list(user.site_id, user)
      false -> []
    end
  end

  defp go(%{assigns: %{q: q, state: state}} = socket, changes) do
    %{"q" => q, "state" => state}
    |> Map.merge(changes)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", "all"] end)
    |> Enum.sort()
    |> Routes.bots_path()
    |> then(&push_patch(socket, to: &1, replace: true))
  end

  defp read_numbers(%{assigns: %{reads?: false}} = socket), do: socket

  defp read_numbers(%{assigns: %{reader: user}} = socket) do
    case connected?(socket) do
      true -> MishkaGervaz.Messages.start_async(socket, :numbers, fn -> counted(user) end)
      false -> socket
    end
  end

  defp counted(user) do
    numbers = Page.numbers(user)
    spent = Page.spent_teams(user)
    more = spent |> Enum.reject(fn {team, _budget} -> team.held end) |> length()

    %{
      holds: if(numbers.held > 0, do: Page.holds(user), else: []),
      numbers: Map.update!(numbers, :held, &(&1 + more)),
      spent: spent
    }
  end

  @impl true
  def handle_async(:numbers, {:ok, facts}, socket), do: {:noreply, assign(socket, facts)}

  # The numbers it shows stay; the next change of a bot reads them again.
  def handle_async(:numbers, {:exit, _reason}, socket), do: {:noreply, socket}

  ## What the person presses

  @impl true
  def handle_event("new_bot", _params, %{assigns: %{may_write?: true}} = socket),
    do: {:noreply, make(socket, :bot)}

  def handle_event("new_team", _params, %{assigns: %{may_write?: true}} = socket),
    do: {:noreply, make(socket, :team)}

  def handle_event("start_from", %{"key" => key}, %{assigns: %{making: which}} = socket)
      when not is_nil(which),
      do: {:noreply, socket |> assign(:start, key) |> update(:form_round, &(&1 + 1))}

  def handle_event("state", %{"state" => state}, socket) when state in @states,
    do: {:noreply, go(socket, %{"state" => state})}

  # Words that were typed stay in a gervaz form when its defaults change, so the empty value is put
  # into the box (`MishkaGervaz.Form.Web.Live.put_values/2`).
  def handle_event("clear", _params, socket) do
    MishkaGervaz.Form.Web.Live.put_values("bots-search-form", %{q: nil})
    {:noreply, push_patch(socket, to: Routes.bots_path())}
  end

  def handle_event("retry", _params, socket) do
    send_update(Table, id: "bots-table", gervaz_refresh: true)
    {:noreply, socket}
  end

  def handle_event("do_lift", params, socket),
    do: {:noreply, Holds.lift(socket, params, &read_numbers/1)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp make(socket, which) do
    socket
    |> assign(making: which, start: nil)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@windows[which])
  end

  ## What the page hears

  @impl true
  def handle_info({:bots_q, text}, socket) do
    new_socket =
      case Helpers.search_text(text) == socket.assigns.q do
        true -> socket
        false -> go(socket, %{"q" => Helpers.search_text(text)})
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %Bot{} = bot}, socket) do
    new_socket =
      socket
      |> closed()
      |> Toast.push(
        :ok,
        gettext("{$name} was made. It is asleep until you talk to it.", name: bot.name),
        navigate: Routes.bot_path(bot.id),
        link_label: gettext("Open it")
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %TeamForm{} = team}, socket) do
    new_socket =
      socket
      |> closed()
      |> Toast.push(:ok, gettext("The team {$name} was made.", name: team.name),
        navigate: Routes.team_path(team.id),
        link_label: gettext("Open it")
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, resource}, socket) when resource in [Bot, TeamForm],
    do: {:noreply, closed(socket)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: resource}} =
          message,
        socket
      )
      when resource in [Bot, BotItem, BotTeam, BotHold],
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_numbers/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp closed(%{assigns: %{making: nil}} = socket), do: socket

  defp closed(%{assigns: %{making: which}} = socket),
    do: socket |> Windows.close(@windows[which]) |> assign(:making, nil)

  @impl true
  def render(assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="automation-bots-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        live_held={@live_held}
        title={gettext("Bots")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots")}
        ]}
      >
        <:sub>
          {gettext(
            "A bot has one narrow job, its own limits and a person who answers for it. People reach it here and in a chat."
          )}
        </:sub>
        <:actions>
          <.live_component module={Pill} id="bots-evals" user={@current_user} view={{:part, :bots}} />
          <Components.action_button
            :if={@may_write?}
            icon="bot"
            class="h-10!"
            phx-click="new_bot"
            data-testid="bots-new"
          >
            {gettext("New bot")}
          </Components.action_button>
          <Components.action_button
            :if={@may_write?}
            variant={:primary}
            icon="plus"
            icon_stroke="2.2"
            phx-click="new_team"
            data-testid="bots-new-team"
          >
            {gettext("New team")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.tiles :if={@reads?} numbers={@numbers} />
      <Parts.teams
        :if={@reads?}
        user={@reader}
        holds={@holds}
        spent={@spent}
        may_write?={@may_write?}
      />
      <Parts.table
        :if={@reads?}
        user={@reader}
        q={@q}
        state={@state}
        url_state={@url_state}
        numbers={@numbers}
      />

      <Platforms.platforms user={@current_user} accounts={@accounts} />

      <Parts.bot_window
        :if={@making == :bot}
        user={@reader}
        round={@form_round}
        start={@start}
        defaults={%{site_id: @reader.site_id}}
      />
      <Parts.team_window
        :if={@making == :team}
        user={@reader}
        round={@form_round}
        start={@start}
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end
end
