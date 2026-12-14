# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Client do
  @moduledoc """
  One client of the MCP hub (#67, #182, design board Client) at
  `/admin/dashboard/automation/hub/clients/:id?tab=`: an access key (later an agent's sign-in,
  #175), what it may do, its numbers of the day and its calls.

  Its tabs and head buttons are parts of `automation.hub.client`
  (`MishkaAutomation.Events.hub_client_page/0`) on `"dashboard:page_parts"`: the hub's own from
  `MishkaAutomation.Hooks.HubPage` (Overview, Calls, Key and access; Change its access, Rotate the
  key, Revoke), and an extension adds its own the same way, given the client as `record` and
  `%{actor:, site_id:, record:, numbers:, origin:}`.

    * Change its access opens a window (`MishkaAutomation.Hub.Page.ScopeForm`): its tool group,
      read only (a master's choice) and calls a minute, with a reason; the next call uses it.
    * Rotate the key asks first, then gives it a new key shown once in a drawer; the old key stops
      at once. Closing the drawer drops the key from the page.
    * Revoke (a key) asks why (a reason is needed), then ends the client for good: its next call
      is refused, its calls stay in the log.
    * End the sign-in (an agent) asks first, then ends it the same way: its OAuth tokens are
      revoked (`MishkaAutomation.Resources.Changes.HubEndSignIn`), so there is no Undo.
    * Let it connect again (a revoked client): a revoked client is never brought back, so a key
      opens the New access key window filled from it (`MishkaAutomationWeb.Hub.KeyWindow`) and,
      once the new key is shown and saved, its page; an agent is told its person signs in again.

  A site admin opens their site's clients (a person who holds only the keys area, their own); a
  master any site's. Another site's client, a wrong id or one removed reads as "not here".

  Live: it follows the site's hub (`MishkaAutomation.Topics.hub/1`); a change of the client or a
  new call reads the client and its numbers again, once for a burst.

  ## Test ids

  `automation-hub-client-page`, `hub-client-head-<key>`, `hub-client-not-here`,
  `hub-scope-window`, `hub-scope-save`, `hub-key-drawer`, `hub-key-token`, `hub-key-done`,
  `hub-drawer-call` and `hub-call-refusal` (the sentence a refused call was answered); the
  tabs' own in `MishkaAutomationWeb.Hub.ClientTabs`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub.client")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{Numbers, RuleForm}
  alias MishkaAutomation.Hub.Page.{Facts, ScopeForm}
  alias MishkaAutomation.{HubCall, HubClient, Topics}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.{Cells, ClientTabs, KeyWindow, RowRules, RuleWindow}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.{AsyncResult, JS}

  @page MishkaAutomation.Events.hub_client_page()
  @scope_window "hub-scope-window"
  @key_drawer "hub-key-drawer"

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Hub client"), id: id, origin: "", params: %{})
      |> assign(numbers: AsyncResult.loading(), new_key: nil, scoping?: false, form_round: 0)
      |> assign(making_key?: false)
      |> assign(rule_target: nil)
      |> assign(call: nil)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&Topics.hub/1, &reload/1, halt: false)

    {:ok, new_socket}
  end

  defp load(socket) do
    user = socket.assigns.current_user

    case read(user, socket.assigns.id) do
      {:ok, client} ->
        context = %{actor: user, site_id: user.site_id, record: client}

        socket
        |> assign(client: client, page_title: client.name, origin: Facts.origin(client.site_id))
        |> assign(tabs: PageParts.all(@page, :tab, context))
        |> assign(header_parts: PageParts.all(@page, :header_action, context))
        |> read_numbers()

      _not_here ->
        assign(socket, client: nil, tabs: [], header_parts: [])
    end
  end

  defp reload(socket), do: load(socket)

  defp read(%{site_id: nil} = user, id) do
    Ash.get(HubClient, id,
      action: :master_get,
      actor: user,
      load: [:connected_now, user: [:email, :name], made_by: [:email, :name], site: [:name]]
    )
  end

  defp read(user, id),
    do:
      Ash.get(HubClient, id,
        actor: user,
        tenant: user.site_id,
        load: [:connected_now, :user_text, :made_by_text]
      )

  defp read_numbers(socket) do
    client = socket.assigns.client

    case connected?(socket) do
      true ->
        Panel.read(socket, :numbers, fn -> numbers(client) end)

      false ->
        socket
    end
  end

  defp numbers(client) do
    with {:ok, numbers} <- Numbers.of(client.site_id, client_id: client.id),
         do: {:ok, Map.put(numbers, :sees, Facts.tools_seen(client))}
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
  def handle_event("head_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event(
        "hub_do_rotate",
        _params,
        %{assigns: %{client: %HubClient{} = client}} = socket
      ) do
    user = socket.assigns.current_user

    result =
      client
      |> Ash.Changeset.for_update(:rotate, %{}, actor: user, tenant: client.site_id)
      |> Ash.update()

    new_socket =
      case result do
        {:ok, rotated} ->
          socket
          |> assign(:new_key, %{
            id: rotated.id,
            name: rotated.name,
            token: rotated.__metadata__[:token],
            address: Facts.address(socket.assigns.origin, rotated.group)
          })
          |> Windows.open(@key_drawer, :drawer)
          |> load()

        {:error, _error} ->
          Toast.push(socket, :error, gettext("The key could not be rotated."))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "hub_do_revoke",
        %{"reason" => why},
        %{assigns: %{client: %HubClient{} = client}} = socket
      ) do
    user = socket.assigns.current_user

    result =
      client
      |> Ash.Changeset.for_update(:revoke, %{why: String.trim(why)},
        actor: user,
        tenant: client.site_id
      )
      |> Ash.update()

    new_socket =
      case result do
        {:ok, revoked} ->
          socket
          |> load()
          |> Toast.push(
            :ok,
            gettext("\"{$name}\" is revoked. Its next call is refused.", name: revoked.name)
          )

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be revoked. Say why, then try again."))
      end

    {:noreply, new_socket}
  end

  def handle_event(
        "hub_do_end_sign_in",
        _params,
        %{assigns: %{client: %HubClient{kind: :agent} = client}} = socket
      ) do
    why = Localized.plain("default", gettext_noop("The sign-in was ended on the hub page"))

    result =
      client
      |> Ash.Changeset.for_update(:revoke, %{why: why},
        actor: socket.assigns.current_user,
        tenant: client.site_id
      )
      |> Ash.update()

    new_socket =
      case result do
        {:ok, ended} ->
          socket
          |> load()
          |> Toast.push(
            :ok,
            gettext("The sign-in of \"{$name}\" ended. Its next call is refused.",
              name: ended.name
            )
          )

        {:error, _error} ->
          Toast.push(socket, :error, gettext("The sign-in could not be ended."))
      end

    {:noreply, new_socket}
  end

  def handle_event("hub_row_rule_new", _params, socket),
    do:
      {:noreply,
       RowRules.open(socket, socket.assigns.client && RowRules.target(socket.assigns.client))}

  def handle_event("hub_row_rule_ask_remove", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, RowRules.ask_remove(socket, id)}

  def handle_event("hub_row_rule_remove", %{"id" => id} = params, socket) when is_binary(id),
    do:
      {:noreply,
       RowRules.remove(
         socket,
         socket.assigns.client && RowRules.target(socket.assigns.client),
         id,
         params["reason"]
       )}

  def handle_event("hub_key_done", _params, socket) do
    new_socket =
      socket
      |> assign(:new_key, nil)
      |> Windows.close(@key_drawer)
      |> to_new_client(socket.assigns.new_key)

    {:noreply, new_socket}
  end

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id) do
    user = socket.assigns.current_user

    found =
      case user.site_id do
        nil -> Ash.get(HubCall, id, action: :master_get, actor: user, load: [client: [:name]])
        site -> Ash.get(HubCall, id, actor: user, tenant: site, load: [client: [:name]])
      end

    new_socket =
      case found do
        {:ok, call} -> socket |> assign(:call, call) |> Windows.open("hub-call-drawer", :drawer)
        _gone -> Toast.push(socket, :error, gettext("This call could not be read."))
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  ## What the page hears

  @impl true
  def handle_info({:row_action, "hub_row_rule_ask_remove", %{"id" => id}}, socket)
      when is_binary(id),
      do: {:noreply, RowRules.ask_remove(socket, id)}

  def handle_info({:form_saved, :create, %ScopeForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@scope_window)
      |> assign(:scoping?, false)
      |> load()
      |> Toast.push(:ok, gettext("Its access is changed. Its next call uses it."))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %RuleForm{}}, socket),
    do: {:noreply, RowRules.closed(socket, :saved)}

  def handle_info({:form_cancelled, RuleForm}, socket),
    do: {:noreply, RowRules.closed(socket, :cancelled)}

  def handle_info({:form_saved, :create, %HubClient{} = made}, socket) do
    new_socket =
      socket
      |> Windows.close(KeyWindow.id())
      |> assign(:making_key?, false)
      |> assign(:new_key, %{
        id: made.id,
        name: made.name,
        token: made.__metadata__[:token],
        address: Facts.address(socket.assigns.origin, made.group)
      })
      |> Windows.open(@key_drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, HubClient}, socket) do
    new_socket =
      socket
      |> Windows.close(KeyWindow.id())
      |> assign(:making_key?, false)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, ScopeForm}, socket) do
    new_socket =
      socket
      |> Windows.close(@scope_window)
      |> assign(:scoping?, false)

    {:noreply, new_socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:hub_" <> _rest} = message, socket),
    do: {:noreply, LivePage.heard_row(socket, message, %{}, &reload/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  ## Drawing

  @impl true
  def render(%{client: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-client-page">
      <RecordPage.not_here
        title={gettext("This client is not here")}
        text={gettext("It may belong to another site, or the address may be wrong.")}
        back={gettext("Back to the MCP hub")}
        navigate={Routes.hub_path()}
        testid="hub-client-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    client = assigns.client
    state = Cells.state(client)

    assigns =
      assigns
      |> assign(:state, state)
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(client))
      |> assign(
        :tab_links,
        RecordPage.tab_links(assigns.tabs, client, path(client), assigns.params)
      )
      |> assign(:context, %{
        actor: assigns.current_user,
        site_id: assigns.current_user.site_id,
        record: client,
        numbers: assigns.numbers,
        origin: assigns.origin
      })

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-client-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.frame
        title={@client.name}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("MCP hub"), navigate: Routes.hub_path()},
          %{label: gettext("Client")}
        ]}
        title_class={Components.serif_font()}
        testid="hub-client"
      >
        <:pill>
          <span
            class={[
              "inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold",
              pill(@state)
            ]}
            data-testid="hub-client-state"
          >
            {Cells.state_text(@state)}
          </span>
          <Components.chip testid="hub-client-group">
            {Facts.group_label(@client.group)}
          </Components.chip>
          <Components.site_label :if={@site} name={@site} testid="hub-client-site" />
        </:pill>
        <:sub>
          {gettext("as {$who}", who: Cells.who(@client))} · {Cells.kind_text(@client)}
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={(part.tone == :danger && :danger_outline) || :secondary}
            class="h-10!"
            icon={part.icon}
            phx-click={"head_" <> part.key}
            data-testid={"hub-client-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
        <ClientTabs.tiles record={@client} numbers={@numbers} />
        <RecordPage.tabs tabs={@tab_links} tab={@tab && @tab.key} />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"hub-client-tab-" <> @tab.key}
          record={@client}
          context={@context}
        />
      </RecordPage.frame>

      <RuleWindow.window
        :if={@rule_target}
        round={@form_round}
        user={@current_user}
        site_id={@client && @client.site_id}
        target={@rule_target}
      />

      <.scope_window :if={@scoping?} round={@form_round} user={@current_user} client={@client} />
      <KeyWindow.window
        :if={@making_key?}
        round={@form_round}
        user={@current_user}
        defaults={KeyWindow.from(@client)}
      />

      <UIAdapter.drawer
        id="hub-key-drawer"
        title={gettext("The new key")}
        sub={gettext("Shown once. Copy it now.")}
        icon="key"
        request_close={JS.push("hub_key_done")}
        data-testid="hub-key-drawer"
      >
        <div :if={@new_key} class="flex flex-col gap-4">
          <div class={["rounded-xl px-[13px] py-[11px]", Components.dark_block_class()]}>
            <span
              class={[Components.mono_font(), "text-[12.5px] text-[#e8e6f0] [overflow-wrap:anywhere]"]}
              data-testid="hub-key-token"
            >
              {@new_key.token}
            </span>
          </div>
          <Components.drawer_note tone={:warn}>
            {gettext(
              "The old key stopped. This is the only time the new one is readable: give it to what used the old one."
            )}
          </Components.drawer_note>
        </div>
        <:actions>
          <Components.action_button :if={@new_key} phx-click={LivePage.copy(@new_key.token)}>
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
        id="hub-call-drawer"
        title={gettext("A call through the hub")}
        icon="data"
        ui={UIAdapter}
      >
        <div :if={@call} class="flex flex-col gap-4" data-testid="hub-drawer-call">
          <Components.drawer_rows
            rows={[
              {gettext("Tool"), @call.tool},
              {gettext("How it ended"), Cells.outcome_text(@call)},
              {gettext("Took"), Cells.ms_text(@call)},
              {gettext("At"), Calendar.strftime(@call.inserted_at, "%-d %b %Y, %H:%M:%S UTC")}
            ]}
            mono={[gettext("Tool")]}
          />
          <Components.drawer_section
            :if={HubCall.refusal(@call)}
            title={gettext("What the hub answered")}
            testid="hub-call-refusal"
          >
            <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
              {HubCall.refusal(@call)}
            </p>
          </Components.drawer_section>
        </div>
        <:actions>
          <Components.action_button
            variant={:primary}
            phx-click={Windows.ask_close("hub-call-drawer")}
          >
            {gettext("Close")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp path(client), do: Routes.hub_client_path(client.id)

  # A key made by "Let it connect again" is another client: once it is saved, its own page opens.
  defp to_new_client(%{assigns: %{client: %{id: id}}} = socket, %{id: new_id})
       when new_id != id,
       do: push_navigate(socket, to: Routes.hub_client_path(new_id))

  defp to_new_client(socket, _new_key), do: socket

  defp pill(:connected), do: "bg-[#edf7f1] text-[#177a53]"
  defp pill(:idle), do: "bg-[#f2f1ec] text-[#5c5a54]"
  defp pill(_ended), do: "bg-[#fbeef1] text-[#a23a52]"

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:client, :map, required: true)

  defp scope_window(assigns) do
    client = assigns.client

    assigns =
      assigns
      |> assign(:form_id, "hub-scope-form-#{assigns.round}")
      |> assign(:resource, ScopeForm)
      |> assign(:defaults, %{
        client_id: client.id,
        group: client.group,
        read_only: client.read_only,
        calls_a_minute: client.calls_a_minute
      })

    ~H"""
    <UIAdapter.window
      id="hub-scope-window"
      icon="sliders"
      title={gettext("Change the access of \"{$name}\"", name: @client.name)}
      sub={gettext("Its next call uses what you save. The reason is kept with it.")}
      request_close={Windows.ask_close("hub-scope-window")}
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
        <Components.action_button phx-click={Windows.ask_close("hub-scope-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-scope-save"
        >
          {gettext("Save its access")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
