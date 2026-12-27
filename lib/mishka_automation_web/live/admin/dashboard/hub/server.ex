# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Server do
  @moduledoc """
  One outside server of the MCP hub (#66, #183, design board Server) at
  `/admin/dashboard/automation/hub/servers/:id?tab=`: its health, its tools with what each may do
  on the site, its sign-ins, its calls, and its limits.

  Its tabs and head buttons are parts of `automation.hub.server`
  (`MishkaAutomation.Events.hub_server_page/0`) on `"dashboard:page_parts"`: the hub's own from
  `MishkaAutomation.Hooks.HubPage` (Overview, Tools, Sign-ins or Key, Calls, Safety; Sign in,
  Check now, Refresh its tools, Edit, Rotate the key, Pause or Turn it on, Remove), and an
  extension adds its own the same way, given the server as `record` and `%{actor:, site_id:,
  record:, sign_ins:, signed_in?:, heads:, tools:}`. A part of the site (the CMS or an extension) has its
  own page, `MishkaAutomationWeb.Live.Admin.Dashboard.Hub.SiteServer`.

    * Edit opens the server's form (`MishkaAutomation.HubServer :edit`): its address, sign-in,
      tools and limits; an empty key keeps the sealed one. Saving reads its tools again.
    * Change the limits, on the Safety tab, changes what the hub does around a call and nothing
      else (`MishkaAutomation.Hub.Page.ServerLimitsForm`), so its tools are not read again.
    * Pause asks first; Remove asks why (a reason is needed): its tools leave the hub at once, its
      key and every sign-in are deleted, its calls stay in the log.

    * A tool that says it only reads is confirmed from its row of the Tools tab (ADR 0046), which
      asks why; the tool confirmed is the one the page showed when it asked.

  A site admin opens their site's servers; a master any site's. Another site's server or a wrong
  id reads as "not here".

  A call of the Calls tab opens in its drawer (`MishkaAutomationWeb.Hub.Calls`).

  Live: it follows the site's hub and its tool choices (`topics/1`); a change of the server (its
  health moves, its tools are read) or a call reads it again, once for a burst.

  ## Test ids

  `automation-hub-server-page`, `hub-server-head-<key>`, `hub-server-not-here`,
  `hub-server-health`, `hub-server-window`, `hub-server-save`, `hub-server-limits-window`, `hub-operations-window`,
  `hub-server-limits-save`; the tabs' own in
  `MishkaAutomationWeb.Hub.ServerTabs`.
  """

  use MishkaCmsCore.ExtensionLiveView

  # A key or a secret is typed on this page, so no event of it is logged, whatever the host's
  # `:filter_parameters`: Phoenix's `use Phoenix.LiveView, log: false`, which the core's `use`
  # does not pass on.
  @phoenix_live_opts Keyword.put(@phoenix_live_opts, :log, false)

  on_mount(MishkaAutomationWeb.SecretPage)

  require Ash.Query

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub.server")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :server})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{Numbers, Servers}
  alias MishkaAutomation.Hub.Page.{Facts, ServerKeyForm, ServerLimitsForm}
  alias MishkaAutomation.{HubServer, HubSignIn, Topics}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{Components, Leave, RecordSite, Routes, UIAdapter}

  alias MishkaAutomationWeb.Hub.{Actions, Calls, PickWindow, ServerCells, ServerTabs}

  alias MishkaAutomationWeb.Library.ToolChanges
  alias MishkaCmsCore.Runtime.Idna
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.hub_server_page()
  @window "hub-server-window"
  @key_window "hub-server-key-window"
  @limits_window "hub-server-limits-window"
  @by [added_by: [:email, :name], key_changed_by: [:email, :name]]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Outside server"), id: id, params: %{})
      |> assign(editing?: false, rotating_key?: false, limiting?: false)
      |> assign(picking?: false, form_round: 0)
      |> assign(numbers: AsyncResult.loading(), confirming: nil, call: nil)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach()
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &reload/1, halt: false)

    {:ok, new_socket}
  end

  defp load(socket) do
    user = socket.assigns.current_user

    case read(user, socket.assigns.id) do
      {:ok, server} ->
        {count, mine?} = sign_ins(server, user)
        server = Ash.Resource.put_metadata(server, :sign_ins, count)

        context = %{
          actor: user,
          site_id: user.site_id,
          record: server,
          sign_ins: count,
          signed_in?: mine?
        }

        socket
        |> assign(server: server, page_title: server.name)
        |> heads(context)
        |> read_numbers()

      _not_here ->
        assign(socket, server: nil, tabs: [], header_parts: [], context: %{})
    end
  end

  # The head's buttons the reader has now, whose keys the tabs draw their own by; its hub tools as
  # the site's settings in memory leave them; and the tabs, whose counts follow the server.
  defp heads(socket, context) do
    parts = PageParts.all(@page, :header_action, context)
    tools = hub_tools(context.record)

    context =
      Map.merge(context, %{
        heads: Enum.map(parts, & &1.key),
        tools: tools,
        tools_note: ServerTabs.tools_note(context.record, tools)
      })

    assign(socket,
      header_parts: parts,
      context: context,
      tabs: PageParts.all(@page, :tab, context)
    )
  end

  defp hub_tools(%{removed_at: %DateTime{}}), do: []
  defp hub_tools(server), do: Servers.hub_tools(server)

  @doc """
  What the page follows for `site_id`: the site's hub (`MishkaAutomation.Topics.hub/1`) and its
  tool settings (`MishkaAutomation.Settings.StandIns.topics/1`), so a tool set to Never in the
  Library says so here at once.
  """
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(site_id), do: Topics.hub(site_id) ++ StandIns.topics(site_id)

  defp reload(socket) do
    new_socket = load(socket)
    ServerTabs.reread(new_socket.assigns[:tab])
    new_socket
  end

  defp tools_changed(%{assigns: %{server: %HubServer{}, context: context}} = socket) do
    ServerTabs.reread(socket.assigns[:tab])
    heads(socket, context)
  end

  defp tools_changed(socket), do: socket

  # The Overview's numbers of the day, from the call log of this server's tools: one aggregate
  # read; and, while it does not answer, the workflows' steps that use it (one read more).
  defp read_numbers(%{assigns: %{server: server}} = socket) do
    case connected?(socket) do
      true ->
        Panel.read(socket, :numbers, fn -> numbers(server) end)

      false ->
        socket
    end
  end

  defp numbers(server) do
    with {:ok, numbers} <- Numbers.of(server.site_id, server: server.prefix),
         {:ok, steps} <- waiting(server),
         do: {:ok, Map.put(numbers, :waiting, steps)}
  end

  defp waiting(%{health: :unreachable, removed_at: nil} = server) do
    with {:ok, steps} <- Numbers.server_steps(server.site_id, [server.prefix]),
         do: {:ok, Map.get(steps, server.prefix)}
  end

  defp waiting(_server), do: {:ok, nil}

  defp read(%{site_id: nil} = user, id),
    do: Ash.get(HubServer, id, action: :master_get, actor: user, load: [{:site, [:name]} | @by])

  defp read(user, id),
    do:
      Ash.get(HubServer, id,
        actor: user,
        tenant: user.site_id,
        load: [:added_by_text, :key_changed_by_text]
      )

  defp sign_ins(server, user) do
    case Servers.per_person?(server.auth) do
      true ->
        rows =
          HubSignIn
          |> Ash.Query.filter(server_id == ^server.id and not is_nil(sealed_token))
          |> Ash.Query.select([:id, :user_id])
          |> Ash.read!(authorize?: false, tenant: server.site_id)

        {length(rows), Enum.any?(rows, &(&1.user_id == user.id))}

      false ->
        {0, false}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab"]))
      |> assign(tab: RecordPage.tab(socket.assigns.tabs, params))

    {:noreply, new_socket}
  end

  ## Presses

  @impl true
  def handle_event("head_" <> key, params, socket) do
    new_socket =
      socket.assigns.header_parts
      |> PageParts.handle(key, socket, params)
      |> settle()

    {:noreply, new_socket}
  end

  def handle_event("hub_do_pause", params, %{assigns: %{server: %HubServer{} = server}} = socket),
    do:
      {:noreply,
       act(socket, :pause, %{why: trimmed(params["reason"])}, gettext("It is paused."),
         undo: {:hub_resume, server.id}
       )}

  def handle_event("hub_ask_end_sign_in", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Actions.ask_end_sign_in(socket, id, "hub_do_end_sign_in", %{"id" => id})}

  def handle_event("hub_do_end_sign_in", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, socket |> Actions.end_sign_in(id) |> load()}

  def handle_event(
        "hub_do_remove",
        %{"reason" => why},
        %{assigns: %{server: %HubServer{}}} = socket
      ),
      do:
        {:noreply,
         act(
           socket,
           :remove,
           %{why: trimmed(why)},
           gettext("It is removed. Its tools left the hub.")
         )}

  def handle_event(
        "confirm_reads",
        %{"tool" => name},
        %{assigns: %{server: %HubServer{} = server}} = socket
      ) do
    case Servers.listed_tool(server, name) do
      nil -> {:noreply, socket}
      tool -> {:noreply, socket |> assign(:confirming, tool) |> ToolChanges.ask_reads(tool)}
    end
  end

  def handle_event(
        "do_confirm_reads",
        params,
        %{assigns: %{confirming: %{} = tool, server: %HubServer{}}} = socket
      ),
      do: {:noreply, confirm_reads(socket, tool, params["reason"])}

  def handle_event("hub_limits", params, %{assigns: %{server: %HubServer{}}} = socket),
    do: {:noreply, Actions.change_limits(socket, params)}

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Calls.open(socket, id)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp confirm_reads(socket, tool, reason) do
    %{current_user: user, server: server} = socket.assigns

    case ToolChanges.reads(user, server.site_id, tool, true, reason) do
      :ok ->
        read = socket |> assign(:confirming, nil) |> load()

        {tone, text} =
          read.assigns.server |> Servers.listed_tool(tool.name) |> ToolChanges.reads_text()

        Toast.push(read, tone, text)

      {:error, _refused} ->
        Toast.push(
          socket,
          :error,
          gettext("You may not change what a tool may do. It needs the Automation settings area.")
        )
    end
  end

  defp act(socket, action, args, done, toast \\ []) do
    server = socket.assigns.server
    user = socket.assigns.current_user

    result =
      server
      |> Ash.Changeset.for_update(action, args, actor: user, tenant: server.site_id)
      |> Ash.update()

    case result do
      {:ok, _changed} ->
        socket |> load() |> Toast.push(:ok, done, toast)

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be done. Say why, then try again."))
    end
  end

  defp trimmed(nil), do: nil
  defp trimmed(text), do: String.trim(text)

  # A press may hand back the server an action answered, without who added it: those were read
  # with the page.
  defp settle(%{assigns: %{server: %HubServer{} = server, context: %{record: read}}} = socket) do
    kept = [:site, :added_by, :added_by_text, :key_changed_by, :key_changed_by_text]

    server =
      server
      |> Map.merge(Map.take(read, kept))
      |> Ash.Resource.put_metadata(:sign_ins, sign_ins_of(read))

    socket
    |> assign(:server, server)
    |> heads(%{socket.assigns.context | record: server})
  end

  defp settle(socket), do: socket

  defp sign_ins_of(%{__metadata__: metadata}), do: Map.get(metadata, :sign_ins, 0)

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :update, %HubServer{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:editing?, false)
      |> load()
      |> Toast.push(:ok, gettext("Saved. The hub reads its tools again."))

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:hub_resume, id}}, %{assigns: %{server: %{id: id}}} = socket),
    do: {:noreply, act(socket, :resume, %{}, gettext("It runs again."))}

  def handle_info({:form_saved, :create, %ServerKeyForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@key_window)
      |> assign(:rotating_key?, false)
      |> load()
      |> Toast.push(:ok, gettext("It has a new key. The old one stopped."))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %ServerLimitsForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@limits_window)
      |> assign(:limiting?, false)
      |> load()

    {:noreply,
     Toast.push(
       new_socket,
       :ok,
       gettext("The limits of \"{$name}\" are saved.", name: new_socket.assigns.server.name)
     )}
  end

  def handle_info({:operations_picked, {:ok, way, count}}, socket),
    do: {:noreply, socket |> load() |> Toast.push(:ok, PickWindow.said(way, count))}

  def handle_info({:operations_picked, {:error, sentence}}, socket),
    do: {:noreply, Toast.push(socket, :error, sentence)}

  def handle_info({:form_cancelled, ServerLimitsForm}, socket) do
    new_socket =
      socket
      |> Windows.close(@limits_window)
      |> assign(:limiting?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, ServerKeyForm}, socket) do
    new_socket =
      socket
      |> Windows.close(@key_window)
      |> assign(:rotating_key?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubServer}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:editing?, false)

    {:noreply, new_socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:hub_" <> _rest} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &reload/1)}

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &tools_changed/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## Drawing

  @impl true
  def render(%{server: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-server-page">
      <RecordPage.not_here
        title={gettext("This server is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may belong to another site, or the address may be wrong.")
          )
        }
        back={gettext("Back to the MCP hub")}
        navigate={Routes.hub_path()}
        testid="hub-server-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    server = assigns.server

    assigns =
      assigns
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(server))
      |> assign(
        :tab_links,
        RecordPage.tab_links(
          assigns.tabs,
          server,
          Routes.hub_server_path(server.id),
          assigns.params
        )
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-server-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.frame
        title={@server.name}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("MCP hub"), navigate: Routes.hub_path()},
          %{label: gettext("Server")}
        ]}
        title_class={Components.serif_font()}
        testid="hub-server"
      >
        <:pill>
          <span
            class="inline-flex items-center gap-1.5 rounded-full bg-[#f2f1ec] px-2.5 py-1 text-[11px] font-bold text-[#3a382f]"
            data-testid="hub-server-health"
            data-health={(@server.removed_at && "removed") || ServerCells.shown_health(@server)}
          >
            <span class={[
              "h-1.5 w-1.5 rounded-full",
              ServerCells.dot(ServerCells.shown_health(@server))
            ]}></span>
            {(@server.removed_at && gettext("Removed")) || ServerCells.shown_health_text(@server)}
          </span>
          <Components.chip testid="hub-server-group">
            {Facts.group_label(@server.group)}
          </Components.chip>
          <Components.chip testid="hub-server-auth">
            {ServerCells.auth_text(@server.auth)}
          </Components.chip>
          <Components.site_label :if={@site} name={@site} testid="hub-server-site" />
        </:pill>
        <:sub>
          <span class={Components.mono_font()}>{Idna.display(@server.url)}</span>
          <span data-testid="hub-server-sub">
            · {ServerCells.kind_text(@server.kind)}{added_by_text(@server)}
          </span>
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={(part.tone == :danger && :danger_outline) || :secondary}
            class="h-10!"
            icon={part.icon}
            phx-click={"head_" <> part.key}
            phx-disable-with={busy_text(part.key)}
            data-testid={"hub-server-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
        <ServerTabs.banner server={@server} numbers={@numbers} heads={@context.heads} />
        <ServerTabs.tiles
          tools={length(@context.tools)}
          note={@context.tools_note}
          numbers={@numbers}
        />
        <RecordPage.tabs tabs={@tab_links} tab={@tab && @tab.key} />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"hub-server-tab-" <> @tab.key}
          record={@server}
          context={Map.put(@context, :numbers, @numbers)}
        />
      </RecordPage.frame>

      <.server_window :if={@editing?} round={@form_round} user={@current_user} server={@server} />
      <.key_window :if={@rotating_key?} round={@form_round} user={@current_user} server={@server} />
      <.limits_window :if={@limiting?} round={@form_round} user={@current_user} server={@server} />
      <PickWindow.window :if={@picking?} round={@form_round} user={@current_user} server={@server} />
      <Calls.drawer call={@call} />

      <Leave.guard dirty?={Leave.typed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:server, :map, required: true)

  defp server_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-server-form-#{assigns.round}")
      |> assign(:resource, HubServer)

    ~H"""
    <UIAdapter.window
      id="hub-server-window"
      icon="server"
      title={gettext("Edit \"{$name}\"", name: @server.name)}
      sub={gettext("Saving reads its tools again. An empty key keeps the one it has.")}
      request_close={Windows.ask_close("hub-server-window")}
      class="sm:w-[min(820px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        record_id={@server.id}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("hub-server-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-server-save"
        >
          {gettext("Save the server")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp added_by_text(server) do
    case ServerTabs.added_name(server) do
      nil -> ""
      name -> " · " <> gettext("added by {$who}", who: name)
    end
  end

  # What a head button says while the server is asked.
  defp busy_text("check"), do: gettext("Checking…")
  defp busy_text("refresh"), do: gettext("Reading its tools…")
  defp busy_text(_key), do: nil

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:server, :map, required: true)

  defp key_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-server-key-form-#{assigns.round}")
      |> assign(:resource, ServerKeyForm)

    ~H"""
    <UIAdapter.window
      id="hub-server-key-window"
      icon="key"
      title={gettext("Rotate the key of \"{$name}\"", name: @server.name)}
      sub={gettext("Paste the new key the server gave you. The old key stops when you save.")}
      request_close={Windows.ask_close("hub-server-key-window")}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={%{server_id: @server.id}}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("hub-server-key-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-server-key-save"
        >
          {gettext("Save the new key")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:server, :map, required: true)

  defp limits_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-server-limits-form-#{assigns.round}")
      |> assign(:resource, ServerLimitsForm)
      |> assign(:defaults, ServerLimitsForm.defaults(assigns.server))

    ~H"""
    <UIAdapter.window
      id="hub-server-limits-window"
      icon="sliders"
      title={gettext("Limits of \"{$name}\"", name: @server.name)}
      sub={gettext("What the hub does before and around every call to this server.")}
      request_close={Windows.ask_close("hub-server-limits-window")}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("hub-server-limits-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-server-limits-save"
        >
          {gettext("Save the limits")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
