# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.SiteServer do
  @moduledoc """
  One inside server of the MCP hub (#66, design board Server) at
  `/admin/dashboard/automation/hub/site-servers/:key?tab=`: the CMS or an extension whose actions
  are tools, by the name its tools give as their source (`Routes.hub_site_server_path/2`).

  Its tabs and head buttons are parts of `automation.hub.site_server`
  (`MishkaAutomation.Events.hub_site_server_page/0`) on `"dashboard:page_parts"`: the hub's own from
  `MishkaAutomation.Hooks.HubPage` (Overview, Tools, Sign-ins, Calls, Safety,
  `MishkaAutomationWeb.Hub.SiteServerTabs`), and an extension adds its own the same way, given the
  server as `record` (`MishkaAutomation.Hub.Page.Facts.site_server/3`) and `%{actor:, site_id:,
  record:, numbers:}`.

  It is code of the site, so there is nothing to edit, pause or remove: those three are drawn pale,
  each with its reason, which a press says too. Its tools are changed one by one in the Library.

  A site admin sees the tools they may see on their site; a master on All sites every site's calls.
  An unknown name reads as "not here".

  Live: it follows the hub's calls and the site's tool settings; a change reads its numbers again,
  once for a burst.

  ## Test ids

  `automation-hub-site-server-page`, `hub-site-server`, `hub-site-server-health` (`data-health`),
  `hub-site-server-pale-<edit|pause|remove>`, `hub-site-server-head-<key>`,
  `hub-site-server-not-here`, the call drawer's (`MishkaAutomationWeb.Hub.Calls`); the tabs' own in
  `MishkaAutomationWeb.Hub.SiteServerTabs`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.hub.site_server")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.{Calls, CallsBlock, ServerCells, ServerTabs, ServerTools}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.hub_site_server_page()

  @impl true
  def mount(%{"key" => key}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Server"), key: key, reader: user, tab: nil)
      |> assign(params: %{}, numbers: AsyncResult.loading(), call: nil)
      |> Windows.attach()
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &reload/1, halt: false)

    {:ok, new_socket}
  end

  @doc """
  What the page follows for `site_id`: the site's hub (`MishkaAutomation.Topics.hub/1`) and its
  tool settings (`MishkaAutomation.Settings.StandIns.topics/1`).
  """
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(site_id), do: Topics.hub(site_id) ++ StandIns.topics(site_id)

  defp load(%{assigns: %{reader: user}} = socket) do
    case Facts.site_server(user, user.site_id, socket.assigns.key) do
      {:ok, server} ->
        context = %{actor: user, site_id: user.site_id, record: server}

        socket
        |> assign(server: server, page_title: server.name, context: context)
        |> assign(:tools_note, ServerTabs.standing_note(server.listed, user.site_id))
        |> assign(tabs: PageParts.all(@page, :tab, context))
        |> assign(header_parts: PageParts.all(@page, :header_action, context))
        |> read_numbers()

      {:error, :not_found} ->
        assign(socket, server: nil, tabs: [], header_parts: [], context: %{})
    end
  end

  # One aggregate over the calls of its tools, once the page is connected.
  defp read_numbers(%{assigns: %{server: server, reader: user}} = socket) do
    case connected?(socket) do
      true ->
        scope = Numbers.scope(user, user.site_id)
        Panel.read(socket, :numbers, fn -> Numbers.of(scope, tools: server.names) end)

      false ->
        socket
    end
  end

  defp reload(socket) do
    new_socket = load(socket)
    reread(new_socket.assigns.tab)
    new_socket
  end

  defp reread(%{key: "calls"}), do: send_update(CallsBlock, id: "hub-server-calls", reread: true)
  defp reread(%{key: "tools"}), do: send_update(ServerTools, id: "hub-server-tools", reread: true)
  defp reread(_other), do: :ok

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab"]))
      |> assign(tab: RecordPage.tab(socket.assigns.tabs, params))

    {:noreply, new_socket}
  end

  @impl true
  def handle_event("head_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("hub_site_server_pale", %{"what" => what}, %{assigns: %{server: %{}}} = socket)
      when what in ["edit", "pause", "remove"],
      do: {:noreply, Toast.push(socket, :info, why_not(what, socket.assigns.server.name))}

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Calls.open(socket, id)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:hub_" <> _rest} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &reload/1)}

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &reload/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## Drawing

  @impl true
  def render(%{server: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-site-server-page">
      <RecordPage.not_here
        title={gettext("This server is not here")}
        text={gettext("Its extension may not be installed, or the address may be wrong.")}
        back={gettext("Back to the MCP hub")}
        navigate={Routes.hub_path()}
        testid="hub-site-server-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    server = numbered(assigns.server, assigns.numbers)

    assigns =
      assigns
      |> assign(:server, server)
      |> assign(
        :tab_links,
        RecordPage.tab_links(
          assigns.tabs,
          server,
          Routes.hub_site_server_path(server.key),
          assigns.params
        )
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-site-server-page">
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
        testid="hub-site-server"
      >
        <:pill>
          <span
            class="inline-flex items-center gap-1.5 rounded-full bg-[#f2f1ec] px-2.5 py-1 text-[11px] font-bold text-[#3a382f]"
            title={ServerCells.inside_health_title(@server)}
            data-testid="hub-site-server-health"
            data-health={@server.health}
          >
            <span class={["h-1.5 w-1.5 rounded-full", ServerCells.dot(@server.health)]}></span>
            {ServerCells.inside_health_text(@server)}
          </span>
          <Components.chip>{gettext("As the person")}</Components.chip>
        </:pill>
        <:sub>
          {gettext("A part of this site. Each call runs as the person who makes it.")}
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={(part.tone == :danger && :danger_outline) || :secondary}
            class="h-10!"
            icon={part.icon}
            phx-click={"head_" <> part.key}
            data-testid={"hub-site-server-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
          <Components.action_button
            :for={{what, label, icon} <- pale()}
            class="h-10! cursor-not-allowed opacity-50"
            icon={icon}
            aria-disabled="true"
            title={why_not(what, @server.name)}
            phx-click="hub_site_server_pale"
            phx-value-what={what}
            data-testid={"hub-site-server-pale-" <> what}
          >
            {label}
          </Components.action_button>
          <Components.action_button
            class="h-10!"
            navigate={Routes.library_path(source: @server.name)}
            data-testid="hub-site-server-library"
          >
            {gettext("Change its tools in the Library")}
          </Components.action_button>
        </:actions>
        <ServerTabs.tiles tools={@server.tools} note={@tools_note} numbers={@numbers} />
        <RecordPage.tabs tabs={@tab_links} tab={@tab && @tab.key} />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"hub-site-server-tab-" <> @tab.key}
          record={@server}
          context={Map.put(@context, :numbers, @numbers)}
        />
      </RecordPage.frame>

      <Calls.drawer call={@call} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # Its health with its calls of the last day, as its row on the hub says it.
  defp numbered(server, %AsyncResult{ok?: true, result: %{} = numbers}) do
    drawn = Map.take(numbers, [:calls, :failed, :bars, :first_hour, :usual_ms])
    Facts.numbered(server, drawn)
  end

  defp numbered(server, _unread), do: server

  defp pale,
    do: [
      {"edit", gettext("Edit"), "sliders"},
      {"pause", gettext("Pause"), "pause"},
      {"remove", gettext("Remove"), "trash"}
    ]

  defp why_not("edit", name),
    do:
      gettext(
        "\"{$name}\" is a part of this site: its address and sign-in are the ones of the CMS. Change what its tools may do in the Library.",
        name: name
      )

  defp why_not("pause", name),
    do:
      gettext(
        "\"{$name}\" is a part of this site and cannot be paused. Turn single tools off in the Library.",
        name: name
      )

  defp why_not("remove", name),
    do:
      gettext(
        "\"{$name}\" is a part of this site. It cannot be removed, only its tools can be turned off.",
        name: name
      )
end
