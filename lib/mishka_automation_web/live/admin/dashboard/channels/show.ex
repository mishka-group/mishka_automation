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
  messages as they pass (`MishkaAutomationWeb.Channels.Log`), who of the chat may do what, the people
  who linked their account and the code that does it (`MishkaAutomationWeb.Channels.PeopleParts`,
  `MishkaAutomation.Resources.Fragments.ChannelIdentityAdmin`). The teams are pale until they are built.

  A platform that is only planned draws the empty page (`Parts.unbuilt/1`), any other that is not
  installed is not here; a master picks a site first, since an account is one site's.

  Live: it follows `MishkaAutomation.Topics.bots/1` and `Topics.cards/1`. A change is one read of the accounts with their
  numbers and of the newest messages, once a second at most (`MishkaAutomationWeb.Live`); the rooms
  follow by themselves.

  ## Test ids

  `automation-channel-page`, `channel-platforms-<key>`, `channel-connect`, `channel-add`,
  `channel-account`, `channel-go-on`, `channel-pause`, `channel-resume`, `channel-disconnect`,
  `channel-again`, `channel-practice`, `channel-paused`, `channel-paused-resume`,
  `channel-head-code`, `channel-people`, `channel-codes`; the rest in `MishkaAutomationWeb.Channels.Parts`,
  `MishkaAutomationWeb.Channels.PeopleParts`, `MishkaAutomationWeb.Channels.Log`,
  `MishkaAutomationWeb.Templates.ChannelRoomRows`, `MishkaAutomationWeb.Templates.ChannelCodeRows` and
  `MishkaAutomationWeb.Templates.ChannelPeopleRows`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.channel")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{
    ChannelDelivery,
    ChannelIdentity,
    ChannelLinkCode,
    ChannelRoom,
    Plugins,
    Scope,
    Topics
  }

  alias MishkaAutomation.Channels.{Accounts, Passed, Rules}
  alias MishkaAutomation.Channels.Page.RolesForm
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomationWeb.Channels.{Log, Parts, PeopleParts}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter, Undo}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, Windows}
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
    :rules,
    :keep_days,
    :updated_at
  ]
  @most_lines 300
  # The roles are picked in their window, not typed.
  @rules Enum.map(Rules.names() -- [:roles], &to_string/1) ++ ["keep_days"]

  @impl true
  def mount(_params, _session, %{assigns: %{current_user: user}} = socket) do
    writes = SidebarMenu.permissions("automation.channel.connect")
    decides = SidebarMenu.permissions("automation.decisions")

    new_socket =
      socket
      |> assign(:may_connect?, AccessPermissions.match?(user, %{}, permissions: writes))
      |> assign(:may_bots?, SidebarMenu.opens?(user, "automation.bot"))
      |> assign(:may_decide?, AccessPermissions.match?(user, %{}, permissions: decides))
      |> assign(all: [], accounts: [], numbers: nil, view: "all", line: nil)
      |> assign(room: nil, round: 0, code?: false, made: nil, roles: nil)
      |> Windows.attach(start_over: :round)
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> stream_configure(:log, dom_id: &("channel-line-" <> Passed.id(&1)))
      |> stream(:log, [])
      |> MishkaAutomationWeb.Live.tables(&topics/1, &read/1, halt: false)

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

  # What a person looks at first is in the log too, so an answered card leaves it.
  defp topics(site_id), do: Topics.bots(site_id) ++ Topics.cards(site_id)

  # The accounts are read once: another platform of the switch is among them.
  defp listed(%{assigns: %{info: info, all_sites: all?}} = socket) when is_nil(info) or all?,
    do: socket

  defp listed(%{assigns: %{all: [], current_user: user}} = socket),
    do: held(socket, Accounts.list(user.site_id, user))

  defp listed(%{assigns: %{all: all}} = socket), do: held(socket, all)

  # A room says how it answers by the rules of its account, and it and a linked person whether that is on, so
  # their tables are read again with it.
  defp held(%{assigns: %{key: key, accounts: before}} = socket, all) do
    accounts = Enum.filter(all, &(&1.platform == key))
    was = Map.new(before, &{&1.id, {&1.rules, &1.state}})

    if Enum.any?(accounts, &(Map.get(was, &1.id, {&1.rules, &1.state}) != {&1.rules, &1.state})) do
      for table <- [rooms_table(key), people_table(key)],
          do: send_update(Table, id: table, gervaz_refresh: true)
    end

    assign(socket, all: all, accounts: accounts)
  end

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

  def handle_async(:roles, {:ok, {id, there}}, %{assigns: %{roles: %{id: id} = roles}} = socket),
    do: {:noreply, assign(socket, :roles, %{roles | there: there})}

  def handle_async(:roles, {:exit, _failed}, %{assigns: %{roles: %{} = roles}} = socket) do
    said = gettext("The roles could not be read. Try again in a minute.")
    {:noreply, assign(socket, :roles, %{roles | there: {:error, said}})}
  end

  def handle_async(:roles, _another, socket), do: {:noreply, socket}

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
          |> update(:round, &(&1 + 1))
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

  def handle_event("code", _params, %{assigns: %{accounts: accounts}} = socket) do
    case live(accounts) do
      [] ->
        {:noreply, socket}

      _some ->
        new_socket =
          socket
          |> assign(code?: true, made: nil)
          |> update(:round, &(&1 + 1))
          |> Windows.open(PeopleParts.window_id())

        {:noreply, new_socket}
    end
  end

  def handle_event("rule", %{"account" => id} = params, socket) do
    case Enum.find(socket.assigns.accounts, &(&1.id == id)) do
      nil -> {:noreply, socket}
      account -> {:noreply, ruled(socket, account, picked(params))}
    end
  end

  def handle_event("roles", %{"id" => id}, %{assigns: %{may_connect?: true}} = socket) do
    with %{} = account <- Enum.find(socket.assigns.accounts, &(&1.id == id)),
         true <- Accounts.roles?(account) do
      {:noreply, pick_roles(socket, account)}
    else
      _none -> {:noreply, socket}
    end
  end

  def handle_event("people_retry", _params, socket) do
    send_update(Table, id: people_table(socket.assigns.key), gervaz_refresh: true)
    {:noreply, socket}
  end

  def handle_event("codes_retry", _params, socket) do
    send_update(Table, id: codes_table(socket.assigns.key), gervaz_refresh: true)
    {:noreply, socket}
  end

  def handle_event("end_code", %{"id" => id}, socket) do
    case row(socket, ChannelLinkCode, id) do
      nil ->
        {:noreply, Toast.push(socket, :warn, gettext("This code does not wait any more."))}

      code ->
        confirm = [
          title: gettext("End this code?"),
          body:
            gettext(
              "Nobody can link an account with it any more. Who is linked already stays linked. This cannot be taken back, but you can make a new code at any time."
            ),
          tone: :danger,
          confirm_label: gettext("End it"),
          cancel_label: gettext("Keep it")
        ]

        {:noreply, Ask.ask(socket, confirm, code, "do_end_code", %{"id" => code.id})}
    end
  end

  def handle_event("do_end_code", %{"id" => id}, socket) do
    with %ChannelLinkCode{} = code <- row(socket, ChannelLinkCode, id),
         :ok <- Scope.destroy(code, :take_back, socket.assigns.current_user) do
      {:noreply, Toast.push(socket, :ok, gettext("The code does not work any more."))}
    else
      nil -> {:noreply, Toast.push(socket, :warn, gettext("This code does not wait any more."))}
      {:error, refused} -> {:noreply, Toast.push(socket, :warn, Parts.refusal(refused))}
    end
  end

  def handle_event("unlink", %{"id" => id}, socket) do
    case identity(socket, id) do
      nil ->
        {:noreply, Toast.push(socket, :warn, gettext("This person is not linked any more."))}

      %{user_id: id}
      when not socket.assigns.may_connect? and id != socket.assigns.current_user.id ->
        {:noreply,
         Toast.push(socket, :info, gettext("You may end your own link here, not another's."))}

      person ->
        confirm = [
          title: gettext("Unlink {$name}?", name: person.name || person.external_id),
          body:
            gettext(
              "They are a guest there again, and what they ask is not asked as anybody of this site. A new code links them again. This cannot be taken back."
            ),
          tone: :danger,
          confirm_label: gettext("Unlink"),
          cancel_label: gettext("Keep it")
        ]

        {:noreply, Ask.ask(socket, confirm, person, "do_unlink", %{"id" => person.id})}
    end
  end

  def handle_event("do_unlink", %{"id" => id}, socket) do
    with %ChannelIdentity{} = person <- identity(socket, id),
         :ok <- Scope.destroy(person, :unlink, socket.assigns.current_user) do
      said = gettext("{$name} is a guest there again.", name: person.name || person.external_id)
      {:noreply, socket |> Toast.push(:ok, said) |> read()}
    else
      nil -> {:noreply, Toast.push(socket, :warn, gettext("This person is not linked any more."))}
      {:error, refused} -> {:noreply, Toast.push(socket, :warn, Parts.refusal(refused))}
    end
  end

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

  # The way it listens is chosen once more, which lets its stopped connection be tried again.
  defp pressed("connect_again", account, _params, socket) do
    said = gettext("The connection of {$name} is tried again.", name: name(account))
    act(socket, account, :listen, %{way: account.way}, said)
  end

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

  # The platform is asked while the window is open, and the form comes with its answer.
  defp pick_roles(socket, %{id: id} = account) do
    socket
    |> assign(:roles, %{id: id, there: nil})
    |> update(:round, &(&1 + 1))
    |> Windows.open(PeopleParts.roles_window_id())
    |> MishkaGervaz.Messages.start_async(:roles, fn -> {id, Accounts.roles(account)} end)
  end

  # A number that was emptied says nothing, so its rule stays.
  defp picked(params), do: params |> Map.take(@rules) |> Map.reject(&match?({_rule, ""}, &1))

  defp ruled(socket, _account, rule) when rule == %{}, do: socket

  defp ruled(socket, account, rule) do
    before = account |> Rules.of() |> Rules.kept() |> Map.put("keep_days", account.keep_days)

    new_socket =
      act(
        socket,
        account,
        :rule,
        rule,
        fn changed -> PeopleParts.saved(changed, rule |> Map.keys() |> hd()) end,
        undo: {:rules, account.id, before}
      )

    # A rule that goes by a role needs one.
    if "role" in Map.values(rule) and before["roles"] == [] and Accounts.roles?(account),
      do: pick_roles(new_socket, account),
      else: new_socket
  end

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
      {:ok, changed} ->
        socket
        |> put(changed)
        |> read()
        |> Undo.forget(&stale?(&1, step, account.id))
        |> Toast.push(:ok, if(is_function(said), do: said.(changed), else: said), opts)

      {:error, refused} ->
        socket |> read() |> Toast.push(:warn, Parts.refusal(refused))
    end
  end

  # The Undo of an earlier change, which this one of the same account replaced.
  defp stale?({:resume, id}, step, id), do: step != :rule
  defp stale?({:rules, id, _rules}, step, id), do: step == :rule
  defp stale?(_another, _step, _id), do: false

  defp identity(socket, id), do: row(socket, ChannelIdentity, id)

  defp row(%{assigns: %{current_user: user}}, resource, id) do
    case Ash.get(resource, id, tenant: user.site_id, actor: user, error?: false) do
      {:ok, %{id: _id} = found} -> found
      _not_here -> nil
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

  # The code is on this one answer alone, and is drawn in its window.
  def handle_info({:form_saved, :create, %ChannelLinkCode{} = row}, socket) do
    account = Enum.find(socket.assigns.accounts, &(&1.id == row.account_id))
    %{text: text, url: url} = told(account, row)
    # The text is copied into a chat, so it holds no mark of the language.
    made = %{
      code: row.__metadata__.code,
      address: if(is_nil(row.user_id), do: page_address(row)),
      uses: if(is_nil(row.user_id), do: row.uses),
      mailed: mailed(row.__metadata__),
      until: row.until,
      text: Localized.unmark(text),
      url: url
    }

    {:noreply, assign(socket, :made, made)}
  end

  def handle_info({:form_saved, :create, %RolesForm{account_id: id, before: before}}, socket) do
    new_socket =
      socket
      |> Windows.close(PeopleParts.roles_window_id())
      |> assign(:roles, nil)
      |> read()
      |> Undo.forget(&stale?(&1, :rule, id))
      |> Toast.push(:ok, gettext("The roles are saved. They count from now on."),
        undo: {:rules, id, %{"roles" => before}}
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, RolesForm}, socket),
    do: {:noreply, socket |> Windows.close(PeopleParts.roles_window_id()) |> assign(:roles, nil)}

  def handle_info({:form_cancelled, ChannelLinkCode}, socket),
    do: {:noreply, socket |> Windows.close(PeopleParts.window_id()) |> assign(code?: false)}

  def handle_info({:toast_undo, {:rules, id, rules}}, %{assigns: assigns} = socket) do
    case Enum.find(assigns.accounts, &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      account ->
        {:noreply, act(socket, account, :rule, rules, gettext("The rule is as it was."))}
    end
  end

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
        <:pill :if={not @all_sites and shown(@accounts) != []}>
          <Parts.state_pill state={Parts.standing(@accounts)} />
        </:pill>
        <:sub>
          {gettext(
            "A site's own account on this platform: its rooms, the people who linked theirs, and what was said."
          )}
        </:sub>
        <:actions :if={not @all_sites}>
          <Components.action_button
            :if={live(@accounts) != []}
            icon="link"
            phx-click="code"
            data-testid="channel-head-code"
          >
            {gettext("Make a link code")}
          </Components.action_button>
          <Components.action_button
            :if={
              @may_connect? and
                match?([%{state: state}] when state in [:connected, :failing], live(@accounts))
            }
            icon="pause"
            phx-click="pause"
            phx-value-id={hd(live(@accounts)).id}
            data-testid="channel-head-pause"
          >
            {gettext("Pause here")}
          </Components.action_button>
          <Components.action_button
            :if={@may_connect? and match?([_only], live(@accounts))}
            variant={:danger_outline}
            phx-click="disconnect"
            phx-value-id={hd(live(@accounts)).id}
            data-testid="channel-head-disconnect"
          >
            {gettext("Disconnect")}
          </Components.action_button>
          <Components.action_button
            :if={@may_connect? and shown(@accounts) != []}
            variant={:primary}
            navigate={Routes.channel_connect_path(@key) <> "?new=1"}
            icon="plus"
            data-testid="channel-add"
          >
            {gettext("Add an account")}
          </Components.action_button>
          <Components.action_button
            :if={@may_connect? and @key == "practice"}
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

      <Parts.facts
        :if={@all_sites or shown(@accounts) == []}
        info={@info}
        way={first_way(@key, @current_user)}
      />

      <div
        :if={!@all_sites and shown(@accounts) != []}
        class="grid grid-cols-[320px_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1"
      >
        <div class="flex flex-col gap-4">
          <Parts.account_facts
            :for={account <- facts(@accounts)}
            account={account}
            way={way(account)}
            info={@info}
            may_connect?={@may_connect?}
          />
          <Parts.facts
            :if={facts(@accounts) == []}
            info={@info}
            way={first_way(@key, @current_user)}
          />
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
          standing={Parts.standing(@accounts)}
        />
        <div class="flex flex-col gap-4">
          <PeopleParts.rules
            :if={live(@accounts) != []}
            accounts={live(@accounts)}
            may_write?={@may_connect?}
          />
          <Components.card class="overflow-hidden" body_class="p-0" testid="channel-people">
            <div class="flex flex-wrap items-start justify-between gap-2.5 px-5 pt-[18px] pb-3">
              <div class="min-w-0 flex-[1_1_220px]">
                <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
                  {gettext("Linked people")}
                </h2>
                <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
                  {gettext(
                    "What they ask in the chat is asked as them, with the rights they have now. Everybody else is a guest, who is answered and gives no work."
                  )}
                </p>
              </div>
              <Components.action_button
                :if={live(@accounts) != []}
                icon="link"
                phx-click="code"
                data-testid="channel-people-code"
              >
                {gettext("Make a link code")}
              </Components.action_button>
            </div>
            <.live_component
              module={Table}
              id={people_table(@key)}
              resource={ChannelIdentity}
              current_user={@current_user}
              fixed_filters={%{platform: @key}}
            />
          </Components.card>
          <Components.card
            :if={live(@accounts) != []}
            class="overflow-hidden"
            body_class="p-0"
            testid="channel-codes"
          >
            <div class="px-5 pt-[18px] pb-3">
              <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
                {gettext("Codes that wait")}
              </h2>
              <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
                {gettext("Made, not used yet, and not ended. End one that went to the wrong person.")}
              </p>
            </div>
            <.live_component
              module={Table}
              id={codes_table(@key)}
              resource={ChannelLinkCode}
              current_user={@current_user}
              fixed_filters={%{platform: @key}}
            />
          </Components.card>
        </div>
      </div>

      <Parts.room_window
        :if={@room}
        room={@room}
        roles?={Enum.any?(@accounts, &(&1.id == @room.account_id and Accounts.roles?(&1)))}
        user={@current_user}
        round={@round}
      />
      <PeopleParts.roles_window
        :if={@roles}
        account={Enum.find(@accounts, &(&1.id == @roles.id))}
        there={@roles.there}
        user={@current_user}
        round={@round}
      />
      <PeopleParts.code_window
        :if={@code? and live(@accounts) != []}
        accounts={live(@accounts)}
        share?={@may_connect?}
        user={@current_user}
        round={@round}
        made={@made}
      />
      <Log.drawer
        line={@line}
        accounts={@accounts}
        may_write?={@may_connect?}
        may_decide?={@may_decide?}
        may_bots?={@may_bots?}
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp on?(key, user) do
    {module, _info} = Parts.platform(key)
    Accounts.on?(module, user.site_id)
  end

  defp told(_account, %{user_id: nil}),
    do: %{
      text:
        gettext(
          "Give this address to the people you invite. They sign in there and get a code of their own, which they send to the bot."
        ),
      url: nil
    }

  defp told(account, row), do: hint(account, row.__metadata__.code)

  defp page_address(row),
    do:
      MishkaCmsCore.Helpers.site_url(
        Accounts.host(row.site_id),
        Routes.link_path(row.__metadata__.code)
      )

  # Where the email went, false when it could not go, nil when none was asked for.
  defp mailed(%{mailed: nil}), do: false
  defp mailed(%{mailed: email}), do: email
  defp mailed(_not_asked), do: nil

  defp hint(account, code) do
    {:ok, platform} = Accounts.platform(account)
    platform.link_hint(code, Accounts.value(account, platform, nil))
  end

  defp rooms_table(key), do: "channel-rooms-" <> key
  defp people_table(key), do: "channel-people-" <> key
  defp codes_table(key), do: "channel-codes-" <> key

  # The platforms this site has an account on, and the one of the page.
  defp platforms(all, key) do
    with_one = all |> shown() |> MapSet.new(& &1.platform) |> MapSet.put(key)

    for info <- Plugins.infos(:platforms), info.key in with_one do
      %{value: info.key, label: info.label, patch: Routes.channel_path(info.key)}
    end
  end

  defp facts(accounts), do: Enum.reject(live(accounts), &(&1.state == :connecting))

  # How an account of the platform listens until somebody picks another way.
  defp first_way(_key, %{site_id: nil}), do: nil

  defp first_way(key, %{site_id: site_id}) do
    {platform, _info} = Parts.platform(key)
    platform |> Accounts.words(site_id) |> Guide.way(nil)
  end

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
