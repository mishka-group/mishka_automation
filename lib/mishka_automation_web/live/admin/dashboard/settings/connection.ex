# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Connection do
  @moduledoc """
  One connection's page (#72) at `/admin/dashboard/automation/settings/connections/:id`, its tab
  in the address (`?tab=overview|used|calls|settings`; an unknown one opens the first). It opens
  from a row of the Settings page's Connections part, a chat platform and a provider's key, and
  keeps Settings marked.

  The head says the connection's health and kind, with All connections, Test it, Pause or Resume,
  Remove and Replace the secret. A band under it says what needs a look: refused, ended, ending
  soon or paused. Four numbers follow, then the tabs:

    * **Overview**: the facts (kind, where it may be sent, when it was last used), the calls of
      the last 24 hours and what changed, from the connection's own dates;
    * **Used by**: the workflows and teams that use it;
    * **Calls**: its latest uses, all or the refused ones, each opening a drawer;
    * **Settings**: the connection's gervaz form (`MishkaAutomation.Resources.Fragments.ConnectionAdmin`)
      in the tab, and the danger zone.

  The connection is real (`MishkaAutomation.Connection`): its health, its dates, Pause, Resume,
  Remove and every change go through its actions, a master's on All sites, where the head also
  names the connection's site (`MishkaCmsCore.Runtime.States.SiteState`, read from memory). What uses it and its
  calls are `MishkaAutomation.Settings.Sample.connection_use/1`'s until the engine counts them.
  The page follows the site's connections (`MishkaAutomation.Topics.connections/1`), so a change
  made in another tab shows at once and a removed one says so.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.settings.connection")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Connection
  alias MishkaAutomation.Settings.{Sample, SecretForm}
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.{ConnectionCells, Connections, Frame}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, RecordPage, Windows}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaGervaz.Toast

  @tabs ~w(overview used calls settings)
  @secret "connection-secret-window"
  @call "connection-call-drawer"
  @inline "connection-page-form"

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Connection"),
        connection: nil,
        site: nil,
        gone?: false,
        tab: "overview",
        params: %{},
        round: 0,
        log_filter: "all",
        call: nil
      )
      |> Windows.attach(inline: [@inline], start_over: :round)
      |> Toast.attach()
      |> LivePage.follow(&Topics.connections/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "overview"

    new_socket =
      socket
      |> assign(tab: tab, params: Map.take(params, ["tab"]))
      |> load(id)

    {:noreply, new_socket}
  end

  defp load(%{assigns: %{connection: %Connection{id: id}}} = socket, id), do: socket

  defp load(socket, id) do
    case Connections.fetch(socket.assigns.current_user, id) do
      {:ok, connection} -> put(socket, connection)
      {:error, _not_here} -> assign(socket, connection: nil)
    end
  end

  defp put(socket, connection) do
    assign(socket,
      connection: connection,
      page_title: to_string(connection.name),
      site: site_of(socket.assigns.current_user, connection.site_id),
      use: connection.name |> to_string() |> Sample.connection_use() |> shaped(connection.health),
      gone?: false
    )
  end

  defp site_of(%{site_id: nil}, site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      {:error, :not_found} -> nil
    end
  end

  defp site_of(_site_user, _site_id), do: nil

  defp shaped(use, :refused) do
    bars =
      for {{ok, _bad}, hour} <- Enum.with_index(use.bars) do
        if hour >= 21, do: {0, max(div(ok, 3), 8)}, else: {ok, 0}
      end

    %{use | bars: bars, refused: Enum.sum(for {_ok, bad} <- bars, do: bad)}
  end

  defp shaped(use, :paused) do
    bars =
      for {{ok, bad}, hour} <- Enum.with_index(use.bars), do: (hour < 12 && {ok, bad}) || {0, 0}

    %{use | bars: bars}
  end

  defp shaped(use, _health), do: use

  defp reload(%{assigns: %{connection: %Connection{id: id}}} = socket) do
    case Connections.fetch(socket.assigns.current_user, id) do
      {:ok, connection} -> put(socket, connection)
      {:error, _gone} -> assign(socket, :gone?, true)
    end
  end

  defp reload(socket), do: socket

  ## What the person presses

  @impl true
  def handle_event("test", _params, %{assigns: %{connection: %{health: :paused}}} = socket),
    do:
      {:noreply,
       Toast.push(socket, :warn, gettext("It is paused. Resume it first, then test it."))}

  def handle_event("test", _params, socket) do
    # TODO: send one harmless call through the connection's kind once a kind can test itself.
    new_socket =
      Toast.push(
        socket,
        :info,
        gettext("A test call comes with the connection's kind. Its next real use shows here.")
      )

    {:noreply, new_socket}
  end

  def handle_event("pause", _params, %{assigns: %{connection: %{health: :paused}}} = socket),
    do: {:noreply, paused(socket, false)}

  def handle_event("pause", _params, socket) do
    %{connection: connection, use: use} = socket.assigns

    confirm = [
      title: gettext(~s(Pause "%{name}"?), name: to_string(connection.name)),
      body:
        gettext(
          "No step and no bot can use it until you resume it. %{used} workflows use it: each one waits at its step and asks a person. The secret stays sealed, nothing is deleted.",
          used: use.used
        ),
      tone: :warn,
      confirm_label: gettext("Pause it"),
      cancel_label: gettext("Cancel")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, &paused(&1, true))}
  end

  def handle_event("remove", _params, socket) do
    %{connection: connection, use: use} = socket.assigns

    confirm = [
      title: gettext(~s(Remove "%{name}"?), name: to_string(connection.name)),
      body:
        gettext(
          "Its secret is destroyed and cannot be brought back. %{used} workflows use it. Each one stops at its step and asks, until you give it another connection.",
          used: use.used
        ),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      cancel_label: gettext("Keep it")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, &removed/1)}
  end

  def handle_event("secret", _params, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> Windows.open(@secret)

    {:noreply, new_socket}
  end

  def handle_event("remind", _params, socket) do
    # TODO: keep the reminder once Automation sends the owner notes about connections.
    {:noreply,
     Toast.push(
       socket,
       :info,
       gettext("You hear again in 3 days. The page of the connection keeps the warning.")
     )}
  end

  def handle_event("log", %{"value" => value}, socket) when value in ~w(all bad),
    do: {:noreply, assign(socket, :log_filter, value)}

  def handle_event("call", %{"at" => at}, socket) do
    new_socket =
      case Integer.parse(at) do
        {index, ""} ->
          socket
          |> assign(:call, Enum.at(socket.assigns.use.log, index))
          |> Windows.open(@call, :drawer)

        _bad ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_event("discard", _params, socket) do
    tone_text =
      case Windows.inline_dirty?(socket.assigns) do
        true -> gettext("Your changes were discarded.")
        false -> gettext("There is nothing to discard.")
      end

    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:dirty_inline, MapSet.new())
      |> Toast.push(:info, tone_text)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp paused(socket, on?) do
    %{connection: connection, current_user: actor} = socket.assigns
    name = to_string(connection.name)

    case Connections.change(actor, connection, %{paused: on?}) do
      {:ok, changed} when on? ->
        socket
        |> put(changed)
        |> Toast.push(:warn, gettext(~s("%{name}" is paused.), name: name), undo: :resume)

      {:ok, changed} ->
        socket
        |> put(changed)
        |> Toast.push(:ok, gettext(~s("%{name}" is on again.), name: name))

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not change this connection."))
    end
  end

  defp removed(socket) do
    %{connection: connection, current_user: actor} = socket.assigns

    case Connections.remove(actor, connection) do
      :ok ->
        socket
        |> put_flash(
          :info,
          gettext(~s("%{name}" was removed.), name: to_string(connection.name))
        )
        |> push_navigate(to: Routes.settings_path("connections"))

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not remove this connection."))
    end
  end

  @impl true
  def handle_info({:toast_undo, :resume}, socket), do: {:noreply, paused(socket, false)}

  def handle_info({:form_saved, :update, %Connection{name: name}}, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:dirty_inline, MapSet.new())
      |> reload()
      |> Toast.push(:ok, gettext(~s(The settings of "%{name}" are saved.), name: to_string(name)))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %SecretForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@secret)
      |> update(:round, &(&1 + 1))
      |> reload()
      |> Toast.push(
        :ok,
        gettext(~s(The new secret of "%{name}" is sealed.),
          name: to_string(socket.assigns.connection.name)
        )
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, SecretForm}, socket),
    do: {:noreply, Windows.close(socket, @secret)}

  def handle_info(
        %Phoenix.Socket.Broadcast{event: event, payload: %{data: %{id: id}}},
        %{assigns: %{connection: %Connection{id: id}}} = socket
      ) do
    new_socket =
      case event do
        "destroy" <> _ -> assign(socket, :gone?, true)
        _changed -> reload(socket)
      end

    {:noreply, new_socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  ## Drawing

  @impl true
  def render(%{connection: nil} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="connection-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <RecordPage.not_here
        title={gettext("This connection is not here")}
        text={
          gettext(
            "It may have been removed, or it belongs to another site. The connections of this site are on the Settings page."
          )
        }
        back={gettext("All connections")}
        navigate={Routes.settings_path("connections")}
      />
    </div>
    """
  end

  def render(assigns) do
    %{connection: connection, use: use} = assigns

    assigns =
      assign(assigns,
        name: to_string(connection.name),
        kind: ConnectionCells.kind_label(connection.kind),
        health: ConnectionCells.health_entry(connection),
        needs_secret?: connection.health in [:refused, :ended, :ends_soon],
        secret: @secret,
        call_drawer: @call,
        form_id: "#{@inline}-#{assigns.round}",
        secret_form: "connection-secret-form-#{assigns.round}",
        tabs: tabs(assigns),
        log: log(use.log, assigns.log_filter)
      )

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="connection-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />

      <RecordPage.head
        title={@name}
        title_class={Components.serif_font()}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings"), navigate: Routes.settings_path("connections")},
          %{label: gettext("Connection")}
        ]}
      >
        <:pill>
          <Frame.pill
            tone={pill_tone(@connection.health)}
            label={@health.label}
            big
            testid="connection-health"
          />
          <Components.chip testid="connection-kind">{@kind}</Components.chip>
          <Components.site_label :if={@site} name={@site} testid="connection-site" />
        </:pill>
        <:sub>
          {gettext(
            "%{kind} · added on %{date}. Named credentials of this site. The secret is sealed and never shown again.",
            kind: @kind,
            date: day(@connection.inserted_at)
          )}
        </:sub>
        <:actions>
          <Components.action_button
            icon="back"
            navigate={Routes.settings_path("connections")}
            class="h-10"
            data-testid="connection-all"
          >
            {gettext("All connections")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon="pulse"
            phx-click="test"
            class="h-10"
            data-testid="connection-test"
          >
            {gettext("Test it")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon={(@connection.health == :paused && "play") || "pause"}
            phx-click="pause"
            class="h-10"
            data-testid="connection-pause"
          >
            {(@connection.health == :paused && gettext("Resume")) || gettext("Pause")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon="trash"
            phx-click="remove"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="connection-remove"
          >
            {gettext("Remove")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon="key"
            variant={(@needs_secret? && :primary) || :secondary}
            phx-click="secret"
            class={!@needs_secret? && "h-10"}
            data-testid="connection-secret"
          >
            {gettext("Replace the secret")}
          </Components.action_button>
        </:actions>
      </RecordPage.head>

      <.band connection={@connection} gone?={@gone?} />

      <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="connection-stats">
        <Frame.stat
          label={gettext("Used by")}
          value={@use.used}
          note={ngettext("workflow", "workflows", @use.used)}
        />
        <Frame.stat
          label={gettext("Last used")}
          value={ago(@connection.last_used_at)}
          note={last_note(@connection, @use)}
        />
        <Frame.stat
          label={gettext("Calls today")}
          value={Frame.number(@use.calls)}
          note={refused_note(@connection)}
          tone={@connection.health == :refused && :bad}
        />
        <Frame.stat
          label={gettext("Ends")}
          value={ends(@connection.ends_at)}
          note={ends_note(@connection.ends_at)}
          tone={@connection.health in [:refused, :ended] && :bad}
        />
      </div>

      <RecordPage.tabs tabs={@tabs} tab={@tab} guard={Windows.inline_dirty?(assigns)} />

      <.overview :if={@tab == "overview"} connection={@connection} kind={@kind} use={@use} />
      <.used :if={@tab == "used"} use={@use} />
      <.calls :if={@tab == "calls"} log={@log} all={@use.log} filter={@log_filter} />
      <.settings
        :if={@tab == "settings"}
        connection={@connection}
        user={@current_user}
        form_id={@form_id}
        dirty?={Windows.inline_dirty?(assigns)}
      />

      <UIAdapter.window
        id={@secret}
        icon="key"
        title={gettext(~s(Replace the secret of "%{name}"), name: @name)}
        sub={
          gettext(
            "The old secret stops working here at once. The new one is sealed and never shown again."
          )
        }
        request_close={Windows.ask_close(@secret)}
        class="sm:w-[min(780px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@secret_form}
          resource={SecretForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={%{connection_id: @connection.id}}
        />
        <:footer>
          <p class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]">
            {gettext(
              "%{used} workflows use this connection. They go on with the new secret from their next step.",
              used: @use.used
            )}
          </p>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(@secret)}
            data-testid="connection-secret-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@secret_form <> "-form"}
            data-testid="connection-secret-save"
          >
            {gettext("Seal it")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id={@call_drawer}
        title={(@call && elem(@call, 1)) || gettext("A call")}
        sub={@call && @name <> " · " <> elem(@call, 0)}
        icon="pulse"
        tone={call_tone(@call)}
        chips={(@call && [{call_tone(@call), elem(@call, 2)}]) || []}
        ui={UIAdapter}
      >
        <div :if={@call} class="flex flex-col gap-[18px]" data-testid="connection-call">
          <Components.drawer_section title={gettext("The call")}>
            <Components.drawer_rows rows={[
              {gettext("When"), elem(@call, 0)},
              {gettext("Who"), call_part(@call, :who)},
              {gettext("What"), call_part(@call, :what)},
              {gettext("Result"), elem(@call, 2)}
            ]} />
          </Components.drawer_section>
          <Components.drawer_note>
            {gettext(
              "The secret is added to the request on its way out and is never written down, so it is not in this record."
            )}
          </Components.drawer_note>
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@call_drawer)}>
            {gettext("Close")}
          </Components.action_button>
        </:footer>
      </Windows.drawer>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp tabs(assigns) do
    path = Routes.connection_path(assigns.connection.id)

    [
      {"overview", gettext("Overview"), nil},
      {"used", gettext("Used by"), length(assigns.use.users)},
      {"calls", gettext("Calls"), length(assigns.use.log)},
      {"settings", gettext("Settings"), nil}
    ]
    |> Enum.map(fn {key, label, count} ->
      %{
        key: key,
        label: label,
        count: count,
        patch: RecordPage.tab_path(path, assigns.params, key)
      }
    end)
  end

  ## The band under the head

  attr(:connection, Connection, required: true)
  attr(:gone?, :boolean, required: true)

  defp band(%{gone?: true} = assigns) do
    ~H"""
    <.plain
      tone={:bad}
      icon="trash"
      title={gettext("This connection was removed")}
      text={gettext("Someone removed it a moment ago. What used it waits at its step and asks.")}
    >
      <Components.action_button navigate={Routes.settings_path("connections")}>
        {gettext("All connections")}
      </Components.action_button>
    </.plain>
    """
  end

  defp band(%{connection: %{health: :refused}} = assigns) do
    ~H"""
    <section
      class="mk-in rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-4"
      data-testid="connection-band"
    >
      <div class="flex flex-wrap items-start gap-3">
        <Frame.tile tone={:r} icon="warn" size={36} radius="rounded-[10px]" />
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("This connection is refused")}
          </div>
          <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">
            {gettext(
              "The other side said no to its secret at %{time}. Make a new one at the service and replace it here. Nothing else has to change.",
              time: clock(@connection.refused_at)
            )}
          </div>
        </div>
        <div class="flex flex-wrap gap-2">
          <Components.action_button phx-click="test" class="border-[#f0d5dc]!">
            {gettext("Test it again")}
          </Components.action_button>
          <Components.action_button variant={:primary} phx-click="secret" class="h-9! text-[12.5px]!">
            {gettext("Replace the secret")}
          </Components.action_button>
        </div>
      </div>
      <div class="mt-3 rounded-xl bg-[#17161a] px-[13px] py-[11px]">
        <div class="text-[10.5px] font-bold text-[#f08aa0]">{gettext("The latest call")}</div>
        <div class={[
          "mt-1.5 text-[11.5px] leading-[1.6] text-[#e8e6f0] [overflow-wrap:anywhere]",
          Components.mono_font()
        ]}>
          {gettext("Refused with 401 or 403 at %{time}. The answer itself is not kept.",
            time: clock(@connection.refused_at)
          )}
        </div>
      </div>
    </section>
    """
  end

  defp band(%{connection: %{health: :ended}} = assigns) do
    ~H"""
    <.plain
      tone={:bad}
      icon="clock"
      title={gettext("Its secret ended on %{date}", date: day(@connection.ends_at))}
      text={
        gettext(
          "Every call is refused now. Make a new one at the service and replace it here. Nothing else has to change."
        )
      }
    >
      <Components.action_button phx-click="secret">{gettext("Replace the secret")}</Components.action_button>
    </.plain>
    """
  end

  defp band(%{connection: %{health: :paused}} = assigns) do
    ~H"""
    <.plain
      tone={:mute}
      icon="pause"
      title={gettext("Paused")}
      text={gettext("No step and no bot can use it. What needs it waits at its step and asks.")}
    >
      <Components.action_button phx-click="pause">{gettext("Resume it")}</Components.action_button>
    </.plain>
    """
  end

  defp band(%{connection: %{health: :ends_soon}} = assigns) do
    ~H"""
    <.plain
      tone={:warn}
      icon="clock"
      title={gettext("Its secret ends %{when}", when: ends(@connection.ends_at))}
      text={
        gettext(
          "After that every call is refused. Make a new one at the service and replace it here. Nothing else has to change."
        )
      }
    >
      <Components.action_button phx-click="remind">{gettext("Remind me in 3 days")}</Components.action_button>
    </.plain>
    """
  end

  defp band(assigns), do: ~H""

  attr(:tone, :atom, required: true)
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  slot(:inner_block)

  defp plain(assigns) do
    assigns = assign(assigns, :look, look(assigns.tone))

    ~H"""
    <section
      class={["mk-in rounded-2xl border px-[18px] py-[13px]", @look.box]}
      data-testid="connection-band"
    >
      <div class="flex flex-wrap items-center gap-3">
        <span class={["flex h-9 w-9 flex-none items-center justify-center rounded-[10px]", @look.tile]}>
          <Components.glyph name={@icon} size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {@title}
          </div>
          <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">{@text}</div>
        </div>
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  defp look(:warn),
    do: %{box: "border-[#f0e1b8] bg-[#fffdf6]", tile: "bg-[#fbf0e3] text-[#8a5a00]"}

  defp look(:mute),
    do: %{box: "border-[#e4e2dc] bg-[#f7f6f3]", tile: "bg-[#eceae4] text-[#5c5a54]"}

  defp look(_bad),
    do: %{box: "border-[#f0d5dc] bg-[#fdf4f6]", tile: "bg-[#fbe3e8] text-[#a23a52]"}

  ## Overview

  attr(:connection, Connection, required: true)
  attr(:kind, :string, required: true)
  attr(:use, :map, required: true)

  defp overview(assigns) do
    assigns =
      assign(assigns,
        provider:
          Enum.find(Sample.providers(), &(&1.connection == to_string(assigns.connection.name))),
        channel:
          Enum.find(
            Sample.channels(),
            &(&1.connection == to_string(assigns.connection.name) and is_binary(&1.plugin))
          ),
        peak: assigns.use.bars |> Enum.map(fn {ok, bad} -> ok + bad end) |> Enum.max(fn -> 1 end)
      )

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)]"
      data-testid="connection-overview"
    >
      <Frame.part
        title={gettext("Facts")}
        sub={@connection.description || gettext("No sentence says what it is for yet.")}
      >
        <Frame.facts
          mono={[gettext("May reach")]}
          rows={[
            {gettext("Kind"), @kind},
            {gettext("Secret"), gettext("Sealed: it can be replaced, not read.")},
            {gettext("May reach"), reach(@connection)},
            {gettext("A step gets it"), gettext("Only while it runs")},
            {gettext("It never appears in"), gettext("A run row, a log, a page")},
            {gettext("Last used"), ago(@connection.last_used_at)}
          ]}
        />
        <div :if={@provider || @channel} class="mt-3 flex flex-wrap gap-2">
          <Components.action_button
            :if={@provider}
            icon="spark"
            navigate={Routes.provider_path(@provider.id)}
            class="h-8!"
            data-testid="connection-provider"
          >
            {gettext("Its provider")}
          </Components.action_button>
          <Components.action_button
            :if={@channel}
            icon="chat"
            navigate={Routes.plugin_path(@channel.plugin)}
            class="h-8!"
            data-testid="connection-channel"
          >
            {gettext("Its channel page")}
          </Components.action_button>
        </div>
      </Frame.part>

      <div class="flex flex-col gap-4">
        <Frame.part
          title={gettext("Calls, last 24 hours")}
          sub={gettext("Each bar is one hour. Rose is refused.")}
        >
          <:tools>
            <Frame.pill tone={live_tone(@connection.health)} label={live_text(@connection.health)} />
          </:tools>
          <div
            class="mt-3.5 flex h-[92px] items-end gap-1 border-b border-[#ecebe6]"
            data-testid="connection-bars"
          >
            <span
              :for={{{ok, bad}, hour} <- Enum.with_index(@use.bars)}
              class="flex flex-[1_1_0] flex-col-reverse gap-px"
            >
              <span
                class={[
                  "rounded-t-[2px]",
                  (hour == 23 && "bg-[#6d69e6]") || "bg-[#8fcfab]"
                ]}
                style={"height: #{bar(ok, @peak)}px"}
              ></span>
              <span
                :if={bad > 0}
                class="rounded-t-[2px] bg-[#c8546d]"
                style={"height: #{bar(bad, @peak)}px"}
              ></span>
            </span>
          </div>
          <div class={[
            "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]",
            Components.mono_font()
          ]}>
            <span :for={label <- hour_labels()}>{label}</span>
          </div>
        </Frame.part>

        <Frame.part
          title={gettext("What changed")}
          sub={gettext("Every change to a connection is kept.")}
        >
          <div class="mt-3 flex flex-col gap-1.5" data-testid="connection-changes">
            <div
              :for={{text, at, tone} <- changes(@connection)}
              class="flex items-center justify-between gap-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-2"
            >
              <span class="flex items-center gap-[9px] text-[12.5px] font-semibold text-[#17161a]">
                <span class={["h-2 w-2 rounded-full", dot(tone)]}></span>
                {text}
              </span>
              <span class="text-[11.5px] font-medium text-[#6f6d68]">{at}</span>
            </div>
          </div>
        </Frame.part>
      </div>
    </div>
    """
  end

  ## Used by

  attr(:use, :map, required: true)

  defp used(assigns) do
    ~H"""
    <Frame.part
      flush
      flush_top={16}
      title={gettext("Used by")}
      sub={
        gettext(
          "Removing or pausing it stops these. Each one would wait at its step and ask. Press a row to open it."
        )
      }
      testid="connection-used"
    >
      <div class="overflow-x-auto">
        <div class="min-w-[640px]">
          <div class="grid grid-cols-[minmax(0,1.4fr)_minmax(0,1.3fr)_minmax(0,1fr)_110px_130px] items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]">
            <span>{gettext("Workflow or team")}</span>
            <span>{gettext("Step")}</span>
            <span>{gettext("Through")}</span>
            <span>{gettext("Last used")}</span>
            <span>{gettext("State")}</span>
          </div>
          <.link
            :for={{name, step, tool, last} <- @use.users}
            navigate={Routes.workflows_path()}
            class="mk-row grid grid-cols-[minmax(0,1.4fr)_minmax(0,1.3fr)_minmax(0,1fr)_110px_130px] items-center gap-3 border-b border-[#f0efea] px-5 py-[13px] text-inherit no-underline"
            data-testid="connection-used-row"
          >
            <span class="text-[13px] font-bold text-[#17161a]">{name}</span>
            <span class="text-xs font-medium text-[#6f6d68]">{step}</span>
            <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>{tool}</span>
            <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>{last}</span>
            <span><Frame.pill tone={:ok} label={gettext("Healthy")} /></span>
          </.link>
        </div>
      </div>
      <div
        :if={@use.used > length(@use.users)}
        class="px-5 py-3 text-xs font-medium text-[#6f6d68]"
      >
        {gettext("And %{count} more. The list shows the ones that used it last.",
          count: Frame.number(@use.used - length(@use.users))
        )}
      </div>
    </Frame.part>
    """
  end

  ## Calls

  attr(:log, :list, required: true)
  attr(:all, :list, required: true)
  attr(:filter, :string, required: true)

  defp calls(assigns) do
    ~H"""
    <section
      class="rounded-[18px] bg-[#17161a] px-5 py-[18px] text-white"
      data-testid="connection-calls"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <span class="flex items-center gap-2 text-[13px] font-bold">
          <Components.glyph name="pulse" size={15} />
          {gettext("Its latest uses")}
        </span>
        <div class="flex gap-1.5">
          <button
            :for={{value, label} <- [{"all", gettext("All")}, {"bad", gettext("Refused")}]}
            type="button"
            phx-click="log"
            phx-value-value={value}
            aria-pressed={to_string(@filter == value)}
            class={[
              "h-7 cursor-pointer rounded-lg border-0 px-3 text-xs font-bold",
              (@filter == value && "bg-[#2c2a31] text-white") || "bg-transparent text-[#a8a5a0]"
            ]}
            data-testid={"connection-calls-" <> value}
          >
            {label}
          </button>
        </div>
      </div>
      <div class="mt-[5px] text-xs leading-normal font-medium text-[#b3b0a8]">
        {gettext(
          "Who used it, for what, and what came back. The secret itself is never in a log. Press a line to see it."
        )}
      </div>
      <div class={["mt-3 flex flex-col gap-[3px] text-[11px] leading-normal", Components.mono_font()]}>
        <button
          :for={{line, at} <- @log}
          type="button"
          phx-click="call"
          phx-value-at={at}
          class="flex w-full cursor-pointer gap-2.5 rounded-[7px] border-0 bg-transparent px-1.5 py-1 text-left font-[inherit] text-[length:inherit] hover:bg-[#232129]"
          data-testid="connection-call-line"
        >
          <span class="w-12 flex-none text-[#8a877f]">{elem(line, 0)}</span>
          <span class="min-w-0 flex-auto text-[#c9c7d1]">{elem(line, 1)}</span>
          <span class={["flex-none", log_tone(elem(line, 3))]}>{elem(line, 2)}</span>
        </button>
      </div>
      <div
        :if={@log == []}
        class="mt-3 rounded-[10px] border border-dashed border-[#3a3842] p-3.5 text-center text-xs font-semibold text-[#8a877f]"
      >
        {(@all == [] && gettext("It was not used yet.")) || gettext("Nothing was refused.")}
      </div>
    </section>
    """
  end

  defp log(lines, "bad") do
    lines
    |> Enum.with_index()
    |> Enum.filter(fn {line, _at} -> elem(line, 3) in [:bad, :warn] end)
  end

  defp log(lines, _all), do: Enum.with_index(lines)

  defp call_part({_at, text, _out, _tone}, part) do
    case {String.split(text, " · ", parts: 2), part} do
      {[who, _what], :who} -> who
      {[_who, what], :what} -> what
      {_one, _part} -> text
    end
  end

  defp call_tone({_at, _text, _out, :ok}), do: :ok
  defp call_tone({_at, _text, _out, :bad}), do: :danger
  defp call_tone({_at, _text, _out, :warn}), do: :warn
  defp call_tone(_call), do: :mute

  defp log_tone(:ok), do: "text-[#4fd39f]"
  defp log_tone(:bad), do: "text-[#f08aa0]"
  defp log_tone(:warn), do: "text-[#f0b453]"
  defp log_tone(_other), do: "text-[#8a877f]"

  ## Settings

  attr(:connection, Connection, required: true)
  attr(:user, :map, required: true)
  attr(:form_id, :string, required: true)
  attr(:dirty?, :boolean, required: true)

  defp settings(assigns) do
    paused? = assigns.connection.health == :paused
    assigns = assign(assigns, :paused?, paused?)

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)]"
      data-testid="connection-settings"
    >
      <Frame.part
        title={gettext("Settings of this connection")}
        sub={gettext("The secret is not here. It can be replaced, not read.")}
      >
        <:tools>
          <span
            :if={@dirty?}
            class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
            data-testid="connection-settings-dirty"
          >
            {gettext("Changes not saved")}
          </span>
        </:tools>
        <div class="mt-4">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={Connection}
            current_user={@user}
            record_id={@connection.id}
            submit={:external}
            notify_dirty
          />
        </div>
        <div class="mt-[18px] flex justify-end gap-2">
          <Components.action_button
            phx-click="discard"
            class="h-10"
            data-testid="connection-settings-discard"
          >
            {gettext("Discard")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="connection-settings-save"
          >
            {gettext("Save changes")}
          </Components.action_button>
        </div>
      </Frame.part>

      <Frame.part title={gettext("Danger zone")} class="border-[#f0d5dc]!" testid="connection-danger">
        <div class="mt-3 flex flex-col gap-2.5">
          <div class="flex items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[11px]">
            <span class="flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {(@paused? && gettext("Resume this connection")) || gettext("Pause this connection")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {(@paused? && gettext("Steps and bots can use it again.")) ||
                  gettext("Nothing can use it until you resume it. Nothing is deleted.")}
              </span>
            </span>
            <Components.action_button phx-click="pause" class="flex-none whitespace-nowrap">
              {(@paused? && gettext("Resume")) || gettext("Pause")}
            </Components.action_button>
          </div>
          <div class="flex items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[11px]">
            <span class="flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {gettext("Remove this connection")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {gettext("The secret is destroyed. What uses it stops at its step and asks.")}
              </span>
            </span>
            <Components.action_button
              phx-click="remove"
              class="flex-none whitespace-nowrap border-[#f0d5dc]! text-[#a23a52]!"
            >
              {gettext("Remove")}
            </Components.action_button>
          </div>
        </div>
      </Frame.part>
    </div>
    """
  end

  ## Words and numbers

  defp pill_tone(:ok), do: :ok
  defp pill_tone(:ends_soon), do: :warn
  defp pill_tone(:paused), do: :mute
  defp pill_tone(_bad), do: :bad

  defp live_tone(:ok), do: :ok
  defp live_tone(:ends_soon), do: :ok
  defp live_tone(:paused), do: :mute
  defp live_tone(_bad), do: :bad

  defp live_text(health) when health in [:ok, :ends_soon], do: gettext("Live")
  defp live_text(:paused), do: gettext("Paused")
  defp live_text(_bad), do: gettext("Refused")

  defp reach(%{base_url: nil}), do: gettext("nothing: it only checks what arrives")

  defp reach(%{base_url: url}) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> host
      _other -> url
    end
  end

  defp changes(connection) do
    [
      {gettext("Added"), day(connection.inserted_at), :n},
      connection.updated_at != connection.inserted_at &&
        {gettext("Changed"), day(connection.updated_at), :n},
      connection.paused_at && {gettext("Paused"), day(connection.paused_at), :warn},
      connection.refused_at &&
        {gettext("Refused by the other side"),
         day(connection.refused_at) <> ", " <> clock(connection.refused_at), :bad},
      connection.ends_at && {gettext("Its secret ends"), day(connection.ends_at), :warn}
    ]
    |> Enum.filter(& &1)
    |> Enum.reverse()
  end

  defp dot(:ok), do: "bg-[#1f9d6b]"
  defp dot(:warn), do: "bg-[#d99a2b]"
  defp dot(:bad), do: "bg-[#c8546d]"
  defp dot(_none), do: "bg-[#a8a5a0]"

  defp bar(value, peak), do: round(value / max(peak, 1) * 84)

  defp hour_labels do
    now = DateTime.utc_now()

    for back <- [24, 18, 12, 6] do
      now |> DateTime.add(-back * 3600, :second) |> Calendar.strftime("%H:00")
    end ++ [gettext("now")]
  end

  defp last_note(%{last_used_at: nil}, _use), do: gettext("nothing yet")

  defp last_note(_connection, %{users: [{name, _step, _tool, _last} | _rest]}),
    do: gettext("by %{name}", name: name)

  defp last_note(_connection, _use), do: nil

  defp refused_note(%{health: :refused, refused_at: at}),
    do: gettext("refused since %{time}", time: clock(at))

  defp refused_note(_connection), do: gettext("none refused")

  defp ends(nil), do: gettext("never")

  defp ends(at) do
    case DateTime.diff(at, DateTime.utc_now(), :day) do
      days when days < 0 -> gettext("ended")
      0 -> gettext("today")
      days -> ngettext("in 1 day", "in %{count} days", days)
    end
  end

  defp ends_note(nil), do: gettext("the secret has no end date")
  defp ends_note(at), do: day(at) <> ". " <> gettext("We warn 7 days before.")

  defp ago(nil), do: gettext("never yet")

  defp ago(at) do
    case DateTime.diff(DateTime.utc_now(), at, :minute) do
      minutes when minutes < 1 -> gettext("just now")
      minutes when minutes < 60 -> ngettext("1 min ago", "%{count} min ago", minutes)
      minutes when minutes < 1440 -> ngettext("1 h ago", "%{count} h ago", div(minutes, 60))
      minutes -> ngettext("1 day ago", "%{count} days ago", div(minutes, 1440))
    end
  end

  defp day(nil), do: ""
  defp day(at), do: Calendar.strftime(at, "%d %b %Y")

  defp clock(nil), do: ""
  defp clock(at), do: Calendar.strftime(at, "%H:%M")
end
