# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Show do
  @moduledoc """
  One chat platform of a site (#60, design board Channel) at
  `/admin/dashboard/automation/bots/channels/:platform`, by the platform's key.

  The site's accounts on it (`MishkaAutomation.ChannelAccount`) are listed with their state: one being
  connected goes on, a connected one is paused with a few words why, turned on again or
  disconnected, and one that was disconnected is connected again. A paused account keeps what
  arrives and tells it once it is on.

  Under them: the numbers, what was not delivered with "Send them again", the facts of each account,
  its rooms (`MishkaAutomation.Resources.Fragments.ChannelRoomAdmin`) with the form of one, and the
  messages as they pass (`MishkaAutomationWeb.Channels.Log`). The rules and the linked people are
  pale until they are built, and so are the teams.

  A platform that is only planned draws the empty page (`Parts.unbuilt/1`), any other that is not
  installed is not here; a master picks a site first, since an account is one site's.

  Live: it follows `MishkaAutomation.Topics.bots/1`. A change is one read of the accounts with their
  numbers and of the newest messages, once a second at most (`MishkaAutomationWeb.Live`); the rooms
  follow by themselves.

  ## Test ids

  `automation-channel-page`, `channel-platforms-<key>`, `channel-connect`, `channel-add`,
  `channel-account`, `channel-go-on`, `channel-pause`, `channel-resume`, `channel-disconnect`,
  `channel-again`, `channel-practice`, `channel-paused`, `channel-paused-resume`,
  `channel-later-rules`, `channel-later-people`; the rest in `MishkaAutomationWeb.Channels.Parts`,
  `MishkaAutomationWeb.Channels.Log` and `MishkaAutomationWeb.Templates.ChannelRoomRows`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.channel")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{ChannelDelivery, ChannelRoom, Plugins, Scope, Topics}
  alias MishkaAutomation.Channels.{Accounts, Passed}
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomationWeb.Channels.{Log, Parts}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, Windows}
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast

  # What a change of an account may change of the row the page holds with its numbers.
  @changes [
    :name,
    :state,
    :step,
    :way,
    :failure,
    :why,
    :paused_at,
    :ended_at,
    :connected_at,
    :heard_at,
    :updated_at
  ]
  @most_lines 300

  @impl true
  def mount(_params, _session, %{assigns: %{current_user: user}} = socket) do
    writes = SidebarMenu.permissions("automation.channel.connect")

    new_socket =
      socket
      |> assign(:may_connect?, AccessPermissions.match?(user, %{}, permissions: writes))
      |> assign(all: [], accounts: [], numbers: nil, view: "all", line: nil)
      |> assign(room: nil, room_round: 0)
      |> Windows.attach(start_over: :room_round)
      |> Toast.attach()
      |> stream_configure(:log, dom_id: &("channel-line-" <> Passed.id(&1)))
      |> stream(:log, [])
      |> MishkaAutomationWeb.Live.tables(&Topics.bots/1, &read/1, halt: false)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"platform" => key}, _uri, socket) do
    planned = Parts.planned(key)
    {title, found} = named(Parts.platform(key) || planned)

    new_socket =
      socket
      |> assign(key: key, info: found, planned: planned, page_title: title)
      |> assign(numbers: nil, view: "all", count: Passed.page(), lines: nil, line: nil)
      |> stream(:log, [], reset: true)
      |> listed()
      |> read()

    {:noreply, new_socket}
  end

  # The accounts are read once: another platform of the switch is among them.
  defp listed(%{assigns: %{info: info, all_sites: all?}} = socket) when is_nil(info) or all?,
    do: socket

  defp listed(%{assigns: %{all: [], current_user: user}} = socket),
    do: held(socket, Accounts.list(user.site_id, user))

  defp listed(%{assigns: %{all: all}} = socket), do: held(socket, all)

  defp held(%{assigns: %{key: key}} = socket, all),
    do: assign(socket, all: all, accounts: Enum.filter(all, &(&1.platform == key)))

  # Everything that moves: the accounts with their numbers, and the newest messages.
  defp read(%{assigns: %{info: info, all_sites: all?}} = socket) when is_nil(info) or all?,
    do: socket

  defp read(%{assigns: %{key: key, current_user: user, view: view, count: count}} = socket) do
    case connected?(socket) do
      true ->
        MishkaGervaz.Messages.start_async(socket, :passed, fn ->
          all = Passed.accounts(user.site_id, user)
          mine = Enum.filter(all, &(&1.platform == key))
          %{key: key, view: view, all: all, lines: Passed.list(mine, user, view, count)}
        end)

      false ->
        socket
    end
  end

  # An answer for a platform or a view the person has left meanwhile is not drawn.
  @impl true
  def handle_async(:passed, {:ok, %{key: key, view: view} = read}, socket)
      when socket.assigns.key == key and socket.assigns.view == view do
    new_socket =
      socket
      |> held(read.all)
      |> assign(:lines, length(read.lines))
      |> stream(:log, read.lines, reset: true)

    {:noreply, assign(new_socket, :numbers, Passed.numbers(new_socket.assigns.accounts))}
  end

  # What is shown stays; the next change reads it again.
  def handle_async(:passed, _left_or_failed, socket), do: {:noreply, socket}

  defp named({_module, info}), do: {info.label, info}
  defp named(%{label: label}), do: {label, nil}
  defp named(nil), do: {gettext("Chat platform"), nil}

  ## What the person presses

  @impl true
  def handle_event("log_view", %{"view" => view}, socket) do
    case view in Passed.views() do
      true -> {:noreply, socket |> assign(view: view, count: Passed.page()) |> read()}
      false -> {:noreply, socket}
    end
  end

  def handle_event("log_more", _params, socket),
    do: {:noreply, socket |> update(:count, &min(&1 + Passed.page(), @most_lines)) |> read()}

  def handle_event("line", %{"id" => id}, %{assigns: %{accounts: accounts}} = socket) do
    line = Passed.fetch(accounts, socket.assigns.current_user, id) || :gone
    {:noreply, socket |> assign(:line, line) |> Windows.open(Log.drawer_id(), :drawer)}
  end

  def handle_event("line_again", _params, %{assigns: %{line: %ChannelDelivery{} = line}} = socket) do
    case Scope.update(line, :again, %{}, socket.assigns.current_user) do
      {:ok, _queued} ->
        new_socket =
          socket
          |> Windows.close(Log.drawer_id())
          |> Toast.push(:ok, gettext("It is sent again, in its turn."))
          |> read()

        {:noreply, new_socket}

      {:error, refused} ->
        {:noreply, Toast.push(socket, :warn, Parts.refusal(refused))}
    end
  end

  def handle_event("send_again", _params, %{assigns: %{may_connect?: true}} = socket) do
    said =
      case Passed.again(socket.assigns.accounts, socket.assigns.current_user) do
        0 -> gettext("Nothing waits to be sent again.")
        count -> gettext("{$count} are sent again, each in its room's turn.", count: count)
      end

    {:noreply, socket |> Toast.push(:ok, said) |> read()}
  end

  def handle_event("rooms_retry", _params, socket) do
    send_update(Table, id: rooms_table(socket.assigns.key), gervaz_refresh: true)
    {:noreply, socket}
  end

  def handle_event("room", %{"id" => id}, %{assigns: %{may_connect?: true}} = socket) do
    user = socket.assigns.current_user

    case Ash.get(ChannelRoom, id, tenant: user.site_id, actor: user, error?: false) do
      {:ok, %ChannelRoom{} = room} ->
        new_socket =
          socket
          |> assign(:room, room)
          |> update(:room_round, &(&1 + 1))
          |> Windows.open(Parts.room_window_id())

        {:noreply, new_socket}

      _not_here ->
        {:noreply, Toast.push(socket, :warn, gettext("This room is not here any more."))}
    end
  end

  def handle_event("room", _params, socket),
    do:
      {:noreply,
       Toast.push(socket, :info, gettext("You may look at the rooms, not change them."))}

  def handle_event(event, %{"id" => id} = params, %{assigns: %{accounts: accounts}} = socket) do
    case Enum.find(accounts, &(&1.id == id)) do
      nil -> {:noreply, socket}
      account -> {:noreply, pressed(event, account, params, socket)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp pressed("pause", account, _params, socket) do
    confirm = [
      title: gettext("Pause {$name}?", name: name(account)),
      body:
        gettext(
          "Nobody is answered there until you turn it on again. Messages still arrive and are kept, so nothing is lost."
        ),
      tone: :warn,
      confirm_label: gettext("Pause here"),
      cancel_label: gettext("Keep it on"),
      reason: [
        label: gettext("Why (shown to the others)"),
        placeholder: gettext("We are moving the support channel"),
        required: false
      ]
    ]

    Ask.ask(socket, confirm, account, "do_pause", %{"id" => account.id})
  end

  defp pressed("do_pause", account, params, socket) do
    act(
      socket,
      account,
      :pause,
      %{why: why(params)},
      gettext("{$name} is paused. Messages are kept.", name: name(account)),
      undo: {:resume, account.id}
    )
  end

  defp pressed("resume", account, _params, socket), do: resume(socket, account)

  defp pressed("disconnect", account, _params, socket) do
    confirm = [
      title: gettext("Disconnect {$name}?", name: name(account)),
      body:
        gettext(
          "{$rooms} Its secret is removed from this site now, and nothing is heard or sent any more. The rooms are kept for 30 days, so connecting it again brings them back. This cannot be taken back.",
          rooms: account |> Passed.stops(socket.assigns.current_user) |> stops()
        ),
      tone: :danger,
      confirm_label: gettext("Disconnect"),
      cancel_label: gettext("Keep it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("We moved to another workspace"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, account, "do_disconnect", %{"id" => account.id})
  end

  defp pressed("do_disconnect", account, params, socket),
    do:
      act(
        socket,
        account,
        :disconnect,
        %{why: why(params)},
        gettext("{$name} is disconnected.", name: name(account))
      )

  defp pressed("again", account, _params, socket) do
    case Scope.update(account, :start_over, %{}, socket.assigns.current_user) do
      {:ok, _begun} ->
        push_navigate(socket,
          to: Routes.channel_connect_path(account.platform) <> "?account=" <> account.id
        )

      {:error, refused} ->
        Toast.push(socket, :warn, Parts.refusal(refused))
    end
  end

  defp pressed(_unknown, _account, _params, socket), do: socket

  defp resume(socket, account),
    do:
      act(
        socket,
        account,
        :resume,
        %{},
        gettext("{$name} is on again. What was kept is read now.", name: name(account))
      )

  defp why(%{"reason" => reason}) when is_binary(reason) and reason != "",
    do: String.slice(reason, 0, 300)

  defp why(_params), do: nil

  defp stops({0, _none}), do: gettext("It is in no room.")

  defp stops({count, names}) when count > length(names),
    do:
      gettext("It is in {$count} rooms, {$names} among them.",
        count: count,
        names: Enum.join(names, ", ")
      )

  defp stops({_count, names}), do: gettext("It is in {$names}.", names: Enum.join(names, ", "))

  defp act(socket, account, step, params, said, opts \\ []) do
    case Scope.update(account, step, params, socket.assigns.current_user) do
      # A read under way is older than the change, so a new one takes its place.
      {:ok, changed} -> socket |> put(changed) |> read() |> Toast.push(:ok, said, opts)
      {:error, refused} -> socket |> read() |> Toast.push(:warn, Parts.refusal(refused))
    end
  end

  defp put(%{assigns: %{all: all}} = socket, %{id: id} = changed) do
    changes = Map.take(changed, @changes)
    held(socket, Enum.map(all, &if(&1.id == id, do: struct(&1, changes), else: &1)))
  end

  defp name(account), do: Parts.account_name(account)

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :update, %ChannelRoom{} = room}, socket) do
    new_socket =
      socket
      |> Windows.close(Parts.room_window_id())
      |> assign(:room, nil)
      |> Toast.push(:ok, gettext("The room {$name} was saved.", name: Parts.room_name(room)))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, ChannelRoom}, socket),
    do: {:noreply, socket |> Windows.close(Parts.room_window_id()) |> assign(:room, nil)}

  def handle_info({:toast_undo, {:resume, id}}, %{assigns: %{accounts: accounts}} = socket) do
    case Enum.find(accounts, &(&1.id == id and &1.state == :paused)) do
      nil -> {:noreply, socket}
      account -> {:noreply, resume(socket, account)}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &read/1)}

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
      <Parts.switched_off
        :if={!@all_sites and not on?(@key, @current_user)}
        label={@info.label}
        plugin={@info.plugin}
      />
      <Components.segmented
        :if={!@all_sites and length(platforms(@all, @key)) > 1}
        options={platforms(@all, @key)}
        value={@key}
        label={gettext("Which chat platform")}
        testid="channel-platforms"
      />
      <Components.banner
        :for={account <- Enum.filter(@accounts, &(&1.state == :paused))}
        tone={:warn}
        icon="pause"
        testid="channel-paused"
      >
        <strong class="block">{gettext("{$name} is paused", name: name(account))}</strong>
        <span class="block font-medium">
          {gettext(
            "Nobody is answered here. Messages still arrive and are kept, and they are read when you turn it on again."
          )}
        </span>
        <span :if={account.why} class="block font-medium">
          {gettext("Why: {$why}", why: account.why)}
        </span>
        <:actions :if={@may_connect?}>
          <Components.action_button
            phx-click="resume"
            phx-value-id={account.id}
            icon="play"
            data-testid="channel-paused-resume"
          >
            {gettext("Turn on again")}
          </Components.action_button>
        </:actions>
      </Components.banner>
      <Parts.failed numbers={@numbers} may_write?={@may_connect?} />
      <Parts.numbers :if={!@all_sites and shown(@accounts) != []} numbers={@numbers} />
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

      <Parts.facts :if={@all_sites or shown(@accounts) == []} info={@info} />

      <div
        :if={!@all_sites and shown(@accounts) != []}
        class="grid grid-cols-[320px_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      >
        <div class="flex flex-col gap-4">
          <Parts.account_facts
            :for={account <- facts(@accounts)}
            account={account}
            way={way(account)}
            may_connect?={@may_connect?}
          />
          <Parts.facts info={@info} />
        </div>
        <Components.card class="overflow-hidden" body_class="p-0" testid="channel-rooms">
          <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3">
            <div>
              <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("Rooms")}
              </h2>
              <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
                {gettext("Each room an account is in. Press a room to change it.")}
              </p>
            </div>
            <Components.chip>{gettext("a room appears with its first message")}</Components.chip>
          </div>
          <.live_component
            module={Table}
            id={rooms_table(@key)}
            resource={ChannelRoom}
            current_user={@current_user}
            fixed_filters={%{platform: @key}}
          />
        </Components.card>
      </div>

      <div
        :if={!@all_sites and shown(@accounts) != []}
        class="grid grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      >
        <Log.log
          lines={@streams.log}
          count={@lines}
          view={@view}
          more?={is_integer(@lines) and @lines == @count and @count < 300}
          live?={Enum.any?(@accounts, &(&1.state == :connected))}
        />
        <div class="flex flex-col gap-4">
          <Components.later
            icon="shield"
            title={gettext("Who can do what here")}
            text={
              gettext(
                "Who may talk to a bot, give it work and answer a decision, and what the bots may do by themselves."
              )
            }
            why={gettext("Not built yet. Today every step a chat starts asks a person here first.")}
            testid="channel-later-rules"
          />
          <Components.later
            icon="users"
            title={gettext("Linked people")}
            text={
              gettext(
                "The people of the chat who linked their account of this site, and the codes that do it."
              )
            }
            why={gettext("Not built yet. Everybody in a chat is a guest today.")}
            testid="channel-later-people"
          />
        </div>
      </div>

      <Parts.room_window :if={@room} room={@room} user={@current_user} round={@room_round} />
      <Log.drawer line={@line} accounts={@accounts} may_write?={@may_connect?} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp on?(key, user) do
    {module, _info} = Parts.platform(key)
    Accounts.on?(module, user.site_id)
  end

  defp rooms_table(key), do: "channel-rooms-" <> key

  # The platforms this site has an account on, and the one of the page.
  defp platforms(all, key) do
    with_one = all |> shown() |> MapSet.new(& &1.platform) |> MapSet.put(key)

    for info <- Plugins.infos(:platforms), info.key in with_one do
      %{value: info.key, label: info.label, patch: Routes.channel_path(info.key)}
    end
  end

  defp facts(accounts), do: Enum.reject(live(accounts), &(&1.state == :connecting))

  defp way(account) do
    case Accounts.platform(account) do
      {:ok, platform} -> account |> Accounts.guide(platform, nil) |> Guide.way(account.way)
      :error -> nil
    end
  end

  # One whose connect page was opened and nothing done is not an account yet.
  defp shown(accounts), do: Enum.reject(accounts, &(&1.state == :connecting and &1.step == 0))
  defp live(accounts), do: accounts |> shown() |> Enum.reject(&(&1.state == :disconnected))

  defp said(%{state: :connecting}), do: gettext("Its steps are not finished.")
  defp said(%{state: :connected}), do: gettext("What is meant for it is read as it arrives.")
  defp said(%{state: :paused}), do: gettext("What arrives is kept, and read when it goes on.")
  defp said(%{state: :failing}), do: gettext("The platform refuses it.")

  defp said(%{state: :disconnected, why: why}) when is_binary(why),
    do: gettext("Its secrets are gone. Why: {$why}", why: why)

  defp said(%{state: :disconnected}), do: gettext("Its secrets are gone. It hears nothing.")
end
