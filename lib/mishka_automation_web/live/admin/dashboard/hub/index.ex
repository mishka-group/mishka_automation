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
      (`MishkaAutomation.Hub.Page.Facts.ways_in/3`, two queries; for a master on All sites every
      site's, each with its site, and a Site filter): the agents signed in (the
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
    * A call of the log opens its drawer (`MishkaAutomationWeb.Hub.Calls`): its tool, key, person,
      site, outcome, rule, timing, run and what it kept, on All sites too.
    * The servers' All / Inside / Outside are in the address (`servers=out`), and so are the
      Clients card's Connected now / All (`clients=all`): the card shows four clients of its tab,
      and "See all N clients" opens the Clients page on the same filter.

  A site admin sees their site; a master the site picked, or on All sites every site's clients
  and calls with each one's site, and the day's numbers of every site together
  (`MishkaAutomation.Hub.Numbers.scope/2`, the same queries over every site). Another site's clients and calls are never read: the reads take the reader's site as the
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

  On a site without the hub (`MishkaAutomation.Hub.Auth.closed_reason/1`: Automation not set up,
  switched off in the installer or by its own switch) the page still opens, says why in a notice
  that links to the Overview, offers no New key, New MCP or Add a server (the head's and the MCPs'
  own), and its address card does not claim the servers answer and shows no tool total and no
  agent setup: the door answers 404 there, and a save would be refused
  (`MishkaAutomation.Resources.Validations.HubOnSite`). The built-in MCP cards stay, read only
  with no Turn off, so the admin still sees what the hub would offer. A master on All sites sees
  the page as always.

  Below 640px it is the phone design: one column, the address card first.

  ## Test ids

  `automation-hub-page`, `hub-section-<key>`, `hub-section-unread`, `hub-section-retry`,
  `hub-head-<key>` (each head button),
  `hub-key-window`, `hub-key-save`, `hub-key-drawer`, `hub-key-token`, `hub-key-copy`,
  `hub-key-done`, `hub-drawer`, `hub-closed` (with `data-reason`), the call drawer's
  (`MishkaAutomationWeb.Hub.Calls`); the sections' own in `MishkaAutomationWeb.Hub.Sections` and
  `MishkaAutomationWeb.Hub.Tryout`.
  """

  # A key or a secret is typed on this page, so no event of it is logged, whatever the host's
  # `:filter_parameters`.
  use MishkaCmsCore.ExtensionLiveView, log: false

  on_mount(MishkaAutomationWeb.SecretPage)

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{AnswerSize, Auth, Call, Catalog, Numbers, RuleForm, RuleRows, Rules}
  alias MishkaAutomation.Hub.Page.{Facts, LongResultsForm, ToolArgs}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubClient, HubMcp, HubServer, Topics, Wait}
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Evals.Pill

  alias MishkaAutomationWeb.Hub.{
    Actions,
    Calls,
    KeyWindow,
    McpWindow,
    RuleWindow,
    Sections,
    Tried,
    Tryout
  }

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, Windows}
  alias MishkaGervaz.Toast
  alias MishkaInstaller.Event.Hook
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.hub_page()
  @key_window "hub-key-window"
  @server_window "hub-server-window"
  @long_window "hub-long-window"
  @key_drawer "hub-key-drawer"
  @drawer "hub-drawer"
  @ways_most 20
  @limits SidebarMenu.permissions("automation.settings")
  @defaults %{"servers" => "all", "clients" => "connected"}

  @impl true
  def mount(_params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)
    context = %{actor: user, site_id: user.site_id}
    header_parts = PageParts.all(@page, :header_action, context)
    closed = closed_on(user.site_id)

    new_socket =
      socket
      |> assign(page_title: gettext("MCP hub"), origin: nil, started?: false, reader: user)
      |> assign(hub: AsyncResult.loading(), mcp_numbers: AsyncResult.loading())
      |> assign(servers: "all", clients: "connected")
      |> assign(drawer: nil, call: nil, new_key: nil, making_key?: false, form_round: 0)
      |> assign(
        adding_server?: false,
        shortening?: false,
        ways_in: AsyncResult.loading(),
        ways_site: nil,
        ways_most: @ways_most,
        mcp_form: nil
      )
      |> assign(registration?: HubSettings.registration?(user.site_id))
      |> assign(manage?: Enum.any?(header_parts, &(&1.key == "automation.hub.new_mcp")))
      |> assign(header_parts: makes(header_parts, closed), closed: closed)
      |> assign(sections: sections(context))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["add"])
      |> Toast.attach()
      |> assign(rule_form?: false, rule_edit: nil, rule_site: nil)
      |> assign(agent_source: "all", agent_shown: %{})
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
        Topics.cards(site_id) ++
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
      |> assign(:try, tried(params["try"]))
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
    |> Panel.read(:mcp_numbers, fn -> built_in_numbers(user) end)
  end

  # The built-in MCPs' people and calls today: two reads for them all, every site's together for
  # a master on All sites.
  defp built_in_numbers(user),
    do: Numbers.by_group(Numbers.scope(user, user.site_id), Enum.map(Catalog.groups(), & &1.key))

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

  def handle_event("hub_mcp_new", params, %{assigns: %{manage?: true, closed: nil}} = socket),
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
    user = socket.assigns.current_user

    new_socket =
      case McpWindow.manage?(user) do
        true ->
          socket
          |> assign(rule_form?: true, rule_edit: nil, rule_site: user.site_id)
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
      case on_rule(user, id, &Rules.remove(user, &1, id, params["reason"])) do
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
      case McpWindow.manage?(user) && on_rule(user, id, &Rules.permanent_destroy(user, &1, id)) do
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

  # Who may change the site's limits gets the form; anyone else reads what holds.
  def handle_event("hub_more", %{"what" => "long"} = params, socket) do
    case AccessPermissions.match?(socket.assigns.reader, %{}, permissions: @limits) do
      true ->
        new_socket =
          socket
          |> assign(:shortening?, true)
          |> update(:form_round, &(&1 + 1))
          |> Windows.open(@long_window)

        {:noreply, new_socket}

      false ->
        {:noreply, more_drawer(socket, params["what"])}
    end
  end

  def handle_event("hub_more", %{"what" => what}, socket) when what in ~w(oauth sign_ins),
    do: {:noreply, more_drawer(socket, what)}

  def handle_event("hub_ways_more", _params, %{assigns: %{drawer: {:more, what}}} = socket) do
    new_socket = socket |> update(:ways_most, &(&1 + @ways_most)) |> read_ways(what)
    {:noreply, new_socket}
  end

  def handle_event("hub_server_retry", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Actions.check_listed(socket, id)}

  def handle_event("hub_coding", _params, socket),
    do: {:noreply, push_navigate(socket, to: Routes.agents_path())}

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Calls.open(socket, id)}

  # Escape reaches every window of the page, the hidden ones too: a drawer with no key closes nothing.
  def handle_event("hub_key_done", _params, %{assigns: %{new_key: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("hub_key_done", _params, socket) do
    new_socket =
      socket
      |> assign(:new_key, nil)
      |> Windows.close(@key_drawer)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the page hears

  @impl true
  # The drawer's Site: a master reads every site's, or one's.
  def handle_info({:site_picked, site_id}, %{assigns: %{drawer: {:more, what}}} = socket) do
    new_socket =
      socket
      |> assign(ways_site: site_id, ways_most: @ways_most)
      |> read_ways(what)

    {:noreply, new_socket}
  end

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

  def handle_info({:form_saved, :create, %LongResultsForm{max: max}}, socket) do
    new_socket =
      socket
      |> Windows.close(@long_window)
      |> assign(:shortening?, false)
      |> Toast.push(
        :ok,
        gettext("Answers longer than {$count :number} tokens are shortened.", count: max)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, LongResultsForm}, socket) do
    new_socket =
      socket
      |> Windows.close(@long_window)
      |> assign(:shortening?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubMcp}, socket) do
    new_socket =
      socket
      |> Windows.close(McpWindow.id())
      |> assign(:mcp_form, nil)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %ToolArgs{} = form}, socket) do
    :ok = Tryout.called(form)
    {:noreply, socket}
  end

  def handle_info({:form_failed, "hub-tryout-args-" <> _tool = form_id, _failure}, socket),
    do: {:noreply, MishkaAutomationWeb.Helpers.to_refused(socket, form_id)}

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

    new_socket =
      case {McpWindow.manage?(user), on_rule(user, id, &kept_rule(&1, id))} do
        {true, {:ok, rule, site_id}} ->
          socket
          |> assign(rule_form?: true, rule_edit: rule, rule_site: site_id)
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
          "This cannot be taken back. It is archived, so no agent reads it now; the activity log keeps its lines."
        ),
      tone: :danger,
      confirm_label: gettext("Delete permanently")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "hub_rule_permanent_destroy", %{"id" => id})}
  end

  def handle_info({:row_action, "hub_rule_restore", %{"id" => id}}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    new_socket =
      case on_rule(user, id, &Rules.restore(user, &1, id)) do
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

  # The card a tried call waits for was answered: Try it shows the answer.
  def handle_info(%Phoenix.Socket.Broadcast{payload: %{data: %Wait{id: id}}}, socket) do
    :ok = Tried.changed(Tryout.component(), id)
    {:noreply, socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:hub_" <> _rest} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_soon/1)}

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &read_facts/1)}

  def handle_info({:automation_settings, _site_id, "automation.hub.group_off." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &read_facts/1)}

  # A master closed or opened sites to MCPs without sign-in: the rows of open MCPs say so at once.
  def handle_info({:automation_settings, nil, key}, socket) do
    if key == MishkaAutomation.Hub.Open.closed_key(),
      do:
        send_update(MishkaGervaz.Table.Web.Live, id: Sections.mcps_table(), gervaz_refresh: true)

    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp site_query(%{assigns: %{current_user: %{site_id: nil}}}, mcp), do: mcp.site_id
  defp site_query(_socket, _mcp), do: nil

  # Why the reader's site has no hub (`Auth.closed_reason/1`); nil on All sites, where there is no
  # one site to ask.
  defp closed_on(nil), do: nil
  defp closed_on(site_id), do: Auth.closed_reason(site_id)

  # The head's buttons on a site without the hub: none that makes a key, an MCP or a server, since
  # its save would be refused and its door answers 404.
  defp makes(parts, nil), do: parts

  defp makes(parts, _closed),
    do:
      Enum.reject(
        parts,
        &(&1.key in ~w(automation.hub.new_key automation.hub.new_mcp automation.hub.add_server))
      )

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
        closed: assigns.closed,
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
          <.live_component
            module={Pill}
            id="hub-evals"
            user={@current_user}
            view={{:part, :hub}}
          />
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

      <.closed_notice :if={@closed} reason={@closed} />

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
        site_id={@rule_site}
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
      <.long_window
        :if={@shortening?}
        round={@form_round}
        user={@current_user}
        site_id={@current_user.site_id}
      />

      <Calls.drawer call={@call} />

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
          origin={@origin}
          ways_in={@ways_in}
          ways_site={@ways_site}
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

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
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

  defp more_drawer(socket, what) do
    socket
    |> assign(drawer: {:more, what}, ways_site: nil, ways_most: @ways_most)
    |> read_ways(what)
    |> Windows.open(@drawer, :drawer)
  end

  defp read_ways(%{assigns: %{current_user: user, ways_site: picked}} = socket, what) do
    opts = [most: socket.assigns.ways_most, per_person: what == "sign_ins"]
    actor = Scope.on_site(user, picked)
    Panel.read(socket, :ways_in, fn -> Facts.ways_in(actor, actor.site_id, opts) end)
  end

  # The banner of a server that does not answer is drawn only while the facts say one does not.
  # The rules changed: the card's facts and the rules table are read again.
  # A rule is changed on its own site, which its row says: a master on All sites reaches every site's.
  defp on_rule(%{site_id: nil} = master, id, change) do
    case RuleRows.site_of_rule(master, id) do
      {:ok, site_id} -> change.(site_id)
      {:error, :not_found} -> {:error, :not_found}
    end
  end

  defp on_rule(%{site_id: site_id}, _id, change), do: change.(site_id)

  defp kept_rule(site_id, id) do
    source = if is_nil(site_id), do: :master, else: :site

    with {:ok, rule} <- Kept.find(site_id, id, source), do: {:ok, rule, site_id}
  end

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

  defp long_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-long-form-#{assigns.round}")
      |> assign(:resource, LongResultsForm)
      |> assign(:defaults, LongResultsForm.defaults(assigns.site_id))

    ~H"""
    <UIAdapter.window
      id="hub-long-window"
      icon="sliders"
      title={gettext("Long results")}
      sub={gettext("A tool can answer with far more text than a model should read.")}
      request_close={Windows.ask_close("hub-long-window")}
      class="sm:w-[min(600px,calc(100vw-48px))]"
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
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]" data-testid="hub-long-reach">
          {(@site_id && gettext("An outside server has its own limit, on its page.")) ||
            gettext("For every site that did not choose its own.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close("hub-long-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-long-save"
        >
          {gettext("Save")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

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

  attr(:reason, :atom, required: true)

  # The notice of a site without the hub, with the way back to the Overview.
  defp closed_notice(assigns) do
    ~H"""
    <Components.banner tone={:warn} icon="info" testid="hub-closed">
      <span data-reason={@reason}>{closed_text(@reason)}</span>
      <:actions>
        <.link
          navigate={Routes.overview_path()}
          class="text-xs font-extrabold text-[#4f4bcc] no-underline"
          data-testid="hub-closed-overview"
        >
          {gettext("Open the Overview")}
        </.link>
      </:actions>
    </Components.banner>
    """
  end

  defp closed_text(:not_installed),
    do:
      gettext(
        "Automation is not set up on this site, so it has no MCP hub: no key or MCP can be made here, and agents cannot reach its address. The Overview sets it up."
      )

  defp closed_text(:off),
    do:
      gettext(
        "Automation is switched off for this site in the installer, so it has no MCP hub: no key or MCP can be made here, and agents cannot reach its address."
      )

  defp closed_text(:switched_off),
    do:
      gettext(
        "Automation is turned off on this site, so it has no MCP hub: no key or MCP can be made here, and agents cannot reach its address."
      )

  attr(:drawer, :any, required: true)
  attr(:hub, AsyncResult, required: true)
  attr(:origin, :string, default: nil)
  attr(:ways_in, AsyncResult, default: nil)
  attr(:ways_site, :string, default: nil)
  attr(:actor, :map, default: nil)

  defp drawer_body(%{drawer: {:more, what}} = assigns) do
    site_id = assigns.actor.site_id || assigns.ways_site

    assigns =
      assign(assigns, what: what, site_id: site_id, master?: is_nil(assigns.actor.site_id))

    ~H"""
    <div class="flex flex-col gap-4" data-testid={"hub-drawer-" <> @what}>
      <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">{more_text(@what)}</p>
      <Components.drawer_note :if={@what == "long"} tone={:info} testid="hub-drawer-long-now">
        {long_now(@site_id)}
      </Components.drawer_note>
      <div :if={@master?} class="flex items-center gap-3" data-testid="hub-drawer-site">
        <span class="text-[12.5px] font-bold text-[#3a382f]">{gettext("Site")}</span>
        <.live_component
          module={SitePick}
          id="hub-drawer-site-pick"
          current_user={@actor}
          chosen={@ways_site || AdminSite.all()}
          told={true}
          testid="hub-drawer-site-pick"
        />
      </div>
      <Panel.panel :let={ways} async={@ways_in} key={:ways_in} rows={2}>
        <.ways what={@what} ways={ways} actor={@actor} site_id={@site_id} />
      </Panel.panel>
    </div>
    """
  end

  defp drawer_body(assigns) do
    ~H"""
    """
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
        "A tool that reads hands an agent at most one page of records, the read's own page size or {$count} when it names none, and says whether there are more, so an answer never floods a model. The full rows stay where they are.",
        count: Call.limit()
      )

  defp long_now(site_id) do
    tokens =
      gettext("Now: answers longer than {$count :number} tokens are shortened.",
        count: LongResultsForm.defaults(site_id).max
      )

    ends =
      (AnswerSize.of(site_id)[:ends] && gettext("A long text keeps its start and its end.")) ||
        gettext("A long text keeps its start.")

    whose = (is_nil(site_id) && [gettext("A site with its own value keeps it.")]) || []
    who = gettext("Who may change the Automation settings changes it here.")

    Enum.join([tokens, ends] ++ whose ++ [who], " ")
  end

  attr(:what, :string, required: true)
  attr(:ways, :map, required: true)
  attr(:actor, :map, required: true)
  attr(:site_id, :string, default: nil)

  # What the site has for one way in: its agents, the servers each person signs in at, or the
  # outside servers' own limits.
  defp ways(%{what: "oauth"} = assigns) do
    kept = Map.reject(%{kind: "agent", site: assigns.site_id}, &is_nil(elem(&1, 1)))
    assigns = assign(assigns, resource: HubClient, kept: kept)

    ~H"""
    <Components.drawer_rows
      :if={@site_id}
      rows={[
        {gettext("Agents may register themselves"),
         (@ways.registration && gettext("On")) || gettext("Off")},
        {gettext("Agents registered on this site"), Localized.number(@ways.registered)}
      ]}
    />
    <Components.drawer_section title={gettext("Signed in")}>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={"hub-oauth-agents-" <> (@site_id || "all")}
        resource={@resource}
        current_user={@actor}
        fixed_filters={@kept}
      />
    </Components.drawer_section>
    """
  end

  defp ways(%{what: "sign_ins"} = assigns) do
    ~H"""
    <Components.drawer_section title={gettext("Servers where each person signs in")}>
      <div class="flex flex-col gap-1.5">
        <.link
          :for={server <- @ways.servers}
          navigate={Routes.hub_server_path(server.id)}
          class="mk-row flex items-center justify-between rounded-lg px-1.5 py-[5px] no-underline"
          data-testid="hub-drawer-sign-in-server"
        >
          <span class="flex min-w-0 flex-wrap items-center gap-1.5">
            <span class="text-[12.5px] font-bold text-[#17161a]">{server.name}</span>
            <Components.site_label
              :if={server.site}
              name={server.site}
              testid="hub-drawer-server-site"
            />
          </span>
          <span class="text-[11.5px] font-semibold text-[#6f6d68]">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 person signed in}}\n* {{{$count} people signed in}}",
              count: server.signed_in
            )}
          </span>
        </.link>
        <span :if={@ways.servers == []} class="text-[12px] font-medium text-[#6f6d68]">
          {(@site_id && gettext("No outside server of this site asks each person to sign in.")) ||
            gettext("No outside server of any site asks each person to sign in.")}
        </span>
        <.ways_more :if={@ways.more?} />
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
              do:
                {server_name(server), gettext("{$count} tokens", count: server.shorten_after),
                 "hub-drawer-long-server"}
        }
      />
      <span :if={@ways.servers == []} class="text-[12px] font-medium text-[#6f6d68]">
        {(@site_id && gettext("No outside server on this site yet.")) ||
          gettext("No outside server on any site yet.")}
      </span>
      <.ways_more :if={@ways.more?} />
    </Components.drawer_section>
    """
  end

  defp server_name(%{name: name, site: nil}), do: name
  defp server_name(%{name: name, site: site}), do: "#{name} · #{site}"

  defp ways_more(assigns) do
    ~H"""
    <div class="flex justify-center pt-2">
      <button
        type="button"
        phx-click="hub_ways_more"
        class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        data-testid="hub-drawer-more"
      >
        {gettext("Show more servers")}
      </button>
    </div>
    """
  end

  defp drawer_words({:more, "oauth"}, _hub, _origin),
    do: %{title: gettext("OAuth clients"), sub: nil, icon: "lock"}

  defp drawer_words({:more, "sign_ins"}, _hub, _origin),
    do: %{title: gettext("Per-user sign-ins"), sub: nil, icon: "users"}

  defp drawer_words({:more, "long"}, _hub, _origin),
    do: %{title: gettext("Long results"), sub: nil, icon: "sliders"}

  defp drawer_words(_drawer, _hub, _origin),
    do: %{title: gettext("MCP hub"), sub: nil, icon: "info"}
end
