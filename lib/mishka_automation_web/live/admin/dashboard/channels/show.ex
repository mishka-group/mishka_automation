# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Show do
  @moduledoc """
  One chat platform of a site (#60, design board Channel) at
  `/admin/dashboard/automation/bots/channels/:platform`, by the platform's key.

  The site's accounts on it (`MishkaAutomation.ChannelAccount`) are listed with their state: one being
  connected goes on, a connected one is paused, turned on again or disconnected, and one that was
  disconnected is connected again. A paused account keeps what arrives and tells it once it is on.
  The rooms, the people and the log are pale with what they wait for. A platform that is only
  planned draws the empty page (`Parts.unbuilt/1`), any other that is not installed is not here; a master picks a site first, since an account is one site's.

  Live: it follows `MishkaAutomation.Topics.bots/1`, and draws a changed account from the message.

  ## Test ids

  `automation-channel-page`, `channel-connect`, `channel-add`, `channel-account`, `channel-go-on`,
  `channel-pause`, `channel-resume`, `channel-disconnect`, `channel-again`, `channel-practice`,
  `channel-later-rooms`, `channel-later-log`; the rest in `MishkaAutomationWeb.Channels.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.channel")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{ChannelAccount, Scope, Topics}
  alias MishkaAutomation.Channels.Accounts
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.Toast
  alias Phoenix.Socket.Broadcast

  @impl true
  def mount(_params, _session, %{assigns: %{current_user: user}} = socket) do
    writes = SidebarMenu.permissions("automation.channel.connect")

    new_socket =
      socket
      |> assign(:may_connect?, AccessPermissions.match?(user, %{}, permissions: writes))
      |> assign(:accounts, [])
      |> Ask.attach()
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&Topics.bots/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"platform" => key}, _uri, socket) do
    planned = Parts.planned(key)
    {title, found} = named(Parts.platform(key) || planned)

    {:noreply,
     socket
     |> assign(key: key, info: found, planned: planned, page_title: title)
     |> accounts()}
  end

  defp accounts(%{assigns: %{info: info, all_sites: all?}} = socket) when is_nil(info) or all?,
    do: socket

  defp accounts(%{assigns: %{key: key, current_user: user}} = socket),
    do:
      assign(
        socket,
        :accounts,
        user.site_id |> Accounts.list(user) |> Enum.filter(&(&1.platform == key))
      )

  defp named({_module, info}), do: {info.label, info}
  defp named(%{label: label}), do: {label, nil}
  defp named(nil), do: {gettext("Chat platform"), nil}

  @impl true
  def handle_event(event, %{"id" => id}, %{assigns: %{accounts: accounts}} = socket) do
    case Enum.find(accounts, &(&1.id == id)) do
      nil -> {:noreply, socket}
      account -> {:noreply, pressed(event, account, socket)}
    end
  end

  defp pressed("pause", account, socket),
    do:
      act(
        socket,
        account,
        :pause,
        gettext("{$name} is paused. What arrives is kept.", name: name(account))
      )

  defp pressed("resume", account, socket),
    do:
      act(
        socket,
        account,
        :resume,
        gettext("{$name} is on again. What was kept is read now.", name: name(account))
      )

  defp pressed("disconnect", account, socket) do
    confirm = [
      title: gettext("Disconnect {$name}?", name: name(account)),
      body:
        gettext(
          "Its secrets are removed at once and nothing is heard or sent any more. What waits to be read is not read. To use it again you connect it again. This cannot be taken back."
        ),
      tone: :danger,
      confirm_label: gettext("Disconnect"),
      cancel_label: gettext("Keep it")
    ]

    Ask.ask(socket, confirm, account, "do_disconnect", %{"id" => account.id})
  end

  defp pressed("do_disconnect", account, socket),
    do:
      act(socket, account, :disconnect, gettext("{$name} is disconnected.", name: name(account)))

  defp pressed("again", account, socket) do
    case Scope.update(account, :start_over, %{}, socket.assigns.current_user) do
      {:ok, _begun} ->
        push_navigate(socket,
          to: Routes.channel_connect_path(account.platform) <> "?account=" <> account.id
        )

      {:error, refused} ->
        Toast.push(socket, :warn, Parts.refusal(refused))
    end
  end

  defp pressed(_unknown, _account, socket), do: socket

  defp act(socket, account, step, said) do
    case Scope.update(account, step, %{}, socket.assigns.current_user) do
      {:ok, changed} -> socket |> put(changed) |> Toast.push(:ok, said)
      {:error, refused} -> socket |> accounts() |> Toast.push(:warn, Parts.refusal(refused))
    end
  end

  defp put(%{assigns: %{accounts: accounts}} = socket, %{id: id} = account) do
    case Enum.any?(accounts, &(&1.id == id)) do
      true ->
        assign(socket, :accounts, Enum.map(accounts, &if(&1.id == id, do: account, else: &1)))

      false ->
        assign(socket, :accounts, accounts ++ [account])
    end
  end

  defp name(%{name: nil}), do: gettext("The account")
  defp name(%{name: name}), do: name

  @impl true
  def handle_info(
        %Broadcast{payload: %{data: %ChannelAccount{platform: key} = account}},
        %{assigns: %{key: key, info: %{}, all_sites: false}} = socket
      ),
      do: {:noreply, put(socket, account)}

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(%{info: nil, planned: %{}} = assigns) do
    ~H"""
    <Parts.unbuilt
      platform={@planned}
      page={__MODULE__}
      user={@current_user}
      nonce={assigns[:csp_nonce]}
      counts={assigns[:sidebar_counts]}
      testid="automation-channel-page"
    />
    """
  end

  def render(%{info: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-channel-page">
      <Parts.not_here />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-channel-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        live_held={@live_held}
        title={@info.label}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots"), navigate: Routes.bots_path()},
          %{label: @info.label}
        ]}
      >
        <:sub>
          {gettext(
            "A site's own account on this platform: its rooms, the people who linked theirs, and what was said."
          )}
        </:sub>
        <:actions :if={@may_connect? and not @all_sites}>
          <Components.action_button
            :if={live(@accounts) != []}
            icon="link"
            disabled
            title={gettext("Linking a person to their chat account is not built yet.")}
            data-testid="channel-head-code"
          >
            {gettext("Make a link code")}
          </Components.action_button>
          <Components.action_button
            :if={match?([%{state: state}] when state in [:connected, :failing], live(@accounts))}
            icon="pause"
            phx-click="pause"
            phx-value-id={hd(live(@accounts)).id}
            data-testid="channel-head-pause"
          >
            {gettext("Pause here")}
          </Components.action_button>
          <Components.action_button
            :if={match?([_only], live(@accounts))}
            variant={:danger_outline}
            phx-click="disconnect"
            phx-value-id={hd(live(@accounts)).id}
            data-testid="channel-head-disconnect"
          >
            {gettext("Disconnect")}
          </Components.action_button>
          <Components.action_button
            :if={shown(@accounts) != []}
            variant={:primary}
            navigate={Routes.channel_connect_path(@key) <> "?new=1"}
            icon="plus"
            data-testid="channel-add"
          >
            {gettext("Add an account")}
          </Components.action_button>
          <Components.action_button
            :if={@key == "practice"}
            navigate={Routes.practice_path()}
            icon="chat"
            data-testid="channel-practice"
          >
            {gettext("Open the practice chat")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.pick_site :if={@all_sites} />
      <Components.card
        :if={!@all_sites and shown(@accounts) == []}
        body_class="p-0"
      >
        <Components.list_state
          status={:empty}
          title={gettext("No account is connected")}
          text={
            gettext("Nothing is heard from {$name} and nothing is sent there.", name: @info.label)
          }
          testid="channel-none"
        >
          <:action>
            <Components.action_button
              :if={@may_connect?}
              variant={:primary}
              navigate={Routes.channel_connect_path(@key)}
              icon="link"
              data-testid="channel-connect"
            >
              {gettext("Connect an account")}
            </Components.action_button>
          </:action>
        </Components.list_state>
      </Components.card>
      <Components.card
        :if={!@all_sites and shown(@accounts) != []}
        icon="hash"
        title={gettext("Accounts")}
        body_class="px-2 pt-3 pb-2"
        testid="channel-accounts"
      >
        <div
          :for={account <- shown(@accounts)}
          id={"channel-account-" <> account.id}
          class="flex flex-wrap items-center gap-2.5 rounded-xl px-3 py-2.5"
          data-testid="channel-account"
          data-state={account.state}
        >
          <span class="min-w-0 flex-[1_1_220px]">
            <span class="block text-[13.5px] font-bold text-[#17161a]">{name(account)}</span>
            <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">
              {account.failure || said(account)}
            </span>
          </span>
          <Parts.state_pill state={account.state} />
          <span :if={@may_connect?} class="flex flex-wrap gap-2">
            <Components.action_button
              :if={account.state == :connecting}
              navigate={Routes.channel_connect_path(@key)}
              data-testid="channel-go-on"
            >
              {gettext("Go on")}
            </Components.action_button>
            <Components.action_button
              :if={account.state in [:connected, :failing]}
              phx-click="pause"
              phx-value-id={account.id}
              data-testid="channel-pause"
            >
              {gettext("Pause")}
            </Components.action_button>
            <Components.action_button
              :if={account.state == :paused}
              phx-click="resume"
              phx-value-id={account.id}
              data-testid="channel-resume"
            >
              {gettext("Resume")}
            </Components.action_button>
            <Components.action_button
              :if={account.state != :disconnected}
              phx-click="disconnect"
              phx-value-id={account.id}
              data-testid="channel-disconnect"
            >
              {gettext("Disconnect")}
            </Components.action_button>
            <Components.action_button
              :if={account.state == :disconnected}
              phx-click="again"
              phx-value-id={account.id}
              data-testid="channel-again"
            >
              {gettext("Connect it again")}
            </Components.action_button>
          </span>
        </div>
      </Components.card>

      <div class="grid grid-cols-2 items-start gap-4 max-[980px]:grid-cols-1">
        <Parts.facts info={@info} />
        <div class="flex flex-col gap-4">
          <Components.later
            icon="hash"
            title={gettext("Rooms and people")}
            text={
              gettext(
                "The rooms the account is in, who answers there, and the people who linked their own account."
              )
            }
            why={
              gettext("Not built yet. What a chat says is kept and told to the site's plugins today.")
            }
            testid="channel-later-rooms"
          />
          <Components.later
            icon="history"
            title={gettext("The log")}
            text={gettext("What was heard, what was sent, and what did not arrive, with why.")}
            why={
              gettext("Not built yet. What a chat says is kept and told to the site's plugins today.")
            }
            testid="channel-later-log"
          />
        </div>
      </div>
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # One whose connect page was opened and nothing done is not an account yet.
  defp shown(accounts), do: Enum.reject(accounts, &(&1.state == :connecting and &1.step == 0))
  defp live(accounts), do: accounts |> shown() |> Enum.reject(&(&1.state == :disconnected))

  defp said(%{state: :connecting}), do: gettext("Its steps are not finished.")
  defp said(%{state: :connected}), do: gettext("What is meant for it is read as it arrives.")
  defp said(%{state: :paused}), do: gettext("What arrives is kept, and read when it goes on.")
  defp said(%{state: :failing}), do: gettext("The platform refuses it.")
  defp said(%{state: :disconnected}), do: gettext("Its secrets are gone. It hears nothing.")
end
