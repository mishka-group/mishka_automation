# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Index do
  @moduledoc """
  The MCP hub (#36, #181, design board Hub) at `/admin/dashboard/automation/hub?servers=&clients=`:
  one address for every agent, the clients that use it, its tool groups, the servers behind it,
  Automation's own tools, every call as it happens and a place to try the three tools an agent
  gets.

  The page is a frame. Every section is a `:panel` part of `automation.hub`
  (`MishkaAutomation.Events.hub_page/0`) on the core's `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`): the hub's own come from
  `MishkaAutomation.Hooks.HubPage`, and an extension adds its own the same way, drawn with the
  page's facts as `record` and `%{actor:, site_id:, origin:, servers:, live_held:}` as
  its `context`. A plugin on `"hub:sections"` (`MishkaAutomation.Events.hub_sections/0`) is handed
  `%{page:, context:, sections:}` and answers the sections to draw: it hides or reorders any of
  them. The head's buttons are `:header_action` parts of the same page.

  The facts (`MishkaAutomation.Hub.Page.Facts.read/3`) are read off the first paint
  (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`): three queries, the catalogue in memory. The
  Clients card (its four clients, then a link to every client at `Hub.Clients`) and the call log
  are gervaz tables (`MishkaAutomation.Resources.Fragments.HubClientAdmin`, `…HubCallAdmin`),
  read a page at a time, streamed and live.

  ## What the presses do

    * A server that does not answer shows a rose banner between the groups and the servers, with
      Open the server and Try again now (the same check as the row's refresh button, `hub_server_retry`).
    * New access key (the hub's keys area) opens a window with the key form; once saved, a drawer
      shows the clear key once, with Copy and "I saved it". Closing it drops the key from the page:
      it is never shown again, anywhere.
    * Under Try it, Access keys opens the Clients page; OAuth clients, Per-user sign-ins and Long
      results open a drawer that reads what the site has when it opens
      (`MishkaAutomation.Hub.Page.Facts.ways_in/2`, two queries): the agents signed in (the
      Clients table kept to agents), whether agents may register themselves and how many did; the
      outside servers where each person signs in, each with how many did and a link to it; the
      most records a read hands an agent (`MishkaAutomation.Hub.Call.limit/0`) and each outside
      server's own limit.
    * A built-in MCP's card opens its page (`Hub.Mcp`). New MCP (the hub's manage area, in the
      head and above the MCPs) opens a window with the MCP's form; once made, its page opens.
      A "Made here" row's Pause pauses it with Undo, Resume resumes it, Delete asks why first.
    * A built-in MCP's Turn off (the hub's manage area) asks first, naming the live keys and
      sign-ins that wait; its card then stays, muted and Off, with Turn on (#198, ADR 0028). It
      is never deleted: it is code. A master on All sites turns it off or on for every site that
      does not set its own.
    * A call of the log opens its drawer: its tool, client, person, outcome and what it kept.
    * The servers' All / Inside / Outside are in the address (`servers=out`), and so are the
      Clients card's Connected now / All (`clients=all`): the card shows four clients of its tab,
      and "See all N clients" opens the Clients page on the same filter.

  A site admin sees their site; a master the site picked, or on All sites every site's clients
  and calls with each one's site (the day's numbers are per site, so the address card asks to pick
  one). Another site's clients and calls are never read: the reads take the reader's site as the
  tenant, and the resources' policies keep a person who holds only the keys area to their own.

  Live: it follows the site's clients and calls (`MishkaAutomation.Topics.hub/1`): a new key or
  call slides into its table, and the numbers are read again once for a burst of changes. The
  Live button of the head holds them. A tool turned off or set to Never on the site reads the
  counts again too, and a master's closing or opening of sites to MCPs without sign-in reads the
  "Made here" rows again, so an open MCP on a closed site says "Closed by a master". A built-in MCP
  turned off or on, on this page or another, reads the facts again, so every open hub page draws
  its card at once.

  When the page's facts cannot be read, each section drawn only from them (the address card, Tool
  groups, Servers behind the hub, the workflows and Try it) says so with Try again, which reads
  them again (the core's `panel_retry`); Clients and Every call read their own tables and stay.

  Below 640px it is the phone design: one column, the address card first.

  ## Test ids

  `automation-hub-page`, `hub-section-<key>`, `hub-section-unread`, `hub-section-retry`,
  `hub-head-<key>` (each head button),
  `hub-key-window`, `hub-key-save`, `hub-key-drawer`, `hub-key-token`, `hub-key-copy`,
  `hub-key-done`, `hub-drawer`, `hub-drawer-call`, `hub-call-refusal` (the sentence a refused
  call was answered); the sections' own in `MishkaAutomationWeb.Hub.Sections` and
  `MishkaAutomationWeb.Hub.Tryout`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{Call, Catalog, Numbers, RuleForm, Rules}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubCall, HubClient, HubMcp, HubServer, Topics}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.{Actions, Cells, KeyWindow, McpWindow, RuleWindow, Sections}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, Panel, Windows}
  alias MishkaGervaz.Toast
  alias MishkaInstaller.Event.Hook
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.hub_page()
  @key_window "hub-key-window"
  @server_window "hub-server-window"
  @key_drawer "hub-key-drawer"
  @drawer "hub-drawer"
  @defaults %{"servers" => "all", "clients" => "connected"}

  @impl true
  def mount(_params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)
    context = %{actor: user, site_id: user.site_id}
    header_parts = PageParts.all(@page, :header_action, context)

    new_socket =
      socket
      |> assign(page_title: gettext("MCP hub"), origin: nil, started?: false, reader: user)
      |> assign(hub: AsyncResult.loading(), mcp_numbers: AsyncResult.loading())
      |> assign(servers: "all", clients: "connected")
      |> assign(drawer: nil, call: nil, new_key: nil, making_key?: false, form_round: 0)
      |> assign(adding_server?: false, ways_in: AsyncResult.loading(), mcp_form: nil)
      |> assign(registration?: HubSettings.registration?(user.site_id))
      |> assign(manage?: Enum.any?(header_parts, &(&1.key == "automation.hub.new_mcp")))
      |> assign(header_parts: header_parts)
      |> assign(sections: sections(context))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> assign(rule_form?: false, rule_edit: nil, agent_source: "all", agent_shown: %{})
      |> MishkaAutomationWeb.Live.tables(&hub_topics/1, &read_soon/1, halt: false)

    # A plugin of "hub:rules" started or stopped changes the card too (the installer's own
    # broadcast, `MishkaAutomation.Hub.Rules.changed?/1`).
    if connected?(socket), do: MishkaInstaller.subscribe("event")

    {:ok, new_socket}
  end

  @doc """
  What the page follows for `site_id`: its clients, calls and servers, its MCPs, its rules for
  agents (`MishkaAutomation.Topics.hub_rules/1`) and its tool settings
  (`MishkaAutomation.Settings.StandIns.topics/1`), so a tool turned off or set to Never leaves the
  counts at once.
  """
  @spec hub_topics(String.t() | nil) :: [String.t()]
  def hub_topics(site_id),
    do:
      Topics.hub(site_id) ++
        Topics.hub_mcps(site_id) ++ Topics.hub_rules(site_id) ++ StandIns.topics(site_id)

  @doc """
  The sections of the page for `context`: the `:panel` parts of `automation.hub`, as the plugins of
  `"hub:sections"` leave them.
  """
  @spec sections(map()) :: [PageParts.Part.t()]
  def sections(context) do
    parts = PageParts.all(@page, :panel, context)

    case Hook.call(MishkaAutomation.Events.hub_sections(), %{
           page: @page,
           context: context,
           sections: parts
         }) do
      %{sections: kept} when is_list(kept) -> Enum.filter(kept, &is_struct(&1, PageParts.Part))
      _other -> parts
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(origin: Facts.origin(socket.assigns.current_user.site_id))
      |> assign(servers: Helpers.pick(params["servers"], ~w(all in out), "all"))
      |> assign(clients: Helpers.pick(params["clients"], ~w(connected all), "connected"))
      |> assign(try: tried(params["try"]))
      |> read_first()
      |> asked_to_add(params["add"])

    {:noreply, new_socket}
  end

  # The Library's Connect a tool server opens the hub with `?add=server`: its Add a server window
  # opens for a person who sees that button, once the page is connected.
  defp asked_to_add(socket, "server") do
    case connected?(socket) and
           Enum.any?(socket.assigns.header_parts, &(&1.key == "automation.hub.add_server")) do
      true ->
        PageParts.handle(socket.assigns.header_parts, "automation.hub.add_server", socket, %{})

      false ->
        socket
    end
  end

  defp asked_to_add(socket, _add), do: socket

  # A tool's own page opens the hub with `?try=<name>`: Try it has it picked.
  defp tried(name) when is_binary(name) and byte_size(name) in 1..200, do: name
  defp tried(_name), do: nil

  defp read_first(%{assigns: %{started?: false}} = socket) do
    case connected?(socket) do
      true -> socket |> assign(started?: true) |> read_facts()
      false -> socket
    end
  end

  defp read_first(socket), do: socket

  defp read_facts(socket) do
    user = socket.assigns.current_user
    origin = socket.assigns.origin

    socket
    |> Panel.read(:hub, fn -> Facts.read(user, user.site_id, origin) end)
    |> Panel.read(:mcp_numbers, fn -> built_in_numbers(user.site_id) end)
  end

  # The built-in MCPs' people and calls today: two reads for them all, none on All sites, where
  # the cards ask to pick a site.
  defp built_in_numbers(site_id),
    do: Numbers.by_group(site_id, Enum.map(Catalog.groups(), & &1.key))

  defp read_soon(socket) do
    send_update(MishkaGervaz.Table.Web.Live,
      id: Sections.clients_table(socket.assigns.clients),
      gervaz_refresh: true
    )

    read_facts(socket)
  end

  defp page_path(socket, changes) do
    query =
      %{"servers" => socket.assigns.servers, "clients" => socket.assigns.clients}
      |> Map.merge(changes)
      |> Enum.reject(fn {key, value} -> value in [nil, Map.fetch!(@defaults, key)] end)
      |> Enum.sort()

    Routes.hub_path(query)
  end

  ## Presses

  @impl true
  def handle_event("head_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("hub_servers_view", %{"view" => view}, socket),
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"servers" => view}))}

  def handle_event("hub_clients_view", %{"view" => view}, socket),
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"clients" => view}))}

  def handle_event("hub_mcp_new", params, %{assigns: %{manage?: true}} = socket),
    do: {:noreply, Actions.new_mcp(socket, params)}

  def handle_event("hub_mcp_pause", %{"id" => _id} = params, socket),
    do: {:noreply, Actions.pause_mcp(socket, params)}

  def handle_event("hub_mcp_resume", %{"id" => _id} = params, socket),
    do: {:noreply, Actions.resume_mcp(socket, params)}

  def handle_event("hub_mcp_ask_remove", %{"id" => _id} = params, socket),
    do: {:noreply, Actions.ask_remove_mcp(socket, params)}

  def handle_event("hub_mcp_remove", %{"id" => id} = params, socket) when is_binary(id) do
    {_done, new_socket} = Actions.remove_mcp(socket, id, params["reason"])
    {:noreply, new_socket}
  end

  def handle_event("hub_mcp_restore", %{"id" => _id} = params, socket),
    do: {:noreply, Actions.restore_mcp(socket, params)}

  def handle_event("hub_mcp_ask_permanent_destroy", %{"id" => _id} = params, socket),
    do: {:noreply, Actions.ask_permanent_destroy_mcp(socket, params)}

  def handle_event("hub_mcp_permanent_destroy", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Actions.permanent_destroy_mcp(socket, id)}

  def handle_event("hub_group_ask_off", %{"key" => _key} = params, socket),
    do: {:noreply, Actions.ask_group_off(socket, params)}

  def handle_event("hub_group_off", %{"key" => key}, socket) when is_binary(key),
    do: {:noreply, Actions.switch_group(socket, key, true)}

  def handle_event("hub_group_on", %{"key" => _key} = params, socket),
    do: {:noreply, Actions.group_on(socket, params)}

  def handle_event("hub_rule_new", _params, socket) do
    new_socket =
      case McpWindow.manage?(socket.assigns.current_user) do
        true ->
          socket
          |> assign(rule_form?: true, rule_edit: nil)
          |> update(:form_round, &(&1 + 1))
          |> Windows.open(RuleWindow.id())

        false ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_event("hub_rule_ask_remove", %{"id" => id}, socket) when is_binary(id) do
    confirm = [
      title: gettext("Take this rule away?"),
      body:
        gettext(
          "Agents get more freedom with what it covers, from their next call. It waits under Archived, where it can be restored. The activity log keeps who took it away and why."
        ),
      tone: :danger,
      confirm_label: gettext("Take it away"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Agents may start runs again"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "hub_rule_remove", %{"id" => id})}
  end

  def handle_event("hub_rule_remove", %{"id" => id} = params, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      case Rules.remove(user, user.site_id, id, params["reason"]) do
        :ok ->
          socket
          |> Toast.push(
            :ok,
            gettext(
              "The rule was taken away. Agents read it on their next call. It waits under Archived, where it can be restored."
            )
          )
          |> read_facts()

        {:error, _error} ->
          Toast.push(
            socket,
            :error,
            gettext("It could not be taken away. Say why, then try again.")
          )
      end

    {:noreply, new_socket}
  end

  def handle_event("hub_rule_permanent_destroy", %{"id" => id}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      case McpWindow.manage?(user) && Rules.permanent_destroy(user, user.site_id, id) do
        :ok ->
          socket
          |> Toast.push(:ok, gettext("The archived rule is deleted permanently."))
          |> read_facts()

        _refused ->
          Toast.push(socket, :error, gettext("It could not be deleted permanently."))
      end

    {:noreply, new_socket}
  end

  def handle_event("hub_agent_source", %{"source" => source}, socket)
      when is_binary(source) and byte_size(source) in 1..120 do
    new_socket =
      socket
      |> assign(:agent_source, source)
      |> assign(:agent_shown, Map.take(socket.assigns.agent_shown, ["person"]))

    {:noreply, new_socket}
  end

  def handle_event("hub_agent_more", %{"box" => box}, socket)
      when box in ~w(see change person),
      do:
        {:noreply,
         update(socket, :agent_shown, fn shown ->
           Map.update(
             shown,
             box,
             Sections.first_rows() + Sections.more_rows(),
             &(&1 + Sections.more_rows())
           )
         end)}

  def handle_event("hub_agent_less", %{"box" => box}, socket)
      when box in ~w(see change person),
      do: {:noreply, update(socket, :agent_shown, &Map.delete(&1, box))}

  def handle_event("hub_more", %{"what" => "keys"}, socket),
    do: {:noreply, push_navigate(socket, to: Routes.hub_clients_path())}

  def handle_event("hub_more", %{"what" => what}, socket) when what in ~w(oauth sign_ins long) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(:drawer, {:more, what})
      |> Panel.read(:ways_in, fn -> Facts.ways_in(user, user.site_id) end)
      |> Windows.open(@drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event("hub_server_retry", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Actions.check_listed(socket, id)}

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id) do
    new_socket =
      case read_call(socket.assigns.current_user, id) do
        {:ok, call} ->
          socket
          |> assign(drawer: {:call, id}, call: call)
          |> Windows.open(@drawer, :drawer)

        _gone ->
          Toast.push(socket, :error, gettext("This call could not be read."))
      end

    {:noreply, new_socket}
  end

  def handle_event("hub_key_done", _params, socket) do
    new_socket =
      socket
      |> assign(:new_key, nil)
      |> Windows.close(@key_drawer)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp read_call(%{site_id: nil} = user, id),
    do: Ash.get(HubCall, id, action: :master_get, actor: user, load: [client: [:name]])

  defp read_call(user, id),
    do: Ash.get(HubCall, id, actor: user, tenant: user.site_id, load: [client: [:name]])

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :create, %HubClient{} = client}, socket) do
    new_socket =
      socket
      |> Windows.close(@key_window)
      |> assign(:making_key?, false)
      |> assign(:new_key, KeyWindow.made(client))
      |> Windows.open(@key_drawer, :drawer)
      |> read_facts()

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %HubServer{} = server}, socket) do
    new_socket =
      socket
      |> Windows.close(@server_window)
      |> assign(:adding_server?, false)
      |> push_navigate(to: Routes.hub_server_path(server.id))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %HubMcp{} = mcp}, socket) do
    new_socket =
      socket
      |> Windows.close(McpWindow.id())
      |> assign(:mcp_form, nil)
      |> push_navigate(to: Routes.hub_mcp_path(mcp.key, site: site_query(socket, mcp)))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubMcp}, socket) do
    new_socket =
      socket
      |> Windows.close(McpWindow.id())
      |> assign(:mcp_form, nil)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %RuleForm{}}, socket) do
    said =
      case socket.assigns.rule_edit do
        nil -> gettext("The rule was added. Every agent reads it on its next call.")
        _rule -> gettext("The rule was changed. Every agent reads it on its next call.")
      end

    new_socket =
      socket
      |> Windows.close(RuleWindow.id())
      |> assign(rule_form?: false, rule_edit: nil)
      |> Toast.push(:ok, said)
      |> read_facts()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, RuleForm}, socket) do
    new_socket =
      socket
      |> Windows.close(RuleWindow.id())
      |> assign(rule_form?: false, rule_edit: nil)

    {:noreply, new_socket}
  end

  def handle_info({:row_action, "hub_rule_edit", %{"id" => id}}, socket) when is_binary(id) do
    user = socket.assigns.current_user
    source = if is_nil(user.site_id), do: :master, else: :site

    new_socket =
      case {McpWindow.manage?(user), Kept.find(user.site_id, id, source)} do
        {true, {:ok, rule}} ->
          socket
          |> assign(rule_form?: true, rule_edit: rule)
          |> update(:form_round, &(&1 + 1))
          |> Windows.open(RuleWindow.id())

        _not_here ->
          Toast.push(socket, :error, gettext("This rule cannot be changed here."))
      end

    {:noreply, new_socket}
  end

  def handle_info({:row_action, "hub_rule_ask_remove", %{"id" => id} = params}, socket)
      when is_binary(id),
      do: handle_event("hub_rule_ask_remove", params, socket)

  def handle_info({:row_action, "hub_rule_ask_permanent_destroy", %{"id" => id}}, socket)
      when is_binary(id) do
    confirm = [
      title: gettext("Permanently delete this rule?"),
      body:
        gettext(
          "This cannot be undone. It is archived, so no agent reads it now; the activity log keeps its lines."
        ),
      tone: :danger,
      confirm_label: gettext("Delete permanently")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "hub_rule_permanent_destroy", %{"id" => id})}
  end

  def handle_info({:row_action, "hub_rule_restore", %{"id" => id}}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      case Rules.restore(user, user.site_id, id) do
        :ok ->
          socket
          |> Toast.push(:ok, gettext("The rule is back. Agents read it on their next call."))
          |> read_facts()

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be put back."))
      end

    {:noreply, new_socket}
  end

  def handle_info(message, socket)
      when is_tuple(message) and elem(message, 0) == :hub_rules,
      do: {:noreply, rules_changed(socket)}

  def handle_info(%{channel: "event"} = message, socket) do
    case Rules.changed?(message) do
      true -> {:noreply, rules_changed(socket)}
      false -> {:noreply, socket}
    end
  end

  def handle_info({:toast_undo, {:hub_mcp_resume, id}}, socket),
    do: {:noreply, Actions.resume_mcp(socket, %{"id" => id})}

  def handle_info({:form_cancelled, HubServer}, socket) do
    new_socket =
      socket
      |> Windows.close(@server_window)
      |> assign(:adding_server?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubClient}, socket) do
    new_socket =
      socket
      |> Windows.close(@key_window)
      |> assign(:making_key?, false)

    {:noreply, new_socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:hub_" <> _rest} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_soon/1)}

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &read_facts/1)}

  def handle_info({:automation_settings, _site_id, "automation.hub.group_off." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &read_facts/1)}

  # A master closed or opened sites to MCPs without sign-in: the rows of open MCPs say so at once.
  def handle_info({:automation_settings, nil, key}, socket) do
    if key == MishkaAutomation.Hub.Open.sites_key(),
      do:
        send_update(MishkaGervaz.Table.Web.Live, id: Sections.mcps_table(), gervaz_refresh: true)

    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp site_query(%{assigns: %{current_user: %{site_id: nil}}}, mcp), do: mcp.site_id
  defp site_query(_socket, _mcp), do: nil

  ## Drawing

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:context, %{
        actor: assigns.reader,
        site_id: assigns.current_user.site_id,
        origin: assigns.origin,
        manage?: assigns.manage?,
        registration?: assigns.registration?,
        mcp_numbers: assigns.mcp_numbers,
        servers: assigns.servers,
        clients: assigns.clients,
        try: assigns[:try],
        live_held: assigns[:live_held],
        agent: %{source: assigns.agent_source, shown: assigns.agent_shown}
      })
      |> assign(:drawer_words, drawer_words(assigns.drawer, assigns.hub, assigns.origin))

    ~H"""
    <div class="relative flex flex-col gap-4" data-testid="automation-hub-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("MCP hub")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Library"), navigate: Routes.library_path()},
          %{label: gettext("MCP hub")}
        ]}
      >
        <:sub>
          {gettext(
            "Claude Code and other agents connect to one address. Each sees only the tools its person may use, and every call is logged."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={(part.key == "automation.hub.new_mcp" && :primary) || :secondary}
            icon={part.icon}
            phx-click={"head_" <> part.key}
            class="max-[640px]:h-11 phx-click-loading:cursor-wait phx-click-loading:opacity-60"
            data-testid={"hub-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <div class="grid grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] items-stretch gap-4 max-[1180px]:grid-cols-1">
        <div
          :for={part <- shown(@sections, @hub)}
          class={["flex min-w-0 flex-col *:flex-auto", part.area == "wide" && "col-span-full"]}
          data-testid={"hub-section-" <> part.key}
        >
          <.unread :if={unread?(@hub, part)} part={part} />
          <PageParts.part
            :if={!unread?(@hub, part)}
            part={part}
            id={"hub-part-" <> String.replace(part.key, ".", "-")}
            record={@hub}
            context={@context}
          />
        </div>
      </div>

      <KeyWindow.window
        :if={@making_key?}
        round={@form_round}
        user={@current_user}
        defaults={KeyWindow.defaults(@current_user.site_id)}
      />

      <RuleWindow.window
        :if={@rule_form?}
        round={@form_round}
        user={@current_user}
        site_id={@current_user.site_id}
        target={@rule_edit && "rule:" <> @rule_edit.id}
        rule={@rule_edit}
      />

      <McpWindow.window
        :if={@mcp_form == :new}
        round={@form_round}
        user={@current_user}
        site_id={@current_user.site_id}
      />

      <.server_window
        :if={@adding_server?}
        round={@form_round}
        user={@current_user}
        site_id={@current_user.site_id}
      />

      <KeyWindow.drawer new_key={@new_key} registration?={@registration?} />

      <Windows.drawer
        id="hub-drawer"
        title={@drawer_words.title}
        sub={@drawer_words.sub}
        icon={@drawer_words.icon}
        ui={UIAdapter}
        data-testid="hub-drawer"
      >
        <.drawer_body
          drawer={@drawer}
          hub={@hub}
          call={@call}
          origin={@origin}
          ways_in={@ways_in}
          actor={@current_user}
        />
        <:actions>
          <Components.action_button
            :if={@drawer_words[:copy]}
            phx-click={LivePage.copy(@drawer_words.copy)}
            data-testid="hub-drawer-copy"
          >
            {gettext("Copy the address")}
          </Components.action_button>
          <Components.action_button variant={:primary} phx-click={Windows.ask_close("hub-drawer")}>
            {gettext("Close")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # The hub's own sections drawn only from the page's facts: while their read failed each says so,
  # with Try again. Clients and Every call read their own tables and stay; another extension's
  # section is given the read as it is and draws its own.
  @from_facts ~w(automation.hub.address automation.hub.mcps automation.hub.servers
                 automation.hub.workflows automation.hub.tryout)

  defp unread?(%AsyncResult{ok?: false, loading: nil, failed: failed}, %{key: key})
       when not is_nil(failed),
       do: key in @from_facts

  defp unread?(_hub, _part), do: false

  attr(:part, :map, required: true)

  defp unread(assigns) do
    ~H"""
    <Components.card
      title={Gettext.dgettext(MishkaCmsCore.Gettext, "default", @part.label)}
      testid="hub-section-unread"
    >
      <div role="alert" class="flex flex-wrap items-center gap-3">
        <p class="m-0 flex-auto text-[13px] font-semibold text-[#a23a52]">
          {gettext("This part could not be read.")}
        </p>
        <button
          type="button"
          phx-click="panel_retry"
          phx-value-key="hub"
          class="h-9 cursor-pointer rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f] hover:bg-[#f7f6f3]"
          data-testid="hub-section-retry"
        >
          {gettext("Try again")}
        </button>
      </div>
    </Components.card>
    """
  end

  # The banner of a server that does not answer is drawn only while the facts say one does not.
  # The rules changed: the card's facts and the rules table are read again.
  defp rules_changed(socket) do
    send_update(MishkaGervaz.Table.Web.Live, id: "hub-rules-table", gervaz_refresh: true)
    read_facts(socket)
  end

  defp shown(sections, %AsyncResult{ok?: true, result: %{unreachable: [_server | _more]}}),
    do: sections

  defp shown(sections, _hub), do: Enum.reject(sections, &(&1.key == "automation.hub.down"))

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:site_id, :string, default: nil)

  defp server_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-server-form-#{assigns.round}")
      |> assign(:resource, HubServer)
      |> assign(:defaults, (assigns.site_id && %{site_id: assigns.site_id}) || %{})

    ~H"""
    <UIAdapter.window
      id="hub-server-window"
      icon="server"
      title={gettext("Add a server")}
      sub={
        gettext(
          "An outside MCP server. Its tools join the hub beside the CMS's, under this site's choices, checks and log."
        )
      }
      request_close={Windows.ask_close("hub-server-window")}
      class="sm:w-[min(820px,calc(100vw-48px))]"
      steady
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
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("The hub reads its tools right after it is saved.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close("hub-server-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-server-add"
        >
          {gettext("Add the server")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:drawer, :any, required: true)
  attr(:hub, AsyncResult, required: true)
  attr(:call, :any, default: nil)
  attr(:origin, :string, default: nil)
  attr(:ways_in, AsyncResult, default: nil)
  attr(:actor, :map, default: nil)

  defp drawer_body(%{drawer: {:call, _id}, call: %HubCall{}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-drawer-call">
      <Components.drawer_section title={gettext("The call")}>
        <Components.drawer_rows
          rows={[
            {gettext("Tool"), @call.tool},
            {gettext("Client"), Cells.client_name(@call)},
            {gettext("Tool group"), Facts.group_label(@call.group)},
            {gettext("How it ended"), Cells.outcome_text(@call)},
            {gettext("Took"), Cells.ms_text(@call)},
            {gettext("At"), Calendar.strftime(@call.inserted_at, "%-d %b %Y, %H:%M:%S UTC")}
          ]}
          mono={[gettext("Tool")]}
        />
      </Components.drawer_section>
      <Components.drawer_section
        :if={HubCall.refusal(@call)}
        title={gettext("What the hub answered")}
        testid="hub-call-refusal"
      >
        <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {HubCall.refusal(@call)}
        </p>
      </Components.drawer_section>
      <Components.drawer_section :if={@call.args != %{}} title={gettext("What it asked")}>
        <Components.drawer_rows rows={kept_rows(@call.args)} />
      </Components.drawer_section>
      <Components.drawer_section
        :if={@call.answer != %{} and !HubCall.refusal(@call)}
        title={gettext("What it kept of the answer")}
      >
        <Components.drawer_rows rows={kept_rows(@call.answer)} />
      </Components.drawer_section>
      <Components.drawer_note tone={:mute}>
        {gettext(
          "The log keeps only short identifiers, never a title, a body or a secret. It is kept {$days} days.",
          days: HubCall.keep_days()
        )}
      </Components.drawer_note>
      <.link
        :if={@call.card_id}
        navigate={Routes.decisions_path(@call.card_id)}
        class="text-xs font-extrabold text-[#4f4bcc] no-underline"
      >
        {gettext("Open its decision card")}
      </.link>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:more, what}} = assigns) do
    assigns = assign(assigns, what: what, site?: is_binary(assigns.actor.site_id))

    ~H"""
    <div class="flex flex-col gap-4" data-testid={"hub-drawer-" <> @what}>
      <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">{more_text(@what)}</p>
      <Components.drawer_note :if={!@site?} tone={:mute}>
        {gettext("Pick a site first: what an agent may use is each site's own.")}
      </Components.drawer_note>
      <Panel.panel :let={ways} :if={@site?} async={@ways_in} key={:ways_in} rows={2}>
        <.ways what={@what} ways={ways} actor={@actor} />
      </Panel.panel>
    </div>
    """
  end

  defp drawer_body(assigns) do
    ~H"""
    """
  end

  defp kept_rows(map) do
    map
    |> Enum.sort()
    |> Enum.map(fn {key, value} -> {to_string(key), to_string(value)} end)
  end

  defp more_text("oauth"),
    do:
      gettext(
        "An agent signs in as a person in a browser on their machine, and no key is stored. The person approves it on the site's consent page each time; it then shows under Clients as an agent, and Revoke ends its sign-in at once."
      )

  defp more_text("sign_ins"),
    do:
      gettext(
        "A person signs in to an outside server with their own account, and a call there runs as that person. Until they sign in on the server's page, they do not see its tools."
      )

  defp more_text("long"),
    do:
      gettext(
        "A tool that reads hands an agent at most {$count} records, with how many there are and how many were left out, so an answer never floods a model. The full rows stay where they are.",
        count: Call.limit()
      )

  attr(:what, :string, required: true)
  attr(:ways, :map, required: true)
  attr(:actor, :map, required: true)

  # What the site has for one way in: its agents, the servers each person signs in at, or the
  # outside servers' own limits.
  defp ways(%{what: "oauth"} = assigns) do
    assigns = assign(assigns, :resource, HubClient)

    ~H"""
    <Components.drawer_rows rows={[
      {gettext("Agents may register themselves"),
       (@ways.registration && gettext("On")) || gettext("Off")},
      {gettext("Agents registered on this site"), to_string(@ways.registered)}
    ]} />
    <Components.drawer_section title={gettext("Signed in")}>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="hub-oauth-agents"
        resource={@resource}
        current_user={@actor}
        fixed_filters={%{kind: "agent"}}
      />
    </Components.drawer_section>
    """
  end

  defp ways(%{what: "sign_ins"} = assigns) do
    assigns = assign(assigns, :servers, Enum.filter(assigns.ways.servers, & &1.per_person))

    ~H"""
    <Components.drawer_section title={gettext("Servers where each person signs in")}>
      <div class="flex flex-col gap-1.5">
        <.link
          :for={server <- @servers}
          navigate={Routes.hub_server_path(server.id)}
          class="mk-row flex items-center justify-between rounded-lg px-1.5 py-[5px] no-underline"
          data-testid="hub-drawer-sign-in-server"
        >
          <span class="text-[12.5px] font-bold text-[#17161a]">{server.name}</span>
          <span class="text-[11.5px] font-semibold text-[#6f6d68]">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 person signed in}}\n* {{{$count} people signed in}}",
              count: server.signed_in
            )}
          </span>
        </.link>
        <span :if={@servers == []} class="text-[12px] font-medium text-[#6f6d68]">
          {gettext("No outside server of this site asks each person to sign in.")}
        </span>
      </div>
    </Components.drawer_section>
    """
  end

  defp ways(%{what: "long"} = assigns) do
    ~H"""
    <Components.drawer_section title={gettext("Each outside server shortens an answer longer than")}>
      <Components.drawer_rows
        :if={@ways.servers != []}
        rows={
          for server <- @ways.servers,
              do: {server.name, gettext("{$count} tokens", count: server.shorten_after)}
        }
      />
      <span :if={@ways.servers == []} class="text-[12px] font-medium text-[#6f6d68]">
        {gettext("No outside server on this site yet.")}
      </span>
    </Components.drawer_section>
    """
  end

  defp drawer_words({:call, _id}, _hub, _origin),
    do: %{title: gettext("A call through the hub"), sub: nil, icon: "data"}

  defp drawer_words({:more, "oauth"}, _hub, _origin),
    do: %{title: gettext("OAuth clients"), sub: nil, icon: "lock"}

  defp drawer_words({:more, "sign_ins"}, _hub, _origin),
    do: %{title: gettext("Per-user sign-ins"), sub: nil, icon: "users"}

  defp drawer_words({:more, "long"}, _hub, _origin),
    do: %{title: gettext("Long results"), sub: nil, icon: "sliders"}

  defp drawer_words(_drawer, _hub, _origin),
    do: %{title: gettext("MCP hub"), sub: nil, icon: "info"}
end
