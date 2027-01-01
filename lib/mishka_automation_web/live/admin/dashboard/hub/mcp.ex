# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Mcp do
  @moduledoc """
  One MCP of the hub (#188, design board MCP) at
  `/admin/dashboard/automation/hub/mcps/:key?tab=&site=`: a built-in MCP or one a site made, by
  its key; its tools, its people, its keys and sign-ins, its calls, and how to connect an agent.

  Its tabs and head buttons are parts of `automation.hub.mcp`
  (`MishkaAutomation.Events.hub_mcp_page/0`) on `"dashboard:page_parts"`: the hub's own from
  `MishkaAutomation.Hooks.HubMcpPage` (Tools, People, Keys and sign-ins, Calls, Connect; Copy the
  address, Edit, Pause or Resume, Remove, New key), and an extension adds its own the same way,
  given the MCP as `record` (`MishkaAutomation.Hub.Page.McpPage`) and
  `%{actor:, site_id:, record:, origin:, registration?:}`.

    * A built-in MCP opens the same page: no Edit, Pause or Remove, no list to change, and for the
      hub's manage area Turn off (it asks first, naming the keys that wait) or Turn on, for the
      site or, for a master on All sites, every site (#198, ADR 0028); the MCP new keys start on
      has no Turn off and says it stays on. It is never deleted: it
      is code. Turned off, the page still opens, says Off and makes no key.
    * Edit opens the MCP's form (`MishkaAutomationWeb.Hub.McpWindow`); its address never changes.
    * Pause pauses it at once with Undo; Remove asks why and says how many live keys and sign-ins
      it ends, then goes back to the hub.
    * New key opens the access key form with this MCP picked; once made, the key is shown once with
      each agent's setup (`MishkaAutomationWeb.Hub.KeyWindow.drawer/1`).
    * Add people (an MCP of listed people) opens a form of one person of its site; Take off the
      list asks first (`MishkaAutomationWeb.Hub.TakeOffWindow`), can revoke their keys on it too, and
      has Undo.
    * A line of the Calls tab opens the call's drawer (`MishkaAutomationWeb.Hub.Calls`), as the
      hub page and One client do.

  A site admin opens their site's MCPs and every built-in one; a master any site's (`site=` names
  the site when two sites made the same key). Another site's MCP or an unknown key reads as "not
  here".

  Live: it follows the site's MCPs, their lists, the hub's clients and calls, and the site's and
  All sites' settings; a change reads the MCP again, once for a burst, a tool the site turns off
  or sets to Never says so on its Tools tab at once, and a built-in MCP turned
  off or on in another tab says so at once. An MCP open to anyone on a site a master closes says "Closed by a
  master", with no Pause or Resume, at once, and is on again once a master opens the site.

  ## Test ids

  `automation-hub-mcp-page`, `hub-mcp-head-<key>`, `hub-mcp-not-here`, `hub-mcp-state`,
  `hub-mcp-access-chip`, `hub-mcp-people-window`, the call drawer's (`MishkaAutomationWeb.Hub.Calls`); the tabs' own in
  `MishkaAutomationWeb.Hub.McpTabs`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub.mcp")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :mcp})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{Open, RuleForm}
  alias MishkaAutomation.Hub.Page.{Facts, McpPage, TakeOffForm}
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson, Topics}
  alias MishkaAutomationWeb.{Components, RecordSite, Routes, UIAdapter}

  alias MishkaAutomationWeb.Hub.{
    Actions,
    Calls,
    KeyWindow,
    McpTabs,
    McpTools,
    McpWindow,
    RowRules,
    RuleWindow,
    TakeOffWindow
  }

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.hub_mcp_page()
  @people_window "hub-mcp-people-window"

  @impl true
  def mount(%{"key" => key} = params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("MCP"), key: key, site: texts(params)["site"], params: %{})
      |> assign(reader: user, origin: nil, tab: nil)
      |> assign(mcp_form: nil, making_key?: false, adding_people?: false, form_round: 0)
      |> assign(:taking_off, nil)
      |> assign(rule_target: nil, rule_edit: nil)
      |> assign(new_key: nil, call: nil)
      |> assign(registration?: MishkaAutomation.Hub.Settings.registration?(user.site_id))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &load/1, halt: false)

    {:ok, new_socket}
  end

  @doc """
  What the page follows for `site_id`: the site's MCPs, their lists, its clients, calls and rules, and
  the site's and All sites' settings (`MishkaAutomation.Settings.Store.topics/1`): the sites a
  master opened to MCPs without sign-in and a built-in MCP turned off or on.
  """
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(site_id),
    do:
      Topics.hub_mcps(site_id) ++
        Topics.hub_mcp_people(site_id) ++
        Topics.hub_rules(site_id) ++
        Topics.hub(site_id) ++ MishkaAutomation.Settings.Store.topics(site_id)

  defp load(socket) do
    user = socket.assigns.reader

    case McpPage.read(user, socket.assigns.key, socket.assigns.site) do
      {:ok, view} ->
        origin = Facts.origin(view.site_id)

        context = %{
          actor: user,
          site_id: user.site_id,
          record: view,
          origin: origin,
          registration?: socket.assigns.registration?
        }

        socket
        |> assign(view: view, mcp: view.record, page_title: view.name, context: context)
        |> assign(origin: origin)
        |> assign(tabs: PageParts.all(@page, :tab, context))
        |> assign(header_parts: PageParts.all(@page, :header_action, context))
        |> pick_tab()

      {:error, :not_found} ->
        assign(socket, view: nil, mcp: nil, tabs: [], header_parts: [], context: %{})
    end
  end

  defp pick_tab(socket),
    do: assign(socket, :tab, RecordPage.tab(socket.assigns.tabs, socket.assigns.params))

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: texts(params))
      |> pick_tab()

    {:noreply, new_socket}
  end

  # The address's own values: one that is no text (`?site[a]=b`) is read as not given.
  defp texts(params),
    do:
      params |> Map.take(["tab", "site"]) |> Map.filter(fn {_name, value} -> is_binary(value) end)

  ## Presses

  @impl true
  def handle_event("head_" <> key, params, socket) do
    new_socket = PageParts.handle(socket.assigns.header_parts, key, socket, params)
    {:noreply, new_socket}
  end

  def handle_event("hub_mcp_remove", %{"id" => id} = params, socket) when is_binary(id) do
    new_socket =
      case Actions.remove_mcp(socket, id, params["reason"]) do
        {:ok, done} -> push_navigate(done, to: Routes.hub_path())
        {:error, failed} -> failed
      end

    {:noreply, new_socket}
  end

  def handle_event("hub_group_off", %{"key" => key}, socket) when is_binary(key),
    do: {:noreply, Actions.switch_group(socket, key, true)}

  def handle_event("hub_row_rule_new", _params, socket),
    do: {:noreply, RowRules.open(socket, RowRules.target(socket.assigns.view))}

  def handle_event("hub_row_rule_ask_remove", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, RowRules.ask_remove(socket, id)}

  def handle_event("hub_row_rule_remove", %{"id" => id} = params, socket) when is_binary(id),
    do:
      {:noreply,
       RowRules.remove(socket, RowRules.target(socket.assigns.view), id, params["reason"])}

  def handle_event("hub_row_rule_permanent_destroy", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, RowRules.permanent_destroy(socket, RowRules.target(socket.assigns.view), id)}

  # Escape reaches every window of the page, the hidden ones too: a drawer with no key closes nothing.
  def handle_event("hub_key_done", _params, %{assigns: %{new_key: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("hub_key_done", _params, socket) do
    new_socket =
      socket
      |> assign(:new_key, nil)
      |> Windows.close("hub-key-drawer")

    {:noreply, new_socket}
  end

  def handle_event("hub_mcp_people_add", _params, %{assigns: %{mcp: %HubMcp{}}} = socket) do
    new_socket =
      socket
      |> assign(:adding_people?, true)
      |> update(:form_round, &(&1 + 1))
      |> Windows.open(@people_window)

    {:noreply, new_socket}
  end

  def handle_event("hub_mcp_person_off", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, take_off(socket, id)}

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Calls.open(socket, id)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp take_off(%{assigns: %{reader: reader}} = socket, id) do
    case TakeOffWindow.open(reader, id) do
      {:ok, taking_off} ->
        socket
        |> assign(:taking_off, taking_off)
        |> update(:form_round, &(&1 + 1))
        |> Windows.open(TakeOffWindow.id())

      :error ->
        Toast.push(socket, :error, gettext("They could not be taken off the list."))
    end
  end

  defp taken_off(socket) do
    socket
    |> Windows.close(TakeOffWindow.id())
    |> assign(:taking_off, nil)
  end

  defp put_back(%{assigns: %{reader: user}} = socket, back) do
    {tone, text} = Actions.person_back(user, back)
    Toast.push(socket, tone, text)
  end

  ## What the page hears

  @impl true
  def handle_info({:row_action, "hub_row_rule_" <> _press = event, %{"id" => id}}, socket)
      when is_binary(id),
      do: {:noreply, RowRules.act(socket, RowRules.target(socket.assigns.view), event, id)}

  def handle_info({:form_saved, :update, %HubMcp{}}, socket) do
    new_socket =
      socket
      |> Windows.close(McpWindow.id())
      |> assign(:mcp_form, nil)
      |> load()
      |> Toast.push(:ok, gettext("Saved. Keys on it get the new list on their next call."))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubMcp}, socket) do
    new_socket =
      socket
      |> Windows.close(McpWindow.id())
      |> assign(:mcp_form, nil)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %RuleForm{}}, socket),
    do: {:noreply, RowRules.closed(socket, :saved)}

  def handle_info({:form_cancelled, RuleForm}, socket),
    do: {:noreply, RowRules.closed(socket, :cancelled)}

  def handle_info({:form_saved, :create, %HubClient{} = client}, socket) do
    new_socket =
      socket
      |> Windows.close(KeyWindow.id())
      |> assign(:making_key?, false)
      |> assign(:new_key, KeyWindow.made(client))
      |> Windows.open("hub-key-drawer", :drawer)
      |> load()

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubClient}, socket) do
    new_socket =
      socket
      |> Windows.close(KeyWindow.id())
      |> assign(:making_key?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %HubMcpPerson{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@people_window)
      |> assign(:adding_people?, false)
      |> load()
      |> Toast.push(:ok, gettext("On the list. They may get a key on it now."))

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubMcpPerson}, socket) do
    new_socket =
      socket
      |> Windows.close(@people_window)
      |> assign(:adding_people?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %TakeOffForm{} = form}, socket) do
    {text, opts} = TakeOffWindow.saved(form)
    {:noreply, socket |> taken_off() |> load() |> Toast.push(:ok, text, opts)}
  end

  def handle_info({:form_cancelled, TakeOffForm}, socket), do: {:noreply, taken_off(socket)}

  def handle_info({:toast_undo, {:hub_mcp_resume, id}}, socket),
    do: {:noreply, Actions.resume_mcp(socket, %{"id" => id})}

  def handle_info({:toast_undo, {:hub_mcp_person_back, back}}, socket),
    do: {:noreply, put_back(socket, back)}

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:hub_" <> _rest} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &load/1)}

  # A rule of the MCP, the site or All sites changed, here or in another tab: what an agent gets is
  # counted again.
  def handle_info({:hub_rules, _site_id, _source}, %{assigns: %{view: %{}}} = socket),
    do: {:noreply, LivePage.soon(socket, &load/1)}

  # A built-in MCP turned off or on, here or in another tab: its state and buttons follow at once.
  def handle_info({:automation_settings, _site_id, "automation.hub.group_off." <> key}, socket) do
    case key == socket.assigns.key do
      true -> {:noreply, load(socket)}
      false -> {:noreply, socket}
    end
  end

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &tools_changed/1)}

  # A master closed or opened sites to MCPs without sign-in: an open MCP's state follows at once.
  def handle_info({:automation_settings, nil, key}, socket) do
    case key == Open.closed_key() do
      true -> {:noreply, load(socket)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # The site's tool choices changed: the open Tools tab reads them again (no query).
  defp tools_changed(%{assigns: %{tab: %{key: "tools"}}} = socket) do
    send_update(McpTools, id: "hub-mcp-tab-tools", reread: true)
    socket
  end

  defp tools_changed(socket), do: socket

  ## Drawing

  @impl true
  def render(%{view: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-mcp-page">
      <RecordPage.not_here
        title={gettext("This MCP is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may belong to another site, it may be removed, or the address may be wrong.")
          )
        }
        back={gettext("Back to the MCP hub")}
        navigate={Routes.hub_path()}
        testid="hub-mcp-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    view = assigns.view

    assigns =
      assigns
      |> assign(
        :address,
        Facts.address(assigns.origin || "", view.path)
      )
      |> assign(:site, view.record && MishkaAutomationWeb.Helpers.site_name(view.record))
      |> assign(:state, (view.off? && "off") || McpWindow.state(view.closed?, view.paused?))
      |> assign(:manage?, McpWindow.manage?(assigns.reader))
      |> assign(
        :tab_links,
        RecordPage.tab_links(
          assigns.tabs,
          view,
          Routes.hub_mcp_path(view.key),
          Map.take(assigns.params, ["site"])
        )
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-mcp-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.frame
        title={@view.name}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("MCP hub"), navigate: Routes.hub_path()},
          %{label: gettext("MCP")}
        ]}
        title_class={Components.serif_font()}
        testid="hub-mcp"
      >
        <:pill>
          <span
            class={[
              "inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold",
              (@state == "on" && "bg-[#edf7f1] text-[#177a53]") || "bg-[#f2f1ec] text-[#5c5a54]"
            ]}
            data-testid="hub-mcp-state"
            data-state={@state}
          >
            <span class={[
              "h-1.5 w-1.5 rounded-full",
              (@state == "on" && "bg-[#2fa36b]") || "bg-[#cfcdc6]"
            ]}></span>
            {McpWindow.state_text(@state)}
          </span>
          <Components.chip testid="hub-mcp-access-chip">
            {(@view.built_in? && gettext("Built in")) ||
              McpWindow.access_text(@view.access, @view.listed, @view.closed?)}
          </Components.chip>
          <Components.chip testid="hub-mcp-reads-chip">
            {(@view.reads_only && gettext("read only")) || gettext("may change things")}
          </Components.chip>
          <Components.site_label :if={@site} name={@site} testid="hub-mcp-site" />
          <MishkaAutomationWeb.Hub.Cells.master_site :if={is_nil(@view.site_id)} />
        </:pill>
        <:sub>
          <span class={Components.mono_font()} data-testid="hub-mcp-address">
            {(@origin in [nil, ""] && gettext("Pick a site to see its address")) || @address}
          </span>
          <span :if={@view.summary}> · {@view.summary}</span>
          <span :if={@view.built_in?} data-testid="hub-mcp-built-in-note">
            · {built_in_note(@view)}
          </span>
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={action_variant(part)}
            class="h-10!"
            icon={part.icon}
            phx-click={(part.key == "copy" && LivePage.copy(@address)) || "head_" <> part.key}
            data-testid={"hub-mcp-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
        <McpTabs.banner view={@view} manage?={@manage?} />
        <McpTabs.tiles view={@view} />
        <RecordPage.tabs tabs={@tab_links} tab={@tab && @tab.key} />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"hub-mcp-tab-" <> @tab.key}
          record={@view}
          context={@context}
        />
      </RecordPage.frame>

      <RuleWindow.window
        :if={@rule_target}
        round={@form_round}
        user={@current_user}
        site_id={@view && @view.site_id}
        target={@rule_target}
        rule={@rule_edit}
      />

      <McpWindow.window
        :if={@mcp_form == :edit and @mcp}
        round={@form_round}
        user={@current_user}
        mcp={@mcp}
      />

      <KeyWindow.window
        :if={@making_key?}
        round={@form_round}
        user={@current_user}
        defaults={KeyWindow.for_mcp(@view.site_id, @view.key, @view.name, length(@view.tools))}
      />

      <KeyWindow.drawer new_key={@new_key} registration?={@registration?} />
      <Calls.drawer call={@call} />

      <TakeOffWindow.window
        :if={@taking_off}
        taking_off={@taking_off}
        round={@form_round}
        reader={@reader}
      />
      <.people_window
        :if={@adding_people? and @mcp}
        round={@form_round}
        user={@current_user}
        mcp={@mcp}
      />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp built_in_note(%{starts_keys?: true, off?: false}),
    do: gettext("New keys start on this MCP, so it stays on.")

  defp built_in_note(_view), do: gettext("Built in: it can be turned off, not deleted.")

  defp action_variant(%{tone: :danger}), do: :danger_outline
  defp action_variant(%{key: "new_key"}), do: :primary
  defp action_variant(_part), do: :secondary

  defp person_defaults(%{site_id: nil}, mcp), do: %{mcp_id: mcp.id, site_id: mcp.site_id}
  defp person_defaults(_user, mcp), do: %{mcp_id: mcp.id}

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:mcp, :map, required: true)

  defp people_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-mcp-person-form-#{assigns.round}")
      |> assign(:resource, HubMcpPerson)
      |> assign(:defaults, person_defaults(assigns.user, assigns.mcp))

    ~H"""
    <UIAdapter.window
      id="hub-mcp-people-window"
      icon="user"
      title={gettext("Add a person to \"{$name}\"", name: @mcp.name)}
      sub={gettext("Only the people on its list, and a master, may use it.")}
      request_close={Windows.ask_close("hub-mcp-people-window")}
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
        <Components.action_button phx-click={Windows.ask_close("hub-mcp-people-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-mcp-person-save"
        >
          {gettext("Put on the list")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
