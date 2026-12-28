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
  `MishkaAutomation.Hooks.HubPage` (Overview, What it may call, Rules, Calls, and Key or Sign-in;
  Change what it may call, Rotate the key, Revoke), and an extension adds its own the same way, given the client as `record` and
  `%{actor:, site_id:, record:, numbers:, origin:, heads:}` (`heads`, the keys of the head's buttons
  the reader has).

    * Change what it may call opens a window (`MishkaAutomation.Hub.Page.ScopeForm`): its tool group,
      read only (a master's choice) and calls a minute, with a reason; the next call uses it.
    * Rotate the key asks first, then gives it a new key shown once in a drawer; the old key stops
      at once. Closing the drawer drops the key from the page.
    * May change what is live without asking, a switch on the Rules tab (ADR 0098,
      `MishkaAutomationWeb.Hub.RowRules`): turning it on asks why, and a badge beside the name says so
      while it is on.
    * Revoke (a key) asks why (a reason is needed), then ends the client for good: its next call
      is refused, its calls stay in the log.
    * End the sign-in (an agent) asks first, then ends it the same way: its OAuth tokens are
      revoked (`MishkaAutomation.Resources.Changes.HubEndSignIn`), and the agent signs in again to connect.
    * Let it connect again (a revoked key): a revoked client is never brought back, so it opens
      the New access key window filled from it (`MishkaAutomationWeb.Hub.KeyWindow`) and, once the
      new key is shown and saved, its page. An agent has no such button: its page says to sign in
      again from the agent.

  A site admin opens their site's clients (a person who holds only the keys area, their own); a
  master any site's. Another site's client, a wrong id or one removed reads as "not here".

  Live: it follows the site's hub, the lists of its MCPs and its tool settings (`topics/1`); a
  change of the client or a new call reads the client, its numbers and its ten newest calls again, once for a burst, and a
  tool the site turns off or sets to Never leaves "What it may call" and its count at once.

  Its status says "Active now" for `MishkaAutomationWeb.Hub.Cells.active_seconds/0` after its
  last call (`config :mishka_automation, :hub_active_seconds`, 120 by default; the hub keeps no
  open line, so a call is the only sign an agent is there), then "Last call 12 min. ago", or
  "Never called"; Revoked and Ended stay as they are, and a client whose person is not on its
  MCP's list says so (`MishkaAutomation.Hub.Lists`). One timer, set only while it is active,
  turns it into "Last call …" when that time is up; a call sets it again.

  ## Test ids

  `automation-hub-client-page`, `hub-client-head-<key>`, `hub-client-not-here`,
  `hub-scope-window`, `hub-scope-save`, `hub-key-drawer`, `hub-key-token`, `hub-key-done`,
  the call drawer's (`MishkaAutomationWeb.Hub.Calls`: `hub-drawer-call`, `hub-call-refusal`); the
  tabs' own in `MishkaAutomationWeb.Hub.ClientTabs`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.hub.client")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :client})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{Auth, Catalog, Numbers, RuleForm}
  alias MishkaAutomation.Hub.Page.{Facts, ScopeForm}
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubClient, Topics}
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Resources.Validations.HubActsAs
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{Components, RecordSite, Routes, UIAdapter}

  alias MishkaAutomationWeb.Hub.{
    Calls,
    CallsBlock,
    Cells,
    ClientTabs,
    ClientTools,
    KeyWindow,
    RowRules,
    RuleWindow
  }

  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.hub_client_page()
  @scope_window "hub-scope-window"
  @key_drawer "hub-key-drawer"

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Hub client"), id: id, origin: "", params: %{})
      |> assign(numbers: AsyncResult.loading(), recent: AsyncResult.loading(), new_key: nil)
      |> assign(scoping?: false, form_round: 0, active_timer: nil)
      |> assign(making_key?: false)
      |> assign(registration?: HubSettings.registration?(socket.assigns.current_user.site_id))
      |> assign(rule_target: nil, rule_edit: nil)
      |> assign(call: nil)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &reload/1, halt: false)

    {:ok, new_socket}
  end

  defp load(socket) do
    user = socket.assigns.current_user

    case read(user, socket.assigns.id) do
      {:ok, client} ->
        gives? = client.revoked_at != nil or HubActsAs.may_give?(user, client)
        context = %{actor: user, site_id: user.site_id, record: client, gives?: gives?}
        heads = PageParts.all(@page, :header_action, context)

        socket
        |> assign(client: client, page_title: client.name, origin: Facts.origin(client.site_id))
        |> assign(gives?: gives?)
        |> assign(tabs: PageParts.all(@page, :tab, context))
        |> assign(header_parts: heads, heads: Enum.map(heads, & &1.key))
        |> read_numbers()

      _not_here ->
        assign(socket, client: nil, tabs: [], header_parts: [], heads: [], gives?: true)
    end
  end

  @doc """
  What the page follows for `site_id`: the site's hub (`MishkaAutomation.Topics.hub/1`), its MCPs
  and their lists, as a client whose person is not on its MCP's list is refused, and its
  tool settings (`MishkaAutomation.Settings.StandIns.topics/1`), so a tool turned off or set to
  Never leaves "What it may call" at once.
  """
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(site_id),
    do:
      Topics.hub(site_id) ++
        Topics.hub_mcps(site_id) ++ Topics.hub_mcp_people(site_id) ++ StandIns.topics(site_id)

  defp reload(socket) do
    new_socket = load(socket)
    recount(new_socket.assigns[:tab])
    new_socket
  end

  # The counts over the open Calls tab, and what it called today on "What it may call".
  defp recount(%{key: "calls"}), do: send_update(CallsBlock, id: "hub-client-calls", reread: true)

  defp recount(%{key: "tools"}),
    do: send_update(ClientTools, id: "hub-client-tab-tools", reread: :calls)

  defp recount(_other), do: :ok

  defp tools_changed(%{assigns: %{tab: %{key: "tools"}}} = socket) do
    send_update(ClientTools, id: "hub-client-tab-tools", reread: true)
    read_numbers(socket)
  end

  defp tools_changed(socket), do: read_numbers(socket)

  defp read(%{site_id: nil} = user, id) do
    Ash.get(HubClient, id,
      action: :master_get,
      actor: user,
      load: [
        :connected_now,
        :off_list,
        :only_reads,
        user: [:email, :name],
        made_by: [:email, :name],
        site: [:name]
      ]
    )
  end

  defp read(user, id),
    do:
      Ash.get(HubClient, id,
        actor: user,
        tenant: user.site_id,
        load: [:connected_now, :off_list, :only_reads, :user_text, :made_by_text]
      )

  defp read_numbers(socket) do
    client = socket.assigns.client
    user = socket.assigns.current_user

    case connected?(socket) do
      true ->
        socket
        |> Panel.read(:numbers, fn -> numbers(client, user) end)
        |> Panel.read(:recent, fn -> Facts.recent_calls(client, user) end)
        |> arm()

      false ->
        socket
    end
  end

  # The one timer that turns "Active now" into "Last call …" when its time is up.
  defp arm(%{assigns: %{active_timer: timer} = assigns} = socket) do
    timer && Process.cancel_timer(timer)

    case Cells.active_left(assigns.client, last_call(assigns)) do
      nil -> assign(socket, :active_timer, nil)
      ms -> assign(socket, :active_timer, Process.send_after(self(), :hub_active_check, ms))
    end
  end

  defp last_call(%{recent: %AsyncResult{ok?: true, result: [newest | _older]}}),
    do: newest.inserted_at

  defp last_call(_assigns), do: nil

  # What it sees is counted of what its person may read of, so a master's key says the same to a
  # site admin as to a master. The person is read once for both.
  defp numbers(client, viewer) do
    with {:ok, person} <- Auth.person(client),
         {:ok, numbers} <- Numbers.of(client.site_id, client_id: client.id) do
      hub = length(Catalog.site_tools(client.site_id, person || viewer))
      held = Facts.tools_held(%{client | user: person})
      {:ok, numbers |> Map.merge(held) |> Map.put(:hub_tools, hub)}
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
  def handle_event("head_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event(
        "hub_do_rotate",
        params,
        %{assigns: %{client: %HubClient{} = client}} = socket
      ) do
    user = socket.assigns.current_user

    result =
      client
      |> Ash.Changeset.for_update(:rotate, overlap(params), actor: user, tenant: client.site_id)
      |> Ash.update()

    new_socket =
      case result do
        {:ok, rotated} ->
          socket
          |> assign(:new_key, KeyWindow.made(rotated, kept_for(params, client.site_id)))
          |> Windows.open(@key_drawer, :drawer)
          |> load()

        {:error, error} ->
          Toast.push(socket, :error, rotate_refusal(error))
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
    do: {:noreply, RowRules.open(socket, row_target(socket))}

  def handle_event("hub_row_rule_ask_remove", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, RowRules.ask_remove(socket, id)}

  def handle_event("hub_row_rule_remove", %{"id" => id} = params, socket) when is_binary(id),
    do: {:noreply, RowRules.remove(socket, row_target(socket), id, params["reason"])}

  def handle_event("hub_row_rule_permanent_destroy", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, RowRules.permanent_destroy(socket, row_target(socket), id)}

  def handle_event("hub_live_ask", _params, %{assigns: %{client: %HubClient{}}} = socket),
    do: {:noreply, RowRules.ask_live(socket, socket.assigns.client)}

  def handle_event("hub_live_alone", params, %{assigns: %{client: %HubClient{}}} = socket),
    do: {:noreply, live_set(socket, true, params["reason"])}

  def handle_event("hub_live_asks", _params, %{assigns: %{client: %HubClient{}}} = socket),
    do: {:noreply, live_set(socket, false, nil)}

  # Escape reaches every window of the page, the hidden ones too: a drawer with no key closes nothing.
  def handle_event("hub_key_done", _params, %{assigns: %{new_key: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("hub_key_done", _params, socket) do
    new_socket =
      socket
      |> assign(:new_key, nil)
      |> Windows.close(@key_drawer)
      |> to_new_client(socket.assigns.new_key)

    {:noreply, new_socket}
  end

  def handle_event("hub_call_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, Calls.open(socket, id)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp rotate_refusal(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp rotate_refusal(_error), do: gettext("The key could not be rotated.")

  defp live_set(socket, alone?, why) do
    case RowRules.live(socket, socket.assigns.client, alone?, why) do
      {:ok, new_socket} -> load(new_socket)
      {:error, new_socket} -> new_socket
    end
  end

  defp row_target(%{assigns: %{client: %HubClient{} = client}}), do: RowRules.target(client)
  defp row_target(_socket), do: nil

  ## What the page hears

  @impl true
  def handle_info({:row_action, "hub_row_rule_" <> _press = event, %{"id" => id}}, socket)
      when is_binary(id),
      do: {:noreply, RowRules.act(socket, row_target(socket), event, id)}

  def handle_info({:form_saved, :create, %ScopeForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@scope_window)
      |> assign(:scoping?, false)
      |> load()

    {:noreply, Toast.push(new_socket, :ok, saved_text(new_socket.assigns.client))}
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
      |> assign(:new_key, KeyWindow.made(made))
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

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &tools_changed/1)}

  def handle_info(:hub_active_check, %{assigns: %{client: %HubClient{}}} = socket),
    do: {:noreply, arm(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp saved_text(%{read_only: true} = client),
    do:
      gettext(~s("{$name}" now gets "{$group}", read only. Its next call uses it.),
        name: client.name,
        group: Facts.group_label(client.group)
      )

  defp saved_text(client),
    do:
      gettext(~s("{$name}" now gets "{$group}". Its next call uses it.),
        name: client.name,
        group: Facts.group_label(client.group)
      )

  ## Drawing

  @impl true
  def render(%{client: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-hub-client-page">
      <RecordPage.not_here
        title={gettext("This client is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may belong to another site, or the address may be wrong.")
          )
        }
        back={gettext("Back to the MCP hub")}
        navigate={Routes.hub_path()}
        testid="hub-client-not-here"
      />
    </div>
    """
  end

  def render(assigns) do
    client = assigns.client

    assigns =
      assigns
      |> assign(:status, Cells.status(client, last_call(assigns)))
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
        recent: assigns.recent,
        origin: assigns.origin,
        heads: assigns.heads,
        gives?: assigns.gives?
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
              pill(@status)
            ]}
            data-testid="hub-client-state"
            data-status={status_key(@status)}
          >
            {Cells.status_text(@status, @client)}
          </span>
          <Components.chip testid="hub-client-group">
            {Facts.group_label(@client.group)}
          </Components.chip>
          <Components.chip :if={Cells.only_reads?(@client) and @client.group != "read"}>
            {gettext("read only")}
          </Components.chip>
          <Components.chip
            :if={@client.live_alone and not Cells.only_reads?(@client)}
            class="border-[#f1dfba]! bg-[#fdf4e3]! text-[#9a6a12]!"
            testid="hub-live-alone-badge"
          >
            {gettext("changes live alone")}
          </Components.chip>
          <Components.site_label :if={@site} name={@site} testid="hub-client-site" />
        </:pill>
        <:sub>
          {gettext("Acts as")}
          <ClientTabs.person client={@client} viewer={@current_user} testid="hub-client-head-person" />
          · {Cells.kind_text(@client)}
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
        <ClientTabs.banner client={@client} numbers={@numbers} />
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
        rule={@rule_edit}
      />

      <.scope_window
        :if={@scoping?}
        round={@form_round}
        user={@current_user}
        client={@client}
        gives?={@gives?}
      />
      <KeyWindow.window
        :if={@making_key?}
        round={@form_round}
        user={@current_user}
        defaults={KeyWindow.from(@client)}
      />

      <KeyWindow.drawer new_key={@new_key} registration?={@registration?} />

      <Calls.drawer call={@call} />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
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

  defp pill(:active), do: "bg-[#edf7f1] text-[#177a53]"

  defp pill(status) when status in [:revoked, :ended, :off_list],
    do: "bg-[#fbeef1] text-[#a23a52]"

  defp pill(_quiet), do: "bg-[#f2f1ec] text-[#5c5a54]"

  defp status_key({:last, _at}), do: "last"
  defp status_key(status), do: status

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:client, :map, required: true)
  attr(:gives?, :boolean, required: true)

  defp scope_window(assigns) do
    client = assigns.client

    assigns =
      assigns
      |> assign(:form_id, "hub-scope-form-#{assigns.round}")
      |> assign(:resource, ScopeForm)
      |> assign(:defaults, %{
        client_id: client.id,
        opened: client |> ScopeForm.Save.kept() |> Meanwhile.opened(),
        site_id: client.site_id,
        group: client.group,
        read_only: client.read_only,
        calls_a_minute: client.calls_a_minute,
        list_mode: client.list_mode,
        gives?: assigns.gives?
      })

    ~H"""
    <UIAdapter.window
      id="hub-scope-window"
      icon="sliders"
      title={gettext("What \"{$name}\" may call", name: @client.name)}
      sub={
        gettext(
          "A client connects to one group and gets only its tools. Its next call uses what you save, and the reason is kept with it."
        )
      }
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
          {gettext("Save")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  # "Stop the old key now" names 0 minutes; Rotate names none, so the site's own count.
  defp overlap(%{"overlap" => "0"}), do: %{overlap_minutes: 0}
  defp overlap(_params), do: %{}

  # How many minutes the old key still works.
  defp kept_for(%{"overlap" => "0"}, _site_id), do: 0
  defp kept_for(_params, site_id), do: HubSettings.rotate_overlap_minutes(site_id)
end
