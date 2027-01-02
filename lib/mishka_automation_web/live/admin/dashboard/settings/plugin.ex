# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Plugin do
  @moduledoc """
  One plugin's page at `/admin/dashboard/automation/settings/plugins/:id`, its tab in the address
  (`?tab=adds|settings|events|used`). It opens from a plugin's name in the Settings page's Plugins
  part, a chat platform and the coding agents, and keeps Settings marked.

  The head says whether the plugin is on for the site, with All plugins, Where it shows (the page
  that draws what it adds) and Turn it off or Turn it on; the engine is always on. Four numbers
  follow, then the tabs:

    * **What it adds**: what comes in through its installer events, and the facts about it;
    * **Settings**: its own settings on this site, changed in a window
      (`MishkaAutomation.Settings.StandInForm`, `plugin:<id>`): the fields an installed plugin
      declares (`MishkaAutomation.Settings.PluginSettings`), or the Autonomy levels' own
      (`MishkaAutomation.Workflow.Trust.settings/0`, read by the engine), and the rows it adds to
      the Limits part with their values;
    * **Events and hooks**: the events it registers on and its hooks in the step pipeline
      (`MishkaAutomation.Settings.Pipeline.hooks/1`), with the order the site saved;
    * **Used by**: the workflows that hold what it adds, each with how many of its steps are the
      plugin's (`MishkaAutomation.Settings.Installed.used_by/3`, read when the tab opens, in a
      `MishkaCmsCoreWeb.Live.Admin.Panel`), searched by name (`?q=`) and 20 to a page (`?page=`);
      a master on All sites reads every site's, each named with its site.

  The event words come from the event's name in `MishkaAutomation.Events` and
  `MishkaAutomation.Plugins` (`event_text/1`), so a renamed event keeps its words.

  The plugin is `MishkaAutomation.Settings.Installed.fetch/2`'s: one of Automation's own (the
  engine, and its Autonomy levels, whose runs, runs in a row and drop
  `MishkaAutomation.Workflow.Trust.rule/1` reads, always on, or Budget, which a site may switch off) or a package the installer holds
  hooks of on Automation's events (its switch skips its hooks on the site's runs,
  `MishkaAutomation.Settings.Installed.set/5`; turning off one that workflows use asks for a
  reason, and the band shows it to the others with who gave it). A package that is no longer installed while the site's workflows still name its step types is
  `MishkaAutomation.Settings.Installed.missing/2`'s: it shows as not installed, with no switch,
  the step types it would bring and the workflows that name them. Any other name is not here.

  The plugin is read after the page connects, with a skeleton until then; a failed read says so
  with **Try again** (`MishkaAutomationWeb.PageRead`). A tab change keeps what was read. A switch or
  a setting saved elsewhere, a hook the installer starts or stops, and a workflow made or changed
  read it again, its Used by tab too when that one is open.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.settings.plugin")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Events, Plugins}
  alias MishkaAutomation.Settings.{Installed, Pipeline, PluginSettings, StandInForm, StandIns}
  alias MishkaAutomation.Settings.Store
  alias MishkaAutomation.Topics

  alias MishkaAutomationWeb.{Components, Design, PageFilters, PageRead, Routes, UIAdapter, Undo}

  alias MishkaAutomationWeb.FieldTypes.SettingFields
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Settings.Plugins, as: PluginsPart
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @tabs ~w(adds settings events used)
  @window "plugin-settings-window"
  @event_drawer "plugin-event-drawer"
  @per 20

  @run_before_start Events.run_before_start()
  @step_before_run Events.step_before_run()
  @step_after_run Events.step_after_run()
  @step_on_error Events.step_on_error()
  @step_confidence Events.step_confidence()
  @limits Events.limits()
  @settings_limits Events.settings_limits()
  @plugin_settings Events.plugin_settings()
  @bot_templates Events.bot_templates()
  @trigger_events Events.trigger_events()
  @workflow_to_do Events.workflow_to_do()
  @export_columns Events.export_columns()
  @runs_filters Events.runs_filters()
  @tool_risks Events.tool_risks()
  @script_api Events.script_api()
  @alert_deliver Events.alert_deliver()
  @channels Events.channels()
  @channel_heard Events.channel_heard()
  @channel_reply Events.channel_reply()
  @channel_forget Events.channel_forget()
  @receipt_finished Events.receipt_finished()
  @receipt_links Events.receipt_links()
  @hub_tools Events.hub_tools()
  @hub_rules Events.hub_rules()
  @hub_groups Events.hub_groups()
  @hub_checks Events.hub_checks()
  @hub_sign_ins Events.hub_sign_ins()
  @hub_server_kinds Events.hub_server_kinds()
  @hub_call_sinks Events.hub_call_sinks()
  @hub_sections Events.hub_sections()
  @hub_connect Events.hub_connect()
  @hub_open_gate Events.hub_open_gate()
  @hub_person_actions Events.hub_person_actions()
  @people_tiles Events.people_tiles()
  @event_write Events.event_write()
  @knowledge_sections Events.knowledge_sections()
  @checks_sections Events.checks_sections()
  @knowledge_note_before_save Events.knowledge_note_before_save()
  @knowledge_item_before_index Events.knowledge_item_before_index()
  @knowledge_item_indexed Events.knowledge_item_indexed()
  @knowledge_space_before_swap Events.knowledge_space_before_swap()
  @knowledge_search_before Events.knowledge_search_before()
  @knowledge_search_after Events.knowledge_search_after()
  @knowledge_eval_cases Events.knowledge_eval_cases()
  @decision_answered Events.decision_answered()
  @decision_changed Events.decision_changed()
  @knowledge_share_asked Events.knowledge_share_asked()
  @knowledge_share_decided Events.knowledge_share_decided()
  @spend_recorded Events.spend_recorded()
  @ask Events.ask()
  @ai_before_call Events.ai_before_call()
  @ai_after_call Events.ai_after_call()
  @ai_agent_before_end Events.ai_agent_before_end()
  @ai_tool_before_call Events.ai_tool_before_call()
  @guard_reader Events.guard_reader()
  @lessons_pick Events.lessons_pick()
  @lessons_evidence Events.lessons_evidence()
  @budget_held Events.budget_held()
  @budget_near Events.budget_near()
  @model_test Events.model_test()
  @model_key_check Events.model_key_check()
  @skills Events.skills()
  @hub_card Events.hub_card()
  @drafter Events.drafter()

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Plugin"),
        plugin: nil,
        tab: "adds",
        params: %{},
        round: 0,
        refused: 0,
        q: nil,
        used_page: 1,
        event: nil,
        followed: false,
        plugin_id: nil
      )
      |> Windows.attach(start_over: :round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&Topics.workflows/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "adds"

    new_socket =
      socket
      |> assign(
        tab: tab,
        params: Map.take(params, ["tab"]),
        q: Helpers.search_text(params["q"]),
        used_page: page_number(params["page"])
      )
      |> first_read(id)
      |> read_used()

    {:noreply, new_socket}
  end

  defp first_read(%{assigns: %{plugin_id: id}} = socket, id), do: socket

  defp first_read(socket, id) do
    user = socket.assigns.current_user

    socket
    |> assign(plugin_id: id)
    |> PageRead.start(:plugin_read, fn -> read(id, user) end)
  end

  defp read(id, %{site_id: site_id} = user) do
    case Installed.fetch(id, site_id) || Installed.missing(id, site_id) do
      nil -> nil
      plugin -> {plugin, fresh_values(plugin, user)}
    end
  end

  @impl true
  def handle_async(:plugin_read, {:ok, nil}, socket),
    do: {:noreply, socket |> assign(plugin: nil) |> PageRead.ok(:plugin_read)}

  def handle_async(:plugin_read, {:ok, {plugin, values}}, socket) do
    new_socket =
      socket
      |> assign(plugin: plugin, page_title: plugin.title)
      |> assign(values)
      |> follow()
      |> PageRead.ok(:plugin_read)
      |> read_used()

    {:noreply, new_socket}
  end

  def handle_async(:plugin_read, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :plugin_read, __MODULE__, reason)}

  defp page_number(text) when is_binary(text) do
    case Integer.parse(text) do
      {page, ""} when page > 1 -> min(page, 10_000)
      _not_a_page -> 1
    end
  end

  defp page_number(_text), do: 1

  defp load(socket, id) do
    site_id = socket.assigns.current_user.site_id

    case Installed.fetch(id, site_id) || Installed.missing(id, site_id) do
      nil -> assign(socket, plugin: nil)
      plugin -> socket |> assign(plugin: plugin, page_title: plugin.title) |> fresh() |> follow()
    end
  end

  defp follow(%{assigns: %{followed: true}} = socket), do: socket

  defp follow(socket) do
    if connected?(socket) do
      socket.assigns.current_user.site_id
      |> Store.topics()
      |> Enum.each(&Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))

      MishkaInstaller.subscribe("event")
    end

    assign(socket, :followed, true)
  end

  defp read_used(%{assigns: %{tab: "used", plugin: %{} = plugin}} = socket) do
    %{current_user: user, q: q, used_page: page} = socket.assigns
    site_id = user.site_id

    Panel.read(socket, :used, fn ->
      Installed.used_by(plugin, site_id, q: q, page: page, per: @per)
    end)
  end

  defp read_used(socket), do: socket

  defp fresh(socket) do
    %{plugin: plugin, current_user: user} = socket.assigns
    assign(socket, fresh_values(plugin, user))
  end

  defp fresh_values(plugin, %{site_id: site_id} = reader) do
    count = every_count(plugin, site_id)

    %{
      on?: Installed.on?(plugin, site_id),
      used_text: PluginsPart.used(plugin, count),
      used_count: PluginsPart.used_count(plugin, count),
      why: Installed.why(plugin, site_id, reader),
      values: StandIns.plugin_settings(plugin, site_id),
      limits: limits(plugin, site_id),
      hooks: hooks(plugin, site_id)
    }
  end

  defp limits(%{core?: false} = plugin, site_id) do
    case plugin[:missing?] do
      true -> []
      _installed -> PluginSettings.limit_rows(plugin.id, site_id)
    end
  end

  defp limits(_plugin, _site_id), do: []

  defp every_count(%{used: :all}, site_id), do: Installed.workflow_count(site_id)
  defp every_count(_plugin, _site_id), do: 0

  @doc "The plugin's hooks in the site's step pipeline, each with its place and its priority."
  @spec hooks(map(), String.t() | nil) :: [map()]
  def hooks(plugin, site_id) do
    for {place, list} <- Enum.sort_by(Pipeline.hooks(site_id), &place_order/1),
        {hook, at} <- Enum.with_index(list),
        hook.plugin == plugin.id do
      Map.merge(hook, %{place: place, priority: (at + 1) * 10})
    end
  end

  defp place_order({:before, _list}), do: 0
  defp place_order({:after, _list}), do: 1
  defp place_order({:error, _list}), do: 2

  ## What the person presses

  @impl true
  def handle_event("off", _params, socket) do
    %{plugin: plugin, used_text: used_text, used_count: count} = socket.assigns

    body =
      case {plugin, count} do
        {%{off_ask: text}, _count} ->
          text

        {_plugin, 0} ->
          gettext("Nothing uses it yet.")

        _some ->
          gettext(
            "{$used} use what it adds. They show \"missing step type\" and cannot be published until it is back on. Runs that are going now finish.",
            used: String.capitalize(used_text)
          )
      end

    confirm = [
      title: off_title(socket.assigns.current_user, plugin),
      body: body <> " " <> off_reach(socket.assigns.current_user),
      tone: (count == 0 && :warn) || :danger,
      confirm_label: gettext("Turn it off"),
      cancel_label: gettext("Cancel"),
      reason: PluginsPart.off_reason(count > 0)
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "do_off")}
  end

  def handle_event("do_off", params, socket),
    do: {:noreply, switch(socket, false, params["reason"])}

  def handle_event("on", _params, socket), do: {:noreply, switch(socket, true)}

  def handle_event("read_retry", %{"key" => "plugin_read"}, socket) do
    id = socket.assigns.plugin_id

    new_socket =
      socket
      |> assign(plugin_id: nil)
      |> first_read(id)

    {:noreply, new_socket}
  end

  def handle_event("why", _params, socket) do
    {:noreply,
     Toast.push(
       socket,
       :info,
       gettext(
         "The engine is the core. The other plugins build on it, so it cannot be switched off. To stop everything on this site, switch Automation off in Settings."
       )
     )}
  end

  def handle_event("edit", _params, %{assigns: %{on?: false}} = socket) do
    {:noreply,
     Toast.push(
       socket,
       :warn,
       gettext("Turn the plugin on first. Its settings are kept while it is off.")
     )}
  end

  def handle_event("edit", _params, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> Windows.open(@window)

    {:noreply, new_socket}
  end

  def handle_event("filter", params, socket) do
    q = params |> PageFilters.changes(["q"]) |> Map.get("q") |> Helpers.search_text()
    {:noreply, used_patch(socket, %{"q" => q})}
  end

  def handle_event("page", %{"page" => page}, socket),
    do: {:noreply, used_patch(socket, %{"q" => socket.assigns.q, "page" => page})}

  def handle_event("open_event", %{"event" => event}, socket) do
    new_socket =
      socket
      |> assign(:event, event)
      |> Windows.open(@event_drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp used_patch(socket, params) do
    path = Routes.plugin_path(socket.assigns.plugin.id)
    push_patch(socket, to: RecordPage.tab_path(path, params, "used"))
  end

  defp switch(socket, on?, reason \\ nil) do
    %{plugin: plugin, current_user: user} = socket.assigns

    case Installed.set(user, user.site_id, plugin.id, on?, reason) do
      {:ok, _off} when on? ->
        socket
        |> fresh()
        |> Undo.forget(&(&1 == :plugin_on))
        |> Toast.push(:ok, on_toast(user, plugin))

      {:ok, _off} ->
        socket
        |> fresh()
        |> Toast.push(:warn, off_toast(user, plugin), undo: :plugin_on)

      {:error, error} ->
        socket
        |> load(plugin.id)
        |> Toast.push(:error, PluginsPart.refused(error))
    end
  end

  @impl true
  def handle_info({:toast_undo, :plugin_on}, socket), do: {:noreply, switch(socket, true)}

  def handle_info({:form_saved, :create, %StandInForm{}}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> fresh()
      |> Toast.push(
        :ok,
        gettext("The settings of \"{$plugin}\" are saved.", plugin: socket.assigns.plugin.title)
      )

    {:noreply, new_socket}
  end

  # Gervaz moves the focus to the top of a refused form in the update it queued just now; the move to the
  # refused input comes after that one.
  def handle_info({:form_failed, _form_id, _failure}, socket) do
    send(self(), :focus_refused)
    {:noreply, socket}
  end

  def handle_info(:focus_refused, socket), do: {:noreply, update(socket, :refused, &(&1 + 1))}

  def handle_info({:form_cancelled, StandInForm}, socket),
    do: {:noreply, Windows.close(socket, @window)}

  def handle_info(
        {:automation_settings, _site_id, key},
        %{assigns: %{plugin: %{} = plugin}} = socket
      ) do
    case key == Installed.off_key() or key == StandIns.plugin_key(plugin.id) do
      true -> {:noreply, load(socket, plugin.id)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(
        %{channel: "event", status: :purge_create, data: "automation:" <> _} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &again/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:workflow:" <> _} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &again/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # The installer started or stopped one of its hooks, or a workflow moved: the plugin and the open
  # Used by tab, read again. Before the first read there is nothing to read again.
  defp again(%{assigns: %{plugin_id: id, plugin_read: %AsyncResult{ok?: true}}} = socket),
    do: socket |> load(id) |> read_used()

  defp again(socket), do: socket

  ## Drawing

  @impl true
  def render(%{plugin_read: %AsyncResult{ok?: false}} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="plugin-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
      />
      <Components.read_state
        read={@plugin_read}
        key="plugin_read"
        title={gettext("This plugin could not be read")}
        testid="plugin-read"
      >
        <span></span>
      </Components.read_state>
    </div>
    """
  end

  def render(%{plugin: nil} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="plugin-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.not_here
        title={gettext("This plugin is not here")}
        text={
          gettext("No plugin of this install has this name. The plugins are on the Settings page.")
        }
        back={gettext("All plugins")}
        navigate={Routes.settings_path("plugins")}
      />
    </div>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        window: @window,
        form_id: "plugin-settings-form-#{assigns.round}",
        tabs: tabs(assigns),
        page: page(assigns.plugin.page)
      )

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="plugin-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={@plugin.title}
        title_class={Components.serif_font()}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings"), navigate: Routes.settings_path("plugins")},
          %{label: gettext("Plugin")}
        ]}
      >
        <:pill>
          <Frame.pill
            tone={(@on? && :ok) || :mute}
            label={state_text(@plugin, @on?)}
            big
            testid="plugin-state"
          />
          <Components.chip><span class={Components.mono_font()}>{@plugin.id}</span></Components.chip>
          <Components.chip :if={PluginsPart.version(@plugin) != ""}>
            {gettext("version {$version}", version: PluginsPart.version(@plugin))}
          </Components.chip>
        </:pill>
        <:sub>{head_sub(@plugin)}</:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
          <Components.action_button
            icon="back"
            navigate={Routes.settings_path("plugins")}
            class="h-10"
            data-testid="plugin-all"
          >
            {gettext("All plugins")}
          </Components.action_button>
          <Components.action_button
            icon="ext"
            navigate={elem(@page, 1)}
            class="h-10"
            data-testid="plugin-page-link"
          >
            {elem(@page, 0)}
          </Components.action_button>
          <Components.action_button
            :if={!@plugin.core? and @on? and !@plugin[:missing?]}
            icon="pause"
            phx-click="off"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="plugin-off"
          >
            {gettext("Turn it off")}
          </Components.action_button>
          <Components.action_button
            :if={!@plugin.core? and !@on? and !@plugin[:missing?]}
            variant={:primary}
            icon="play"
            phx-click="on"
            data-testid="plugin-on"
          >
            {gettext("Turn it on")}
          </Components.action_button>
          <Components.action_button
            :if={@plugin.core?}
            icon="lock"
            phx-click="why"
            class="h-10"
            data-testid="plugin-locked"
          >
            {gettext("Always on")}
          </Components.action_button>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />

      <section
        :if={@plugin[:missing?]}
        class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f7f6f3] px-[18px] py-[13px]"
        data-testid="plugin-missing"
      >
        <Frame.tile tone={:n} icon="plug" size={36} radius="rounded-[10px]" />
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("It is not installed")}
          </div>
          <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">
            {gettext(
              "No package with this name is part of this install, so nothing here can use it. Workflows of this site still name its step types: they cannot publish a new version until a master installs it. Then what it adds shows here, and it gets a switch for this site."
            )}
          </div>
        </div>
      </section>

      <section
        :if={!@on? and !@plugin[:missing?]}
        class={[
          "mk-in flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-[13px]",
          (@used_count > 0 && "border-[#f0e1b8] bg-[#fffdf6]") || "border-[#e4e2dc] bg-[#f7f6f3]"
        ]}
        data-testid="plugin-band"
      >
        <Frame.tile
          tone={(@used_count > 0 && :a) || :n}
          icon="pause"
          size={36}
          radius="rounded-[10px]"
        />
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {(@current_user.site_id && gettext("It is off on this site")) ||
              gettext("It is off for every site")}
          </div>
          <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">
            {off_text(@plugin, @used_count, @used_text)}
          </div>
          <div
            :if={Frame.why_line(@why)}
            class="mt-1 text-xs font-semibold text-[#3a382f]"
            data-testid="plugin-off-why"
          >
            {Frame.why_line(@why)}
          </div>
        </div>
        <Components.action_button variant={:primary} phx-click="on" class="h-9! text-[12.5px]!">
          {gettext("Turn it on")}
        </Components.action_button>
      </section>

      <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="plugin-stats">
        <Frame.stat
          label={gettext("Used by")}
          value={Localized.number(@used_count)}
          note={used_note(@plugin)}
        />
        <Frame.stat
          label={gettext("It adds")}
          value={length(@plugin.gives)}
          note={parts_note(length(@plugin.gives))}
        />
        <Frame.stat
          label={gettext("Events")}
          value={length(@plugin.events)}
          note={gettext("it registers on")}
        />
        <Frame.stat
          label={gettext("Hooks")}
          value={length(@hooks)}
          note={gettext("in the step pipeline")}
        />
      </div>

      <RecordPage.tabs tabs={@tabs} tab={@tab} />

      <div
        :if={@tab == "adds"}
        class="grid grid-cols-1 items-start gap-4 xl:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)]"
        data-testid="plugin-adds"
      >
        <Frame.part title={adds_title(@plugin)} sub={adds_sub(@plugin)}>
          <div class="mt-3.5 flex flex-col gap-2">
            <div
              :for={{{kind, what}, at} <- Enum.with_index(@plugin.gives)}
              class="flex items-start gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[13px] py-[11px]"
            >
              <Frame.tile tone={give_tone(at)} icon={give_icon(at)} size={30} />
              <span class="min-w-0 flex-auto">
                <span class="block text-[12.5px] font-bold text-[#17161a]">{kind}</span>
                <span class="mt-0.5 block text-xs leading-normal font-medium text-[#5c5a54]">
                  {what}
                </span>
              </span>
            </div>
            <div
              :for={line <- @plugin[:needs_family] || []}
              class="flex items-start gap-3 rounded-xl border border-[#f0e1b8] bg-[#fffdf6] px-[13px] py-[11px]"
              data-testid="plugin-needs-family"
            >
              <Frame.tile tone={:a} icon="layers" size={30} />
              <span class="min-w-0 flex-auto">
                <span class="block text-[12.5px] font-bold text-[#17161a]">
                  {gettext("Needs a step family")}
                </span>
                <span class="mt-0.5 block text-xs leading-normal font-medium text-[#5c5a54]">
                  {line}
                </span>
              </span>
            </div>
          </div>
        </Frame.part>
        <Frame.part title={gettext("About it")}>
          <Frame.facts
            mono={[gettext("Package")]}
            rows={[
              {gettext("Package"), @plugin.id},
              {gettext("Version"), version_text(@plugin)},
              {gettext("Kind"), kind_text(@plugin)},
              {(@current_user.site_id && gettext("On this site")) || gettext("On every site"),
               state_text(@plugin, @on?)},
              {gettext("On other sites"), gettext("Each site has its own switch")}
            ]}
          />
          <Frame.note>
            {gettext(
              "A plugin is a package of the install. A master installs and updates it. Here you only switch it on or off for this site and change its settings."
            )}
          </Frame.note>
        </Frame.part>
      </div>

      <Frame.part
        :if={@tab == "settings"}
        title={gettext("Its settings on this site")}
        sub={settings_sub(@plugin)}
        testid="plugin-settings"
      >
        <:tools>
          <Components.action_button
            :if={@plugin.settings != []}
            variant={:primary}
            icon="sliders"
            phx-click="edit"
            class="h-9! text-[12.5px]!"
            data-testid="plugin-settings-edit"
          >
            {gettext("Edit the settings")}
          </Components.action_button>
        </:tools>
        <div :if={@plugin.settings != []} class="mt-3.5 flex flex-col">
          <div
            :for={key <- @plugin.settings}
            class="flex items-baseline justify-between gap-4 border-t border-[#f0efea] py-[11px]"
            data-testid="plugin-setting"
          >
            <span class="min-w-0 flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{key[:label]}</span>
              <span :if={key[:note]} class="block text-[11.5px] font-medium text-[#6f6d68]">
                {key[:note]}
              </span>
            </span>
            <span class="flex-none text-right text-[12.5px] font-bold text-[#17161a]">
              {value_text(key, @values[key[:name]])}
            </span>
          </div>
        </div>
        <div :if={@limits != []} class="mt-3.5 flex flex-col" data-testid="plugin-limits">
          <div class="flex items-center justify-between gap-3 pb-1.5">
            <span class="text-[11px] font-bold uppercase tracking-[0.04em] text-[#6f6d68]">
              {gettext("Its rows in the limits")}
            </span>
            <.link
              patch={Routes.settings_path("limits")}
              class="text-[11.5px] font-bold text-[#4f4bcc]"
              data-testid="plugin-limits-open"
            >
              {gettext("Open the limits")}
            </.link>
          </div>
          <div
            :for={row <- @limits}
            class="flex items-baseline justify-between gap-4 border-t border-[#f0efea] py-[11px]"
            data-testid="plugin-limit"
          >
            <span class="text-[12.5px] font-bold text-[#17161a]">{row.label}</span>
            <span class="flex-none text-[12.5px] font-bold text-[#17161a]">
              {row.value} {row.unit}
            </span>
          </div>
        </div>
        <div
          :if={@plugin.settings == [] and @limits == []}
          class="flex flex-col items-center gap-1.5 px-5 py-7 text-center"
        >
          <div class="text-sm font-bold text-[#17161a]">
            {gettext("It has no setting of its own")}
          </div>
          <div class="max-w-[400px] text-xs font-medium text-[#6f6d68]">
            {no_settings_text(@plugin)}
          </div>
          <Components.action_button
            :if={@plugin.core?}
            patch={Routes.settings_path("limits")}
            class="mt-1.5"
          >
            {gettext("Open the limits")}
          </Components.action_button>
        </div>
      </Frame.part>

      <div
        :if={@tab == "events"}
        class="grid grid-cols-1 items-start gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(0,1.2fr)]"
        data-testid="plugin-events"
      >
        <Frame.part
          title={gettext("Events it registers on")}
          sub={
            gettext(
              "These are installer events of Automation. Any other extension can register on the same ones."
            )
          }
        >
          <div :if={@plugin.events != []} class="mt-3 flex flex-col gap-1.5">
            <button
              :for={event <- @plugin.events}
              type="button"
              phx-click="open_event"
              phx-value-event={event}
              class="flex cursor-pointer items-center justify-between gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-[9px] text-left hover:border-[#d9d7d0]"
              data-testid="plugin-event"
            >
              <span class={["text-[11.5px] font-semibold text-[#4f4bcc]", Components.mono_font()]}>
                {event}
              </span>
              <span class="text-[11.5px] font-medium text-[#6f6d68]">{event_text(event)}</span>
            </button>
          </div>
          <p :if={@plugin.events == []} class="mt-3 mb-0 text-xs font-medium text-[#6f6d68]">
            {gettext("It registers on no event of another plugin. It is the one that offers them.")}
          </p>
        </Frame.part>
        <Frame.part
          flush
          flush_top={16}
          title={gettext("Its hooks in the step pipeline")}
          sub={gettext("A lower number runs first. The order is set in Settings.")}
        >
          <:tools>
            <.link
              navigate={Routes.settings_path("pipeline")}
              class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
            >
              {gettext("Open the step pipeline")}
            </.link>
          </:tools>
          <div
            :for={hook <- @hooks}
            class="grid grid-cols-[44px_minmax(0,1.4fr)_minmax(0,1fr)_70px] items-center gap-3 border-b border-[#f0efea] px-5 py-[11px]"
            data-testid="plugin-hook"
          >
            <span class={["text-[11px] font-semibold text-[#4f4bcc]", Components.mono_font()]}>
              {hook.priority}
            </span>
            <span class="text-[13px] font-bold text-[#17161a]">{hook.name}</span>
            <span class="text-xs font-medium text-[#6f6d68]">{place_text(hook.place)}</span>
            <span>
              <Frame.pill
                tone={((@on? and hook.on?) && :ok) || :mute}
                label={hook_state(@on?, hook.on?)}
              />
            </span>
          </div>
          <div :if={@hooks == []} class="flex flex-col items-center gap-1.5 px-5 py-7 text-center">
            <div class="text-sm font-bold text-[#17161a]">{gettext("It adds no hook")}</div>
            <div class="text-xs font-medium text-[#6f6d68]">
              {gettext("It does not touch the way a step runs.")}
            </div>
          </div>
        </Frame.part>
      </div>

      <Frame.part
        :if={@tab == "used"}
        flush
        flush_top={16}
        title={gettext("Used by")}
        sub={used_sub(@plugin, @on?)}
        testid="plugin-used"
      >
        <:tools>
          <PageFilters.form id="plugin-used-search-form" class="w-full sm:w-[250px]">
            <PageFilters.search
              id="plugin-used-q"
              name="q"
              value={@q}
              placeholder={gettext("Search workflows…")}
            />
          </PageFilters.form>
        </:tools>
        <Panel.panel :let={found} async={@used} key={:used}>
          <Components.list_state
            :if={found.workflows == []}
            status={:empty}
            title={(@q && gettext("No workflow fits this search")) || gettext("No workflow uses it")}
            text={
              (@q && gettext("Nothing that uses it is named \"{$q}\".", q: @q)) ||
                gettext("Pick one of its step types in the builder to use it.")
            }
            testid="plugin-used-empty"
          />
          <div :if={found.workflows != []} class="overflow-x-auto">
            <div class="min-w-[620px]" role="table">
              <Components.list_head cols={used_cols()}>
                <span>{gettext("Workflow")}</span>
                <span>{gettext("Project")}</span>
                <span>{gettext("It uses")}</span>
                <span>{gettext("State")}</span>
              </Components.list_head>
              <Components.list_row
                :for={workflow <- found.workflows}
                cols={used_cols()}
                navigate={Routes.workflow_path(workflow.id)}
                data-testid="plugin-used-row"
              >
                <span class="min-w-0">
                  <span class="block truncate text-[13px] font-bold text-[#17161a]">
                    {workflow.name}
                  </span>
                  <Components.site_label
                    :if={is_nil(@current_user.site_id) and is_binary(workflow.site_name)}
                    name={workflow.site_name}
                    testid="plugin-used-site"
                  />
                </span>
                <span class="min-w-0">
                  <Components.chip :if={workflow.project_name}>
                    {workflow.project_name}
                  </Components.chip>
                </span>
                <span class="text-xs font-medium text-[#6f6d68]">{uses_text(@plugin, workflow)}</span>
                <span>
                  <Components.pill :if={@on?} entry={Design.workflow_state(workflow.shown_state)} />
                  <Frame.pill :if={!@on?} tone={:warn} label={gettext("Missing step type")} />
                </span>
              </Components.list_row>
            </div>
          </div>
          <div
            :if={found.count > 0}
            class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3 text-xs font-medium text-[#6f6d68]"
            data-testid="plugin-used-foot"
          >
            <span>
              {gettext("{$first}–{$last} of {$count}",
                first: Localized.number((@used_page - 1) * per() + min(1, length(found.workflows))),
                last: Localized.number((@used_page - 1) * per() + length(found.workflows)),
                count: Localized.number(found.count)
              )}
            </span>
            <span :if={found.count > per()} class="flex gap-[5px]">
              <Components.action_button
                icon="back"
                phx-click={@used_page > 1 && "page"}
                phx-value-page={@used_page - 1}
                disabled={@used_page <= 1}
                class="h-[30px]! text-xs!"
                data-testid="plugin-used-previous"
              >
                {gettext("Previous")}
              </Components.action_button>
              <Components.action_button
                phx-click={@used_page * per() < found.count && "page"}
                phx-value-page={@used_page + 1}
                disabled={@used_page * per() >= found.count}
                class="h-[30px]! text-xs!"
                data-testid="plugin-used-next"
              >
                {gettext("Next")}
              </Components.action_button>
            </span>
          </div>
        </Panel.panel>
      </Frame.part>

      <UIAdapter.window
        :if={@plugin.settings != []}
        id={@window}
        icon="sliders"
        title={gettext("Settings of \"{$plugin}\"", plugin: @plugin.title)}
        sub={gettext("For this site only. Other sites keep their own.")}
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(680px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={StandInForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          notify_failed
          defaults={%{setting: "plugin:" <> @plugin.id, keys: @plugin.settings, values: @values}}
        />
        <span
          :if={@refused > 0}
          id={"plugin-settings-refused-#{@refused}"}
          hidden
          phx-mounted={SettingFields.focus_refused("#" <> @form_id <> "-form")}
        />
        <:footer>
          <p class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]">
            {gettext("A change applies from the next step of every run.")}
          </p>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="plugin-settings-save"
          >
            {gettext("Save the settings")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <.event_drawer event={@event} hooks={event_hooks(@plugin, @event)} />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp tabs(assigns) do
    path = Routes.plugin_path(assigns.plugin.id)

    [
      {"adds", gettext("What it adds"), nil},
      {"settings", gettext("Settings"), length(assigns.plugin.settings)},
      {"events", gettext("Events and hooks"),
       length(assigns.plugin.events) + length(assigns.hooks)},
      {"used", gettext("Used by"), assigns.used_count}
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

  defp page(:channels), do: {gettext("Where it shows"), Routes.settings_path("channels")}
  defp page(:agents), do: {gettext("Where it shows"), Routes.agents_path()}
  defp page(_workflows), do: {gettext("Where it shows"), Routes.workflows_path()}

  defp state_text(%{missing?: true}, _on?), do: gettext("Not installed")
  defp state_text(%{core?: true}, _on?), do: gettext("Always on")
  defp state_text(_plugin, true), do: gettext("On")
  defp state_text(_plugin, false), do: gettext("Off")

  defp kind_text(%{missing?: true}), do: gettext("Not installed")
  defp kind_text(%{core?: true}), do: gettext("Core")
  defp kind_text(_plugin), do: gettext("Plugin")

  # A master on All sites switches it for every site at once.
  defp off_title(%{site_id: nil}, plugin),
    do: gettext("Turn off \"{$plugin}\" for every site?", plugin: plugin.title)

  defp off_title(_person, plugin),
    do: gettext("Turn off \"{$plugin}\" for this site?", plugin: plugin.title)

  defp off_reach(%{site_id: nil}),
    do: gettext("Nothing is deleted. A site that set its own keeps its own.")

  defp off_reach(_person),
    do: gettext("Nothing is deleted, and the other sites are not touched.")

  defp off_toast(%{site_id: nil}, plugin),
    do: gettext("\"{$plugin}\" is off for every site.", plugin: plugin.title)

  defp off_toast(_person, plugin),
    do: gettext("\"{$plugin}\" is off for this site.", plugin: plugin.title)

  defp on_toast(%{site_id: nil}, plugin),
    do: gettext("\"{$plugin}\" is on for every site.", plugin: plugin.title)

  defp on_toast(_person, plugin),
    do: gettext("\"{$plugin}\" is on for this site.", plugin: plugin.title)

  defp off_text(%{off_text: text}, _count, _used), do: text

  defp off_text(_plugin, 0, _used),
    do: gettext("Nothing uses it. Turn it on to use what it adds.")

  defp off_text(_plugin, _count, used),
    do:
      gettext(
        "{$used} use what it adds. They show \"missing step type\" and cannot be published until it is back on. Nothing crashes, and nothing was deleted.",
        used: String.capitalize(used)
      )

  defp parts_note(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{kind of part}}\n* {{kinds of parts}}",
        count: count
      )

  defp used_note(%{used: :all}), do: gettext("workflows, all of them")
  defp used_note(%{used: 0}), do: gettext("no workflow yet")
  defp used_note(_plugin), do: gettext("workflows")

  defp head_sub(%{missing?: true, adds: adds}),
    do: adds <> ". " <> gettext("It is not part of this install.")

  defp head_sub(%{core?: true, adds: adds}),
    do: adds <> ". " <> gettext("The engine of Automation: it is always on.")

  defp head_sub(%{adds: adds}),
    do: adds <> ". " <> gettext("A plugin of Automation: it can be switched off for this site.")

  defp settings_sub(%{settings: []}), do: gettext("This plugin has nothing to set here.")

  defp settings_sub(%{core?: true}),
    do:
      gettext(
        "The engine of Automation applies these on this site now. A change applies from the next run."
      )

  defp settings_sub(_plugin),
    do:
      gettext(
        "What this plugin does on this site. A change applies from the next step of every run."
      )

  defp value_text(%{type: type}, value) when type in [:toggle, :checkbox],
    do: (value in [true, "true"] && gettext("On")) || gettext("Off")

  defp value_text(key, value) when is_list(key) and key != [],
    do: value_text(Map.new(key), value)

  defp value_text(%{type: :select, options: options}, value) do
    case Enum.find(options, fn {_label, key} -> to_string(key) == to_string(value) end) do
      {label, _key} -> label
      nil -> to_string(value)
    end
  end

  defp value_text(%{type: :number, unit: unit}, value) do
    case Integer.parse(to_string(value)) do
      {number, ""} -> String.trim(Localized.number(number) <> " " <> (unit || ""))
      _not_a_number -> to_string(value)
    end
  end

  defp value_text(_key, value), do: to_string(value)

  defp give_tone(at), do: Enum.at([:l, :b, :g, :a], rem(at, 4))
  defp give_icon(at), do: Enum.at(["layers", "bolt", "plug", "layout"], rem(at, 4))

  defp event_hooks(_plugin, nil), do: []
  defp event_hooks(plugin, event), do: Enum.filter(plugin.hooks, &(&1.event == event))

  attr(:event, :string, default: nil)
  attr(:hooks, :list, default: [])

  defp event_drawer(assigns) do
    assigns = assign(assigns, id: @event_drawer, code: hook_code(assigns.event))

    ~H"""
    <Windows.drawer
      id={@id}
      title={@event || gettext("An event")}
      sub={@event && event_text(@event)}
      icon="hero-bolt"
    >
      <div :if={@event} class="flex flex-col gap-4" data-testid="plugin-event-drawer">
        <section>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("What registering does")}</h3>
          <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]">
            {gettext(
              "The engine calls this event and hands its data to every hook on it, the lowest number first. A hook answers the data it keeps, so it adds, replaces or drops what the event holds."
            )}
          </p>
        </section>
        <section :if={@hooks != []}>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">
            {gettext("This plugin's hooks on it")}
          </h3>
          <div
            :for={hook <- @hooks}
            class="flex justify-between gap-3 border-b border-[#f0efea] py-2"
            data-testid="plugin-event-hook"
          >
            <span class={["text-[12px] font-semibold", Components.mono_font()]}>
              {inspect(hook.module)}
            </span>
            <span class="text-[12px] font-semibold text-[#6f6d68]">{hook.priority}</span>
          </div>
        </section>
        <section>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("A hook on it")}</h3>
          <pre
            class={[
              Components.dark_block_class(),
              "mt-1.5 mb-0 overflow-x-auto rounded-xl px-3.5 py-3 text-[11.5px] leading-[1.55] text-[#e9e7ff]",
              Components.mono_font()
            ]}
            data-testid="plugin-event-code"
          >{@code}</pre>
        </section>
        <p class="m-0 rounded-xl bg-[#f2f1ec] px-3 py-2.5 text-xs font-medium text-[#5c5a54]">
          {gettext(
            "Any extension can register on the same event. Nothing in Automation changes for it; the installer starts and stops the hook."
          )}
        </p>
      </div>
      <:actions>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          data-testid="plugin-event-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  defp hook_code(nil), do: ""

  defp hook_code(event) do
    """
    defmodule MyExtension.Hook do
      use MishkaInstaller.Event.Hook, event: "#{event}", initial: %{priority: 50}

      @impl true
      def call(data), do: {:reply, data}
    end\
    """
  end

  @doc """
  What registering on `event` does, in words, read from the event's name: a plugin kind's event
  (`MishkaAutomation.Plugins.event/1`) adds that kind, and each other event of
  `MishkaAutomation.Events` says what it is for. Any other event is "an installer event".
  """
  @spec event_text(String.t()) :: String.t()
  def event_text(event) do
    case Enum.find(Plugins.kinds(), &(Plugins.event(&1) == event)) do
      nil -> other_event_text(event)
      kind -> kind_text_of(kind)
    end
  end

  defp kind_text_of(:step_types), do: gettext("adds step types")
  defp kind_text_of(:group_modes), do: gettext("adds ways a group runs its steps")
  defp kind_text_of(:join_rules), do: gettext("adds join rules")
  defp kind_text_of(:failure_rules), do: gettext("adds failure rules")
  defp kind_text_of(:fallbacks), do: gettext("adds fallbacks")
  defp kind_text_of(:step_families), do: gettext("adds shelves of the step library")
  defp kind_text_of(:card_classes), do: gettext("adds kinds of decision cards")
  defp kind_text_of(:connection_kinds), do: gettext("adds kinds of connections")
  defp kind_text_of(:trigger_types), do: gettext("adds triggers")
  defp kind_text_of(:templates), do: gettext("adds templates")
  defp kind_text_of(:pipe_kinds), do: gettext("adds kinds of pipes")
  defp kind_text_of(:pipe_colours), do: gettext("adds colours of pipes")
  defp kind_text_of(:risk_classes), do: gettext("adds risk classes")
  defp kind_text_of(:wait_reasons), do: gettext("adds reasons for a workflow's starts to wait")

  defp kind_text_of(:script_languages),
    do: gettext("adds languages a workflow's code is written in")

  defp kind_text_of(:knowledge_sources),
    do: gettext("links an extension's records, searched where they are")

  defp kind_text_of(:knowledge_parsers), do: gettext("adds kinds of files Knowledge reads")
  defp kind_text_of(:knowledge_cleaners), do: gettext("adds what Knowledge leaves out of a text")
  defp kind_text_of(:knowledge_chunkers), do: gettext("adds ways Knowledge cuts text into pieces")
  defp kind_text_of(:knowledge_enrichers), do: gettext("adds what Knowledge keeps beside a piece")
  defp kind_text_of(:knowledge_retrievers), do: gettext("adds ways Knowledge searches")
  defp kind_text_of(:knowledge_embedders), do: gettext("adds models Knowledge embeds with")
  defp kind_text_of(:knowledge_rerankers), do: gettext("adds models that order Knowledge's hits")
  defp kind_text_of(:memory_systems), do: gettext("adds a store that keeps a memory's notes")
  defp kind_text_of(:ai_conformance), do: gettext("adds checks of the models' conformance test")
  defp kind_text_of(:model_providers), do: gettext("adds model providers")

  defp kind_text_of(:model_jobs),
    do: gettext("adds jobs a model does for the steps that name them")

  defp kind_text_of(:eval_subjects), do: gettext("adds something an eval suite tests")
  defp kind_text_of(:eval_sources), do: gettext("adds examples to an eval suite")
  defp kind_text_of(:eval_cleaners), do: gettext("takes private details out of new examples")
  defp kind_text_of(:checks), do: gettext("adds checks of an answer")
  defp kind_text_of(:check_packs), do: gettext("adds packs of checks")
  defp kind_text_of(:eval_reports), do: gettext("adds numbers to an eval run")
  defp kind_text_of(:platforms), do: gettext("adds chat platforms")
  defp kind_text_of(:coding_agents), do: gettext("adds coding agents")
  defp kind_text_of(:coding_boxes), do: gettext("adds boxes a coding agent runs in")
  defp kind_text_of(:coding_checks), do: gettext("adds checks of an agent's work")
  defp kind_text_of(:coding_hosts), do: gettext("adds places code is kept")
  defp kind_text_of(:proofreaders), do: gettext("reads a language for spelling mistakes")
  defp kind_text_of(:eval_gates), do: gettext("adds what an eval run may stop")
  defp kind_text_of(:theme_parts), do: gettext("adds a part of the themes copied between sites")
  defp kind_text_of(_kind), do: gettext("adds parts of a kind")

  defp other_event_text(@run_before_start), do: gettext("runs before a run starts")
  defp other_event_text(@step_before_run), do: gettext("runs before every step")
  defp other_event_text(@step_after_run), do: gettext("runs after every step")
  defp other_event_text(@step_on_error), do: gettext("runs when a step fails")

  defp other_event_text(@step_confidence),
    do: gettext("says whether a step at level 3 is sure enough to run alone")

  defp other_event_text(@limits), do: gettext("changes the engine's limits")
  defp other_event_text(@settings_limits), do: gettext("adds rows to the limits")
  defp other_event_text(@plugin_settings), do: gettext("declares its own settings")
  defp other_event_text(@bot_templates), do: gettext("adds what a new bot or team starts from")
  defp other_event_text(@trigger_events), do: gettext("labels the CMS events a trigger starts on")

  defp other_event_text(@workflow_to_do),
    do: gettext("adds what a workflow needs before it is published")

  defp other_event_text(@export_columns), do: gettext("adds columns to a runs export")
  defp other_event_text(@runs_filters), do: gettext("adds filters to the runs list")
  defp other_event_text(@tool_risks), do: gettext("sets how risky a tool is")
  defp other_event_text(@script_api), do: gettext("adds what a Lua script can call")

  defp other_event_text(@receipt_finished),
    do: gettext("hears a change the CMS has finished checking")

  defp other_event_text(@receipt_links), do: gettext("links a receipt to the record it changed")

  defp other_event_text(@alert_deliver),
    do: gettext("sends alerts to a place it adds, such as a chat")

  defp other_event_text(@channels), do: gettext("adds a chat channel a step sends to")
  defp other_event_text(@channel_heard), do: gettext("takes what a person said in a chat")

  defp other_event_text(@channel_reply),
    do: gettext("makes an answer in a chat ask a person first")

  defp other_event_text(@channel_forget),
    do: gettext("lets go of what it keeps of somebody in a chat")

  defp other_event_text(@hub_tools), do: gettext("adds tools an agent calls through the MCP hub")
  defp other_event_text(@hub_groups), do: gettext("adds tool groups of the MCP hub")
  defp other_event_text(@hub_rules), do: gettext("keeps agents from some tools of the MCP hub")

  defp other_event_text(@hub_checks),
    do: gettext("checks every call through the MCP hub, before and after it runs")

  defp other_event_text(@hub_sign_ins), do: gettext("adds a way to sign in to the MCP hub")

  defp other_event_text(@hub_server_kinds),
    do: gettext("adds kinds of outside servers behind the MCP hub")

  defp other_event_text(@hub_call_sinks),
    do: gettext("writes each finished MCP hub call to a place it adds")

  defp other_event_text(@hub_sections), do: gettext("adds sections to the MCP hub's pages")

  defp other_event_text(@hub_connect),
    do: gettext("adds an agent the MCP hub writes its Connect lines for")

  defp other_event_text(@hub_open_gate),
    do: gettext("decides whether a site may open an MCP to anyone")

  defp other_event_text(@hub_person_actions),
    do: gettext("hides or adds a button on a person's agent access")

  defp other_event_text(@people_tiles), do: gettext("adds numbers to the top of People")

  defp other_event_text(@event_write),
    do: gettext("adds a source to the log of the Control room")

  defp other_event_text(@knowledge_sections),
    do: gettext("hides or reorders the sections of the Knowledge page")

  defp other_event_text(@checks_sections),
    do: gettext("hides or reorders the sections of Checks and learning")

  defp other_event_text(@knowledge_note_before_save),
    do: gettext("holds a note for a person or refuses it before it is saved")

  defp other_event_text(@knowledge_item_before_index),
    do: gettext("changes an item's text or skips it before Knowledge cuts it")

  defp other_event_text(@knowledge_item_indexed),
    do: gettext("hears that Knowledge indexed an item")

  defp other_event_text(@knowledge_space_before_swap),
    do: gettext("holds a new embedding model before Knowledge searches with it")

  defp other_event_text(@knowledge_search_before),
    do: gettext("rewrites, limits or refuses a Knowledge search")

  defp other_event_text(@knowledge_search_after),
    do: gettext("drops or marks a Knowledge search's hits")

  defp other_event_text(@decision_answered),
    do: gettext("hears how a person answered a decision card")

  defp other_event_text(@decision_changed),
    do: gettext("hears that a decision card waits or ended, to show it elsewhere")

  defp other_event_text(@knowledge_share_asked),
    do: gettext("hears that a note asks to be shared wider")

  defp other_event_text(@knowledge_share_decided),
    do: gettext("hears that a share request was answered, taken back or undone")

  defp other_event_text(@knowledge_eval_cases),
    do: gettext("adds cases to the Knowledge search suite")

  defp other_event_text(@spend_recorded), do: gettext("hears each usage row once it is kept")

  defp other_event_text(@ai_before_call),
    do: gettext("stops or changes a model call before it is sent")

  defp other_event_text(@ai_after_call), do: gettext("reads a model call's answer")

  defp other_event_text(@ai_agent_before_end),
    do: gettext("may have an agent look at one more thing before it ends")

  defp other_event_text(@guard_reader),
    do: gettext("reads words from outside the site in the model's place")

  defp other_event_text(@lessons_pick),
    do: gettext("leaves out or reorders the approved lessons a step or a coding agent is given")

  defp other_event_text(@lessons_evidence),
    do: gettext("leaves out or adds a repaired check before the lesson writer reads it")

  defp other_event_text(@ai_tool_before_call),
    do: gettext("refuses an agent's tool call or asks a person first")

  defp other_event_text(@budget_held), do: gettext("hears a budget that stopped a model call")

  defp other_event_text(@budget_near),
    do: gettext("hears a budget that reached its warning line")

  defp other_event_text(@model_test), do: gettext("runs the conformance test of a model provider")

  defp other_event_text(@model_key_check),
    do: gettext("checks a model provider's key before it is sealed")

  defp other_event_text(@ask), do: gettext("answers an extension's question to a model")

  defp other_event_text(@hub_card),
    do: gettext("says on a decision card what an agent's call does")

  defp other_event_text(@skills), do: gettext("adds skills an agent can use")

  defp other_event_text(@drafter),
    do: gettext("drafts a workflow from what a person describes")

  defp other_event_text(_event), do: gettext("an installer event")

  defp place_text(:before), do: gettext("Before the step")
  defp place_text(:after), do: gettext("After the step")
  defp place_text(:error), do: gettext("If it fails")

  defp hook_state(false, _on?), do: gettext("Plugin off")
  defp hook_state(true, true), do: gettext("On")
  defp hook_state(true, false), do: gettext("Off")

  defp per, do: @per

  defp used_cols, do: "grid-cols-[minmax(0,1.5fr)_130px_minmax(0,1.3fr)_150px]"

  defp used_sub(%{missing?: true}, _on?),
    do:
      gettext(
        "These cannot publish a new version until the plugin is installed. Press one to open it."
      )

  defp used_sub(_plugin, true),
    do: gettext("Workflows that use what it adds. Press one to open it.")

  defp used_sub(_plugin, false),
    do: gettext(~s(These show "missing step type" while the plugin is off. Press one to open it.))

  defp adds_title(%{missing?: true}), do: gettext("What it would bring")
  defp adds_title(_plugin), do: gettext("What it adds")

  defp adds_sub(%{missing?: true}),
    do: gettext("What the workflows of this site still name of it. Nothing of it is installed.")

  defp adds_sub(_plugin),
    do:
      gettext(
        "Everything a plugin adds comes in through an installer event. Switch the plugin off and these go away, nothing else."
      )

  defp version_text(%{missing?: true}), do: gettext("none")
  defp version_text(%{core?: true}), do: gettext("core, with the engine")
  defp version_text(plugin), do: PluginsPart.version(plugin)

  defp no_settings_text(%{missing?: true}),
    do: gettext("Its settings show here once it is installed.")

  defp no_settings_text(%{core?: true}),
    do: gettext("The settings of the engine are the limits of the site.")

  defp no_settings_text(_plugin), do: gettext("It works with what it ships.")

  defp uses_text(%{core?: true}, workflow),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step and its trigger}}\n* {{{$count} steps and its trigger}}",
        count: workflow.step_count || 0
      )

  defp uses_text(%{used: :all}, _workflow), do: gettext("Each of its runs")

  defp uses_text(plugin, workflow) do
    [
      workflow.plugin_step_count > 0 &&
        gettext(".input {$count :number}\n.match $count\none {{1 step}}\n* {{{$count} steps}}",
          count: workflow.plugin_step_count
        ),
      workflow.plugin_trigger_count > 0 &&
        gettext(
          ".input {$count :number}\n.match $count\none {{1 trigger}}\n* {{{$count} triggers}}",
          count: workflow.plugin_trigger_count
        )
    ]
    |> Enum.filter(&is_binary/1)
    |> case do
      [] -> plugin.adds
      parts -> Enum.join(parts, " " <> gettext("and") <> " ")
    end
  end
end
