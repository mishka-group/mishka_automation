# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Connect do
  @moduledoc """
  Where a site connects its account on a chat platform (#61, design board Connect) at
  `/admin/dashboard/automation/bots/channels/:platform/connect`, by the platform's key.

  Every word and step is the platform's own guide (`MishkaAutomation.Channels.Platform.Guide`), and
  how far it is, is the account's row (`MishkaAutomation.ChannelAccount`): a page left half way goes
  on where it was. The page opens the account being connected, else the one connected last, else it
  begins one. `?account=<id>` opens one and `?new` begins another beside those connected. Another
  of these addresses asks before it takes what was typed away. One account of a platform is being
  connected at a time, so `?new` may draw the form that is there already: what is typed counts until
  another account or step is drawn.

  What is typed goes from its gervaz form (`MishkaAutomation.Channels.Page.KeysForm`) to the platform
  and then into the sealed row, in this page's own process, which keeps it out of the log
  (`MishkaAutomationWeb.SecretPage`). A step that waits for a message ends when the message
  arrives: the page follows `MishkaAutomation.Topics.bots/1` and asks nothing again.

  A platform that is not installed is not here; a master picks a site first, since an account is
  one site's.

  ## Test ids

  `automation-channel-connect-page`, `connect-progress`, `connect-start-over`, `connect-finished`,
  `connect-open-channel`; the rest in `MishkaAutomationWeb.Channels.ConnectParts` and
  `MishkaAutomationWeb.Channels.Parts`.
  """

  use MishkaCmsCore.ExtensionLiveView, log: false

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.channel.connect")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)
  on_mount(MishkaAutomationWeb.SecretPage)

  alias MishkaAutomation.{ChannelAccount, ChannelRoom, ChannelSocket, Plugins, Scope, Topics}
  alias MishkaAutomation.Channels.Accounts
  alias MishkaAutomation.Channels.Page.KeysForm
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomation.Resources.Changes.ChannelAccountStep
  alias MishkaAutomationWeb.Channels.{ConnectParts, Parts, SocketState}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.Socket.Broadcast

  @help "connect-help"
  @rooms 20

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Connect a platform"), account: nil, busy: nil, refused: nil)
      |> assign(link: nil)
      |> stream_configure(:rooms, dom_id: &"connect-room-#{&1.id}")
      |> stream(:rooms, [])
      |> assign(room: nil, round: 0)
      |> Windows.attach(inline: ["connect-keys"])
      |> Leave.attach(params: ["account", "new"], changed?: &Windows.inline_dirty?/1)
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&Topics.bots/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"platform" => key} = params, _uri, socket) do
    {:noreply, socket |> assign(key: key) |> opened(Parts.platform(key), params)}
  end

  defp opened(%{assigns: %{key: key}} = socket, nil, _params),
    do: assign(socket, info: nil, planned: Parts.planned(key))

  defp opened(%{assigns: %{all_sites: true}} = socket, {_module, info}, _params),
    do: assign(socket, info: info)

  defp opened(%{assigns: %{current_user: user}} = socket, {module, info}, params) do
    accounts = Accounts.list(user.site_id, user)

    socket
    |> assign(info: info, module: module, host: Accounts.host(user.site_id))
    |> assign(accounts: accounts, platforms: Plugins.all(:platforms))
    |> shown(accounts |> Enum.filter(&(&1.platform == info.key)) |> chosen(params))
  end

  defp chosen(accounts, %{"account" => id}), do: Enum.find(accounts, &(&1.id == id))
  defp chosen(accounts, %{"new" => _begin}), do: connecting(accounts)

  defp chosen(accounts, _params),
    do:
      connecting(accounts) ||
        accounts |> Enum.reject(&(&1.state == :disconnected)) |> List.last()

  defp connecting(accounts), do: Enum.find(accounts, &(&1.state == :connecting))

  # With no account the page begins one once it is connected; its first paint draws the guide.
  defp shown(socket, nil) do
    if connected?(socket), do: begin(socket), else: drawn(socket, blank(socket))
  end

  defp shown(%{assigns: %{current_user: user}} = socket, account) do
    # A page reads one account; the list beside it needs no connections.
    %{socket: link} = Ash.load!(account, :socket, tenant: account.site_id, actor: user)
    socket |> assign(:link, link) |> drawn(account) |> arrive()
  end

  defp blank(%{assigns: %{current_user: %{site_id: site_id}, info: info}}),
    do: %ChannelAccount{
      site_id: site_id,
      platform: info.key,
      token: "…",
      state: :connecting,
      step: 0,
      settings: %{},
      hints: %{},
      found: %{}
    }

  defp begin(%{assigns: %{current_user: user, info: info}} = socket) do
    case Scope.create(ChannelAccount, :connect, %{platform: info.key}, user, user.site_id) do
      {:ok, account} -> socket |> drawn(account) |> listed(account)
      {:error, _refused} -> drawn(socket, blank(socket))
    end
  end

  defp drawn(%{assigns: %{module: module, host: host}} = socket, account) do
    guide = Accounts.guide(account, module, host)

    socket
    |> keep_typed(account)
    |> assign(account: account, guide: guide, way: Guide.way(guide, account.way))
    |> listing()
  end

  # Another account or step draws another form: what was typed in the one before is gone.
  defp keep_typed(%{assigns: %{account: %{id: id, step: step}}} = socket, %{id: id, step: step}),
    do: socket

  defp keep_typed(socket, _moved), do: assign(socket, :dirty_inline, MapSet.new())

  # The rooms are read when their step opens: a stream keeps no row while its list is not drawn.
  defp listing(%{assigns: %{account: account, guide: guide} = assigns} = socket) do
    wanted = if lists_rooms?(account, guide), do: account.id

    case assigns[:rooms_of] do
      ^wanted -> socket
      _other -> socket |> assign(:rooms_of, wanted) |> rooms()
    end
  end

  defp lists_rooms?(%{state: :connecting, step: step}, guide),
    do: guide.steps |> Enum.take(step + 1) |> Enum.any?(&(&1.kind == :rooms))

  defp lists_rooms?(_connected, _guide), do: true

  defp listed(socket, account) do
    update(socket, :accounts, &with_account(&1, account))
  end

  defp with_account(accounts, %{id: id} = account) do
    case Enum.find_index(accounts, &(&1.id == id)) do
      nil -> accounts ++ [account]
      at -> List.replace_at(accounts, at, account)
    end
  end

  defp rooms(%{assigns: %{rooms_of: nil}} = socket), do: socket

  defp rooms(%{assigns: %{account: account, current_user: user}} = socket) do
    rooms =
      ChannelRoom
      |> Ash.Query.for_read(:read, %{}, actor: user, tenant: account.site_id)
      |> Ash.Query.filter_input(%{account_id: %{eq: account.id}, out_at: %{is_nil: true}})
      |> Ash.Query.load(:lives_here)
      |> Ash.Query.sort(seen_at: :desc)
      |> Ash.Query.limit(@rooms)
      |> Ash.read!(page: false)

    stream(socket, :rooms, rooms, reset: true)
  end

  # A step that does itself begins when the page reaches it, after its busy line is drawn.
  defp arrive(%{assigns: %{account: account, guide: guide, busy: nil, refused: nil}} = socket) do
    if connected?(socket) and at(account, guide) == :auto and not ready?(account, guide) do
      send(self(), {:set_up, account.id, account.step})
      assign(socket, :busy, :setting_up)
    else
      socket
    end
  end

  defp arrive(socket), do: socket

  defp at(%{state: :connecting, step: step}, guide), do: guide.steps |> Enum.at(step) |> kind()
  defp at(_connected, _guide), do: nil

  defp kind(nil), do: nil
  defp kind(%{kind: kind}), do: kind

  defp ready?(account, guide),
    do: guide.steps |> Enum.at(account.step) |> ChannelAccountStep.ready?(account)

  @impl true
  def handle_event("next", _params, socket) do
    case act(socket, :next) do
      {:ok, %{assigns: %{account: %{state: :connected} = account}} = new_socket} ->
        said =
          gettext("{$name} is connected: {$account}.", name: label(socket), account: account.name)

        {:noreply, Toast.push(new_socket, :ok, said)}

      {_done, new_socket} ->
        {:noreply, new_socket}
    end
  end

  def handle_event("back", _params, socket) do
    {_done, new_socket} = act(socket, :back)
    {:noreply, new_socket}
  end

  def handle_event("set_up", _params, socket),
    do: {:noreply, socket |> assign(busy: nil, refused: nil) |> arrive()}

  def handle_event("listen", %{"way" => way}, socket) when is_binary(way) do
    # Whatever connection there was begins anew.
    case act(socket, :listen, %{way: way}) do
      {:ok, new_socket} -> {:noreply, assign(new_socket, :link, nil)}
      {_refused, new_socket} -> {:noreply, new_socket}
    end
  end

  def handle_event("room", %{"id" => id}, %{assigns: %{account: account}} = socket) do
    user = socket.assigns.current_user

    case Ash.get(ChannelRoom, id, tenant: user.site_id, actor: user, error?: false) do
      {:ok, %ChannelRoom{account_id: of} = room} when of == account.id ->
        new_socket =
          socket
          |> assign(:room, room)
          |> update(:round, &(&1 + 1))
          |> Windows.open(Parts.room_window_id())

        {:noreply, new_socket}

      _not_here ->
        {:noreply, Toast.push(socket, :warn, gettext("This room is not here any more."))}
    end
  end

  def handle_event("help", _params, socket),
    do: {:noreply, Windows.open(socket, @help, :drawer)}

  def handle_event("start_over", _params, socket) do
    confirm = [
      title: gettext("Start over with {$name}?", name: label(socket)),
      body:
        gettext(
          "What you pasted here is removed and the steps begin again. An account that is already connected is not touched. This cannot be taken back."
        ),
      tone: :warn,
      confirm_label: gettext("Start over"),
      cancel_label: gettext("Go on with it")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "begin_again")}
  end

  # A connected account is left as it is: another one begins beside it.
  def handle_event(
        "begin_again",
        _params,
        %{assigns: %{account: %{state: state}, key: key}} = socket
      )
      when state in [:connected, :paused],
      do: {:noreply, push_patch(socket, to: Routes.channel_connect_path(key) <> "?new=1")}

  def handle_event("begin_again", _params, socket) do
    case act(socket, :start_over) do
      {:ok, new_socket} ->
        said = gettext("The steps of {$name} begin again.", name: label(socket))
        {:noreply, Toast.push(new_socket, :info, said)}

      {:refused, new_socket} ->
        {:noreply, new_socket}
    end
  end

  # One step as the person. A refusal says why, and draws the account as it is now.
  defp act(%{assigns: %{account: account, current_user: user}} = socket, step, params \\ %{}) do
    case Scope.update(account, step, params, user) do
      {:ok, changed} ->
        {:ok, moved(socket, changed)}

      {:error, refused} ->
        {:refused, socket |> again() |> Toast.push(:warn, Parts.refusal(refused))}
    end
  end

  defp moved(socket, account) do
    socket
    |> assign(busy: nil, refused: nil)
    |> drawn(account)
    |> listed(account)
    |> arrive()
  end

  defp again(%{assigns: %{account: account, current_user: user}} = socket) do
    case Ash.get(ChannelAccount, account.id, actor: user, tenant: account.site_id) do
      {:ok, now} -> socket |> drawn(now) |> listed(now)
      {:error, _gone} -> socket
    end
  end

  defp label(%{assigns: %{info: info}}), do: info.label

  # A room that was told or saved comes without the name of who lives there.
  defp lived(room, %{assigns: %{current_user: user}}),
    do: Ash.load!(room, :lives_here, tenant: room.site_id, actor: user)

  @impl true
  def handle_info({:set_up, id, step}, %{assigns: %{account: %{id: id, step: step}}} = socket) do
    %{account: account, current_user: user} = socket.assigns

    case Scope.update(account, :set_up, %{}, user) do
      {:ok, changed} ->
        {:noreply, moved(socket, changed)}

      {:error, refused} ->
        {:noreply, socket |> again() |> assign(busy: nil, refused: Parts.refusal(refused))}
    end
  end

  def handle_info({:set_up, _id, _step}, socket), do: {:noreply, assign(socket, :busy, nil)}

  def handle_info({:form_saved, :create, %KeysForm{}}, socket),
    do: {:noreply, socket |> assign(refused: nil) |> again()}

  def handle_info({:form_saved, :update, %ChannelRoom{} = room}, socket) do
    new_socket =
      socket
      |> Windows.close(Parts.room_window_id())
      |> assign(:room, nil)
      |> stream_insert(:rooms, lived(room, socket))
      |> Toast.push(:ok, gettext("The room {$name} was saved.", name: Parts.room_name(room)))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, ChannelRoom}, socket),
    do: {:noreply, socket |> Windows.close(Parts.room_window_id()) |> assign(:room, nil)}

  # Another tab, the door, or the inbox moved an account of this site.
  def handle_info(
        %Broadcast{payload: %{data: %ChannelAccount{id: id} = account}},
        %{assigns: %{account: %{id: id}}} = socket
      ),
      do: {:noreply, socket |> drawn(account) |> listed(account)}

  def handle_info(
        %Broadcast{event: "socket", payload: %{data: %ChannelSocket{account_id: id} = link}},
        %{assigns: %{account: %{id: id}}} = socket
      ),
      do: {:noreply, assign(socket, :link, link)}

  def handle_info(
        %Broadcast{payload: %{data: %ChannelAccount{} = account}},
        %{assigns: %{accounts: _accounts}} = socket
      ),
      do: {:noreply, listed(socket, account)}

  def handle_info(
        %Broadcast{payload: %{data: %ChannelRoom{account_id: id} = room}},
        %{assigns: %{account: %{id: id}}} = socket
      ) do
    case room.out_at do
      nil -> {:noreply, stream_insert(socket, :rooms, lived(room, socket), at: 0)}
      _out -> {:noreply, stream_delete(socket, :rooms, room)}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(%{info: nil, planned: %{}} = assigns) do
    ~H"""
    <Parts.unbuilt
      platform={@planned}
      step={gettext("Connect {$name}", name: @planned.label)}
      page={__MODULE__}
      user={@current_user}
      nonce={assigns[:csp_nonce]}
      counts={assigns[:sidebar_counts]}
      testid="automation-channel-connect-page"
    />
    """
  end

  def render(%{info: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-channel-connect-page">
      <Parts.not_here />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-channel-connect-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        title={gettext("Connect a platform")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots"), navigate: Routes.bots_path()},
          %{label: gettext("Connect")}
        ]}
      >
        <:sub>
          {gettext(
            "A site connects its own bot account. A few short steps, and you choose how much the bot hears."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            navigate={Routes.bots_path()}
            icon="back"
            data-testid="connect-bots"
          >
            {gettext("Back to Bots")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.pick_site :if={@all_sites} />
      <Parts.switched_off
        :if={!@all_sites and not Accounts.on?(@module, @current_user.site_id)}
        label={@info.label}
        plugin={@info.plugin}
      />
      <.steps :if={@account} {assigns} />
      <Parts.room_window
        :if={@room}
        room={@room}
        roles?={Accounts.roles?(@account)}
        user={@current_user}
        round={@round}
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp steps(assigns) do
    %{account: account, guide: guide} = assigns
    count = length(guide.steps)
    finished? = account.state != :connecting

    assigns =
      assign(assigns,
        cards: cards(assigns),
        count: count,
        finished?: finished?,
        done: if(finished?, do: count, else: account.step),
        help: guide.steps |> Enum.at(account.step) |> helps()
      )

    ~H"""
    <ConnectParts.cards platforms={@cards} key={@key} />

    <div class="grid grid-cols-1 items-start gap-4 min-[1080px]:grid-cols-[minmax(0,1.35fr)_minmax(0,1fr)]">
      <Components.card body_class="px-[22px] pt-5 pb-1.5 max-[640px]:px-4" testid="connect-steps">
        <div class="flex flex-wrap items-center justify-between gap-2.5">
          <div class="min-w-0">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Connect {$name}", name: @info.label)}
            </h2>
            <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">{@guide.lead}</p>
          </div>
          <span class="flex items-center gap-2">
            <ConnectParts.progress_pill
              progress={if @finished?, do: :connected, else: {:step, @account.step + 1, @count}}
              testid="connect-progress"
            />
            <button
              :if={@done > 0}
              type="button"
              phx-click="start_over"
              class="cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-extrabold text-[#4f4bcc]"
              data-testid="connect-start-over"
            >
              {gettext("Start over")}
            </button>
          </span>
        </div>
        <progress
          value={@done}
          max={@count}
          aria-label={gettext("Steps done")}
          class={[
            "mt-3.5 block h-[5px] w-full appearance-none overflow-hidden rounded-[3px] [&::-moz-progress-bar]:rounded-[3px] [&::-webkit-progress-bar]:bg-[#eceae4] [&::-webkit-progress-value]:rounded-[3px] [&::-webkit-progress-value]:transition-all",
            if(@finished?,
              do: "[&::-moz-progress-bar]:bg-[#1f9d6b] [&::-webkit-progress-value]:bg-[#1f9d6b]",
              else: "[&::-moz-progress-bar]:bg-[#5b57d6] [&::-webkit-progress-value]:bg-[#5b57d6]"
            )
          ]}
        ></progress>
        <ol class="m-0 mt-[18px] list-none p-0">
          <ConnectParts.step
            :for={{step, index} <- Enum.with_index(@guide.steps)}
            step={step}
            index={index}
            last?={index + 1 == @count}
            account={@account}
            rooms={@streams.rooms}
            busy={@busy}
            refused={@refused}
          >
            <:form>
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id={"connect-keys-#{index}"}
                resource={KeysForm}
                current_user={@current_user}
                submit={:external}
                notify_dirty
                defaults={%{account_id: @account.id, keys: keys(step, @info)}}
              />
            </:form>
          </ConnectParts.step>
        </ol>
        <div
          :if={@finished?}
          class="mk-in mb-4 flex flex-wrap items-center gap-3 rounded-[14px] border border-[#cfe9dc] bg-[#f3f8f4] px-[15px] py-[13px]"
          data-testid="connect-finished"
        >
          <span class="flex size-9 flex-none items-center justify-center rounded-[10px] bg-[#dff1e7] text-[#177a53]">
            <Components.glyph name="check" size={18} stroke="2.4" />
          </span>
          <div class="min-w-0 flex-[1_1_260px]">
            <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("{$name} is connected", name: @info.label)}
            </div>
            <div class="mt-0.5 text-xs font-medium text-[#6f6d68]">
              {gettext("{$account}. Messages for it are kept and read from now on.",
                account: @account.name || @info.label
              )}
            </div>
            <dl class="m-0 mt-2 text-xs">
              <SocketState.fact
                account={%{@account | socket: @link}}
                way={@way}
                info={@info}
                may_connect?={false}
              />
            </dl>
          </div>
          <Components.action_button
            variant={:primary}
            navigate={Routes.channel_path(@key)}
            data-testid="connect-open-channel"
          >
            {gettext("Open the channel")}
          </Components.action_button>
          <Components.action_button navigate={Routes.bots_path()}>
            {gettext("Back to Bots")}
          </Components.action_button>
        </div>
      </Components.card>

      <div class="flex flex-col gap-4">
        <ConnectParts.hears guide={@guide} way={@way} />
        <ConnectParts.proof guide={@guide} />
        <ConnectParts.after_it key={@key} />
      </div>
    </div>

    <ConnectParts.foot guide={@guide} way={@way} />

    <Windows.drawer id="connect-help" title={gettext("Nothing arrives?")}>
      <div class="text-xs font-bold text-[#3a382f]">{gettext("What to check")}</div>
      <ul class="m-0 mt-2 flex list-none flex-col gap-2 p-0">
        <li
          :for={line <- @help}
          class="rounded-[11px] bg-[#faf9f6] px-3 py-2.5 text-[12.5px] leading-[1.5] font-medium text-[#3a382f]"
        >
          {line}
        </li>
      </ul>
      <p class="mt-3 text-xs font-medium text-[#6f6d68]">
        {gettext(
          "We keep waiting. You can leave this page: the account stays as \"connecting\" and you can continue from Bots."
        )}
      </p>
    </Windows.drawer>
    """
  end

  defp helps(nil), do: []
  defp helps(%{help: help}), do: help

  defp chosen_way(accounts) do
    case Enum.find(accounts, &(&1.state != :disconnected and &1.way)) do
      %{way: way} -> way
      nil -> nil
    end
  end

  # Each installed platform with how far this site is on it, from the one list the page read.
  defp cards(%{platforms: platforms, accounts: accounts, current_user: %{site_id: site_id}}) do
    Enum.map(platforms, fn module ->
      info = module.info()
      guide = Accounts.words(module, site_id)
      mine = Enum.filter(accounts, &(&1.platform == info.key))

      %{
        info: info,
        guide: guide,
        way: Guide.way(guide, chosen_way(mine)),
        progress: ConnectParts.progress(mine, length(guide.steps))
      }
    end)
  end

  defp keys(step, info) do
    secrets = Enum.map(info.secrets, &to_string/1)

    Enum.map(step.fields, fn field ->
      %{
        name: field.key,
        label: field.label,
        placeholder: field.placeholder,
        secret?: field.key in secrets
      }
    end)
  end
end
