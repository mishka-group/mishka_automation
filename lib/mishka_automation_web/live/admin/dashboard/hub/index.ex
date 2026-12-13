# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Index do
  @moduledoc """
  The MCP hub (#36, #181, design board Hub) at `/admin/dashboard/automation/hub?clients=&servers=`:
  one address for every agent, the clients that use it, its tool groups, the servers behind it,
  Automation's own tools, every call as it happens and a place to try the three tools an agent
  gets.

  The page is a frame. Every section is a `:panel` part of `automation.hub`
  (`MishkaAutomation.Events.hub_page/0`) on the core's `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`): the hub's own come from
  `MishkaAutomation.Hooks.HubPage`, and an extension adds its own the same way, drawn with the
  page's facts as `record` and `%{actor:, site_id:, origin:, clients:, servers:, live_held:}` as
  its `context`. A plugin on `"hub:sections"` (`MishkaAutomation.Events.hub_sections/0`) is handed
  `%{page:, context:, sections:}` and answers the sections to draw: it hides or reorders any of
  them. The head's buttons are `:header_action` parts of the same page.

  The facts (`MishkaAutomation.Hub.Page.Facts.read/3`) are read off the first paint
  (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`): three queries, the catalogue in memory. The
  Clients and the call log are gervaz tables (`MishkaAutomation.Resources.Fragments.HubClientAdmin`,
  `…HubCallAdmin`), read a page at a time, streamed and live.

  ## What the presses do

    * New access key (the hub's keys area) opens a window with the key form; once saved, a drawer
      shows the clear key once, with Copy and "I saved it". Closing it drops the key from the page:
      it is never shown again, anywhere.
    * Add a server and Per-user sign-ins open a drawer saying what they will be and the issue they
      are planned in (#183); nothing made up stands in for them. OAuth clients says how an agent
      signs in (#175).
    * A tool group opens its drawer: its address with Copy, what it is for and what its list costs.
    * A call of the log opens its drawer: its tool, client, person, outcome and what it kept.
    * Connected now / All and the servers' All / Inside / Outside are in the address
      (`clients=all`, `servers=out`).

  A site admin sees their site; a master the site picked, or on All sites every site's clients
  and calls with each one's site (the day's numbers are per site, so the address card asks to pick
  one). Another site's clients and calls are never read: the reads take the reader's site as the
  tenant, and the resources' policies keep a person who holds only the keys area to their own.

  Live: it follows the site's clients and calls (`MishkaAutomation.Topics.hub/1`): a new key or
  call slides into its table, and the numbers are read again once for a burst of changes. The
  Live button of the head holds them.

  Below 640px it is the phone design: one column, the address card first.

  ## Test ids

  `automation-hub-page`, `hub-section-<key>`, `hub-head-<key>` (each head button),
  `hub-key-window`, `hub-key-save`, `hub-key-drawer`, `hub-key-token`, `hub-key-copy`,
  `hub-key-done`, `hub-drawer`; the sections' own in `MishkaAutomationWeb.Hub.Sections` and
  `MishkaAutomationWeb.Hub.Tryout`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, HubClient, HubServer, Topics}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.{Cells, Sections}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, Panel, Windows}
  alias MishkaGervaz.Toast
  alias MishkaInstaller.Event.Hook
  alias Phoenix.LiveView.{AsyncResult, JS}

  @page MishkaAutomation.Events.hub_page()
  @key_window "hub-key-window"
  @server_window "hub-server-window"
  @key_drawer "hub-key-drawer"
  @drawer "hub-drawer"
  @defaults %{"clients" => "on", "servers" => "all"}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    context = %{actor: user, site_id: user.site_id}

    new_socket =
      socket
      |> assign(page_title: gettext("MCP hub"), origin: nil, started?: false)
      |> assign(hub: AsyncResult.loading(), clients: "on", servers: "all")
      |> assign(drawer: nil, call: nil, new_key: nil, making_key?: false, form_round: 0)
      |> assign(adding_server?: false)
      |> assign(header_parts: PageParts.all(@page, :header_action, context))
      |> assign(sections: sections(context))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.tables(&Topics.hub/1, &read_soon/1, halt: false)

    {:ok, new_socket}
  end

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
  def handle_params(params, uri, socket) do
    url = URI.parse(uri)

    new_socket =
      socket
      |> assign(origin: origin(url))
      |> assign(clients: Helpers.pick(params["clients"], ~w(on all), "on"))
      |> assign(servers: Helpers.pick(params["servers"], ~w(all in out), "all"))
      |> assign(try: tried(params["try"]))
      |> read_first()

    {:noreply, new_socket}
  end

  # A tool's own page opens the hub with `?try=<name>`: Try it has it picked.
  defp tried(name) when is_binary(name) and byte_size(name) in 1..200, do: name
  defp tried(_name), do: nil

  defp origin(%URI{scheme: scheme, host: host, port: port}) do
    case {scheme, port} do
      {"http", 80} -> "http://#{host}"
      {"https", 443} -> "https://#{host}"
      {scheme, nil} -> "#{scheme}://#{host}"
      {scheme, port} -> "#{scheme}://#{host}:#{port}"
    end
  end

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
    Panel.read(socket, :hub, fn -> Facts.read(user, user.site_id, origin) end)
  end

  defp read_soon(socket), do: read_facts(socket)

  defp page_path(socket, changes) do
    query =
      %{"clients" => socket.assigns.clients, "servers" => socket.assigns.servers}
      |> Map.merge(changes)
      |> Enum.reject(fn {key, value} -> value in [nil, Map.fetch!(@defaults, key)] end)
      |> Enum.sort()

    Routes.hub_path(query)
  end

  ## Presses

  @impl true
  def handle_event("head_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("hub_clients_view", %{"view" => view}, socket),
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"clients" => view}))}

  def handle_event("hub_servers_view", %{"view" => view}, socket),
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"servers" => view}))}

  def handle_event("hub_group_open", %{"key" => key}, socket) do
    new_socket =
      socket
      |> assign(:drawer, {:group, key})
      |> Windows.open(@drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event("hub_more", %{"what" => "keys"}, socket),
    do: {:noreply, push_patch(socket, to: page_path(socket, %{"clients" => "all"}))}

  def handle_event("hub_more", %{"what" => what}, socket)
      when what in ~w(oauth sign_ins long servers) do
    new_socket =
      socket
      |> assign(:drawer, {:more, what})
      |> Windows.open(@drawer, :drawer)

    {:noreply, new_socket}
  end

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
      |> assign(:new_key, made(client, socket.assigns.origin))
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

  def handle_info(_message, socket), do: {:noreply, socket}

  defp made(client, origin) do
    %{
      name: client.name,
      group: client.group,
      read_only: client.read_only,
      token: client.__metadata__[:token],
      address: Facts.address(origin || "", client.group),
      ends_at: client.ends_at,
      id: client.id
    }
  end

  ## Drawing

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:context, %{
        actor: assigns.current_user,
        site_id: assigns.current_user.site_id,
        origin: assigns.origin,
        clients: assigns.clients,
        servers: assigns.servers,
        try: assigns[:try],
        live_held: assigns[:live_held]
      })
      |> assign(:drawer_words, drawer_words(assigns.drawer, assigns.hub, assigns.origin))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-page">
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
            variant={(part.key == "automation.hub.add_server" && :primary) || :secondary}
            icon={part.icon}
            phx-click={"head_" <> part.key}
            data-testid={"hub-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <div class="grid grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] items-stretch gap-4 max-[1180px]:grid-cols-1">
        <div
          :for={part <- @sections}
          class={["flex min-w-0 flex-col *:flex-auto", part.area == "wide" && "col-span-full"]}
          data-testid={"hub-section-" <> part.key}
        >
          <PageParts.part
            part={part}
            id={"hub-part-" <> String.replace(part.key, ".", "-")}
            record={@hub}
            context={@context}
          />
        </div>
      </div>

      <.key_window
        :if={@making_key?}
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

      <UIAdapter.drawer
        id="hub-key-drawer"
        title={
          (@new_key && gettext("The key \"{$name}\"", name: @new_key.name)) || gettext("The key")
        }
        sub={gettext("Shown once. Copy it now.")}
        icon="key"
        request_close={JS.push("hub_key_done")}
        data-testid="hub-key-drawer"
      >
        <div :if={@new_key} class="flex flex-col gap-4">
          <Components.drawer_section title={gettext("Key")}>
            <div class="rounded-xl bg-[#17161a] px-[13px] py-[11px]">
              <span
                class={[
                  Components.mono_font(),
                  "text-[12.5px] text-[#e8e6f0] [overflow-wrap:anywhere]"
                ]}
                data-testid="hub-key-token"
              >
                {@new_key.token}
              </span>
            </div>
          </Components.drawer_section>
          <Components.drawer_note tone={:warn}>
            {gettext(
              "This is the only time the key is readable. Put it where your script keeps its secrets, never in a repository."
            )}
          </Components.drawer_note>
          <Components.drawer_section title={gettext("How to use it")}>
            <div class={[
              Components.mono_font(),
              "whitespace-pre-wrap rounded-xl bg-[#17161a] px-[13px] py-[11px] text-[11.5px] text-[#e8e6f0] [overflow-wrap:anywhere]"
            ]}>
              {"curl #{@new_key.address} \\\n  -H \"Authorization: Bearer <key>\""}
            </div>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("What it is")}>
            <Components.drawer_rows rows={[
              {gettext("Tool group"), @new_key.group},
              {gettext("May"),
               (@new_key.read_only && gettext("read only")) || gettext("change things")},
              {gettext("Ends"), Calendar.strftime(@new_key.ends_at, "%-d %b %Y")}
            ]} />
          </Components.drawer_section>
        </div>
        <:actions>
          <Components.action_button
            :if={@new_key}
            phx-click={LivePage.copy(@new_key.token)}
            data-testid="hub-key-copy"
          >
            {gettext("Copy the key")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            phx-click="hub_key_done"
            data-testid="hub-key-done"
          >
            {gettext("I saved it")}
          </Components.action_button>
        </:actions>
      </UIAdapter.drawer>

      <Windows.drawer
        id="hub-drawer"
        title={@drawer_words.title}
        sub={@drawer_words.sub}
        icon={@drawer_words.icon}
        ui={UIAdapter}
        data-testid="hub-drawer"
      >
        <.drawer_body drawer={@drawer} hub={@hub} call={@call} origin={@origin} />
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

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:site_id, :string, default: nil)

  defp key_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-key-form-#{assigns.round}")
      |> assign(:resource, HubClient)
      |> assign(:defaults, key_defaults(assigns.site_id))

    ~H"""
    <UIAdapter.window
      id="hub-key-window"
      icon="key"
      title={gettext("New access key")}
      sub={
        gettext("For a script or CI. It acts as a person, with at most that person's permissions.")
      }
      request_close={Windows.ask_close("hub-key-window")}
      class="sm:w-[min(680px,calc(100vw-48px))]"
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
          {gettext(
            "The key is shown once, right after this. Only its first letters can be seen later."
          )}
        </span>
        <Components.action_button phx-click={Windows.ask_close("hub-key-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-key-save"
        >
          {gettext("Make the key")}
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
      class="sm:w-[min(680px,calc(100vw-48px))]"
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

  defp key_defaults(nil), do: %{group: "read", calls_a_minute: 60, ends_in_days: "90"}

  defp key_defaults(site_id),
    do: %{site_id: site_id, group: "read", calls_a_minute: 60, ends_in_days: "90"}

  attr(:drawer, :any, required: true)
  attr(:hub, AsyncResult, required: true)
  attr(:call, :any, default: nil)
  attr(:origin, :string, default: nil)

  defp drawer_body(%{drawer: {:group, key}} = assigns) do
    group = group(assigns.hub, key)
    assigns = assign(assigns, :group, group)

    ~H"""
    <div :if={@group} class="flex flex-col gap-4" data-testid="hub-drawer-group">
      <Components.drawer_section title={gettext("Address")}>
        <div class={[
          Components.mono_font(),
          "rounded-xl bg-[#17161a] px-[13px] py-[11px] text-[12px] text-[#e8e6f0] [overflow-wrap:anywhere]"
        ]}>
          {Facts.address(@origin || "", @group.path)}
        </div>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What it is for")}>
        <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {@group.summary}
          {(@group.mode == :search &&
              gettext(
                "A client that connects here gets a few fixed tools (find, describe, call) and searches the {$count} by words.",
                count: @group.tools
              )) ||
            gettext("A client that connects here gets the full list of its {$count} tools.",
              count: @group.tools
            )}
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What the list costs a model")}>
        <Components.drawer_rows rows={[
          {gettext("Tokens for the tool list, estimated"), to_string(@group.tokens)},
          {gettext("Share of a {$count}-token window", count: Facts.context()), "#{@group.share}%"},
          {gettext("Sent"),
           (@group.mode == :search && gettext("once, and it never grows")) ||
             gettext("with every request of the agent")}
        ]} />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Who may connect")}>
        <p class="m-0 text-[12.5px] font-medium text-[#3a382f]">
          {(@group.open_to == :site_user &&
              gettext("Every signed-in user of the site, for their own things.")) ||
            gettext("People who work in this site's admin, and masters.")}
        </p>
      </Components.drawer_section>
    </div>
    """
  end

  defp drawer_body(%{drawer: {:call, _id}, call: %HubCall{}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-drawer-call">
      <Components.drawer_section title={gettext("The call")}>
        <Components.drawer_rows
          rows={[
            {gettext("Tool"), @call.tool},
            {gettext("Client"), Cells.client_name(@call)},
            {gettext("Tool group"), @call.group},
            {gettext("How it ended"), Cells.outcome_text(@call)},
            {gettext("Took"), Cells.ms_text(@call)},
            {gettext("At"), Calendar.strftime(@call.inserted_at, "%-d %b %Y, %H:%M:%S UTC")}
          ]}
          mono={[gettext("Tool")]}
        />
      </Components.drawer_section>
      <Components.drawer_section :if={@call.args != %{}} title={gettext("What it asked")}>
        <Components.drawer_rows rows={kept_rows(@call.args)} />
      </Components.drawer_section>
      <Components.drawer_section
        :if={@call.answer != %{}}
        title={gettext("What it kept of the answer")}
      >
        <Components.drawer_rows rows={kept_rows(@call.answer)} />
      </Components.drawer_section>
      <Components.drawer_note tone={:mute}>
        {gettext(
          "The log keeps only short identifiers, never a title, a body or a secret. It is kept 30 days."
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
    assigns = assign(assigns, :more, more(what))

    ~H"""
    <div class="flex flex-col gap-4" data-testid={"hub-drawer-" <> @more.key}>
      <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">{@more.text}</p>
      <Components.drawer_note :if={@more[:issue]} tone={:info}>
        {gettext("Planned in issue \#{$number}.", number: @more.issue)}
        <a
          href={Sections.issue(@more.issue)}
          target="_blank"
          rel="noopener"
          class="font-extrabold text-[#4f4bcc] no-underline"
        >
          {gettext("Follow it")}
        </a>
      </Components.drawer_note>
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

  defp more("oauth"),
    do: %{
      key: "oauth",
      text:
        gettext(
          "An agent signs in as a person in a browser on their machine, and no key is stored. The person approves it on the site's consent page each time; it then shows under Clients as an agent, and Revoke ends its sign-in at once."
        )
    }

  defp more("sign_ins"),
    do: %{
      key: "sign_ins",
      text:
        gettext(
          "A person signs in to an outside server (GitHub, Linear) with their own account, and a call there runs as that person. Each server whose sign-in is each person's own has a Sign in button on its page; until then the person does not see its tools."
        )
    }

  defp more("long"),
    do: %{
      key: "long",
      text:
        gettext(
          "A tool that reads hands an agent at most 20 records, with how many there are and how many were left out, so an answer never floods a model. The full rows stay where they are."
        )
    }

  defp group(%AsyncResult{ok?: true, result: %{groups: groups}}, key),
    do: Enum.find(groups, &(&1.key == key))

  defp group(_hub, _key), do: nil

  defp drawer_words({:group, key}, hub, origin) do
    case group(hub, key) do
      nil ->
        %{title: gettext("A tool group"), sub: nil, icon: "layers"}

      group ->
        %{
          title: group.label,
          sub:
            gettext(
              ".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
              count: group.tools
            ),
          icon: "layers",
          copy: Facts.address(origin || "", group.path)
        }
    end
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
