# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.Tool do
  @moduledoc """
  One tool's page (#64) at `/admin/dashboard/automation/library/tools/:name`, its tab in the
  address (`?tab=overview|calls|used|policy`; an unknown one opens the first). It opens from a
  tool's name in the Library and keeps Library marked.

  What the tool is comes from its declaration (`MishkaAutomation.Tools.of/1`, the core's
  operations registry, no query): its risk class, the permissions it needs, what it takes and
  gives, the tool that takes it back, where it comes from and the checks its receipt must pass.
  A name no installed extension declares is still drawn, with a band that says so and no
  buttons, never an error.

  What it may do on the site is real: the Policy tab's three cards and the head's Turn it off or
  on ask first, then are kept for the site (`MishkaAutomation.Settings.StandIns`, under the
  settings area), with Undo. A change that loosens the tool asks why, and each change is a line of
  the activity log (`MishkaAutomationWeb.Library.ToolChanges`); a tool that deletes is locked to Never and says so. A master on All
  sites sets the default of every site.

  How much it is used (the numbers, the last 24 hours, its calls and who uses it), Try it and its
  place on the MCP hub need AI steps, bots and the hub, which Automation does not have yet: they
  come from `MishkaAutomationWeb.Library.Sample`, each with its `# TODO:`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.library.tool")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Library.{Page, Parts, Sample, ToolChanges}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @tabs ~w(overview calls used policy)
  @filters ~w(all answered asked refused)
  @drawer "tool-call-drawer"
  @way_cols "grid-cols-[minmax(0,1fr)_minmax(0,1.6fr)_120px]"

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(page_title: gettext("Tool"), site_id: user.site_id, site: site(user))
      |> assign(params: %{}, tab: "overview", filter: "all", tool: nil, call: nil)
      |> Ask.attach()
      |> Windows.attach()
      |> Toast.attach()
      |> LivePage.follow(&StandIns.topics/1)

    {:ok, new_socket}
  end

  defp site(%{site_id: nil}), do: gettext("every site")
  defp site(_user), do: gettext("this site")

  @impl true
  def handle_params(%{"name" => name} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab"]))
      |> assign(tab: if(params["tab"] in @tabs, do: params["tab"], else: "overview"))
      |> read(String.slice(name, 0, 200))

    {:noreply, new_socket}
  end

  defp read(socket, name) do
    site_id = socket.assigns.site_id
    tool = Tools.of(name)
    policy = Page.policy(tool, StandIns.tool_policies(site_id))
    off? = MapSet.member?(StandIns.tools_off(site_id), tool.name)
    workflows? = Page.any_workflow?(site_id)

    assign(socket,
      page_title: tool.name,
      tool: tool,
      policy: policy,
      off?: off?,
      workflows?: workflows?,
      use: Sample.tool_use(tool.name, policy, workflows?)
    )
  end

  defp reread(socket), do: read(socket, socket.assigns.tool.name)

  ## What the person presses

  @impl true
  # TODO: call the tool once, as a dry run or for real, through the MCP hub once it exists
  def handle_event("try", _params, socket),
    do:
      {:noreply,
       Toast.push(
         socket,
         :info,
         gettext(
           "Trying a tool comes with the AI steps and the MCP hub. Until then a tool is called only by them."
         ),
         ms: 5000
       )}

  def handle_event("change_policy", _params, %{assigns: %{tab: "policy"}} = socket),
    do: {:noreply, Toast.push(socket, :info, gettext("Pick one of the three cards below."))}

  def handle_event("change_policy", _params, socket),
    do: {:noreply, push_patch(socket, to: tab_path(socket.assigns, "policy"))}

  def handle_event("policy", %{"policy" => policy}, socket) when policy in ~w(alone ask never),
    do: {:noreply, ask_policy(socket, String.to_existing_atom(policy))}

  def handle_event("set_policy", %{"policy" => policy} = params, socket)
      when policy in ~w(alone ask never),
      do: {:noreply, set_policy(socket, String.to_existing_atom(policy), params["reason"], true)}

  def handle_event("switch", _params, %{assigns: %{off?: true}} = socket) do
    %{tool: tool, site: site} = socket.assigns

    confirm = [
      title: gettext(~s(Turn "%{name}" on on %{site}?), name: tool.name, site: site),
      body:
        gettext(
          "Steps, bots and agents can call it again, as its policy says. Say why: it is kept in the activity log."
        ),
      tone: :info,
      confirm_label: gettext("Turn it on"),
      reason: [label: gettext("Why"), required: true]
    ]

    {:noreply, Ask.ask(socket, confirm, tool, "do_on")}
  end

  def handle_event("do_on", params, socket),
    do: {:noreply, switch(socket, true, params["reason"], false)}

  def handle_event("switch", _params, socket) do
    %{tool: tool, use: use, site: site} = socket.assigns

    confirm = [
      title: gettext(~s(Turn "%{name}" off on %{site}?), name: tool.name, site: site),
      body:
        gettext(
          "No step, bot or agent can call it until it is turned on again. %{who} use it: a run that reaches one of them stops there and tells its owner. Nothing is deleted.",
          who: Parts.used_text(use)
        ),
      tone: :danger,
      confirm_label: gettext("Turn it off"),
      reason: [label: gettext("Why"), placeholder: gettext("It sent mail it should not have")]
    ]

    {:noreply, Ask.ask(socket, confirm, tool, "do_off")}
  end

  def handle_event("do_off", params, socket),
    do: {:noreply, switch(socket, false, params["reason"], true)}

  def handle_event("filter", %{"filter" => filter}, socket) when filter in @filters,
    do: {:noreply, assign(socket, :filter, filter)}

  def handle_event("call", %{"id" => id}, socket) do
    %{tool: tool, policy: policy, workflows?: workflows?} = socket.assigns

    case Enum.find(Sample.tool_calls(tool.name, policy, workflows?), &(&1.id == id)) do
      nil -> {:noreply, socket}
      call -> {:noreply, socket |> assign(:call, call) |> Windows.open(@drawer, :drawer)}
    end
  end

  # TODO: open the tool's group on the MCP hub once the hub exists
  def handle_event("hub", _params, socket),
    do:
      {:noreply,
       Toast.push(
         socket,
         :info,
         gettext(
           "The MCP hub comes with the AI steps. Until then no outside agent can call this tool."
         ),
         ms: 5000
       )}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp ask_policy(%{assigns: %{tool: %{missing?: true}}} = socket, _policy),
    do:
      Toast.push(socket, :warn, gettext("This tool is not installed, so it has no default here."))

  defp ask_policy(%{assigns: %{policy: policy}} = socket, policy), do: socket

  defp ask_policy(%{assigns: %{tool: %{locked?: true}}} = socket, _policy),
    do:
      Toast.push(
        socket,
        :warn,
        gettext(
          ~s(This tool is locked to "Never". A tool that deletes stays with a person and cannot be opened to bots.)
        ),
        ms: 6000
      )

  defp ask_policy(socket, policy) do
    %{tool: tool, policy: before, use: use, site: site} = socket.assigns

    lead =
      if Helpers.rank(policy) < Helpers.rank(before),
        do:
          gettext("This gives every step and bot that uses it more freedom, on %{site}.",
            site: site
          ),
        else: gettext("This is stricter. Steps and bots that use it follow at once.")

    confirm = [
      title:
        gettext(~s(Set "%{name}" to "%{policy}"?),
          name: tool.name,
          policy: Tools.default_label(policy)
        ),
      body:
        Enum.join(
          [
            lead,
            Page.policy_text(policy),
            gettext("%{who} use it now.", who: Parts.used_text(use))
          ],
          " "
        ),
      tone: if(policy == :never, do: :danger, else: :info),
      confirm_label: gettext("Set it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The editors review every post first"),
        required: ToolChanges.looser?(policy, before)
      ]
    ]

    Ask.ask(socket, confirm, tool, "set_policy", %{"policy" => Atom.to_string(policy)})
  end

  defp set_policy(socket, policy, reason, undo?) do
    %{current_user: user, site_id: site_id, tool: tool, site: site, policy: from} = socket.assigns
    before = StandIns.own_tool_policy(site_id, tool.name)

    case ToolChanges.policy(user, site_id, tool, from, policy, reason) do
      :ok ->
        read = reread(socket)

        text =
          gettext(~s("%{name}" is set to "%{policy}" on %{site}.),
            name: tool.name,
            policy: Tools.default_label(read.assigns.policy),
            site: site
          )

        opts = if undo?, do: [undo: {:tool_policy, before}], else: []
        Toast.push(read, :ok, text, opts)

      {:error, reason} when reason in [:locked, :why] ->
        ask_policy(socket, policy)

      {:error, _refused} ->
        refused(socket)
    end
  end

  defp switch(socket, on?, reason, undo?) do
    %{current_user: user, site_id: site_id, tool: tool, site: site} = socket.assigns
    before = StandIns.own_tool_off(site_id, tool.name)

    case ToolChanges.switch(user, site_id, tool, on?, reason) do
      :ok ->
        read = reread(socket)

        {tone, text} =
          if read.assigns.off?,
            do: {:warn, gettext(~s("%{name}" is off on %{site}.), name: tool.name, site: site)},
            else: {:ok, gettext(~s("%{name}" is on again.), name: tool.name)}

        opts = if undo?, do: [undo: {:tool_on, own_on(before)}], else: []
        Toast.push(read, tone, text, opts)

      {:error, _refused} ->
        refused(socket)
    end
  end

  defp own_on(nil), do: nil
  defp own_on(off?), do: not off?

  defp refused(socket),
    do:
      Toast.push(
        socket,
        :error,
        gettext("You may not change what a tool may do. It needs the Automation settings area.")
      )

  @impl true
  def handle_info({:toast_undo, {:tool_policy, policy}}, socket),
    do: {:noreply, set_policy(socket, policy, ToolChanges.undo_reason(), false)}

  def handle_info({:toast_undo, {:tool_on, on?}}, socket),
    do: {:noreply, switch(socket, on?, ToolChanges.undo_reason(), false)}

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &reread/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp tab_path(assigns, key),
    do: RecordPage.tab_path(Routes.tool_path(assigns.tool.name), assigns.params, key)

  ## The page

  @impl true
  def render(assigns) do
    %{tool: tool, policy: policy, workflows?: workflows?} = assigns
    calls = Sample.tool_calls(tool.name, policy, workflows?)
    users = Sample.tool_used_by(tool.name, policy, workflows?)

    assigns =
      assign(assigns,
        calls: calls,
        users: users,
        tabs: tabs(assigns, calls, users),
        state: state(assigns),
        sample: sample_note()
      )

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="tool-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={@tool.name}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Library"), navigate: Routes.library_path()},
          %{label: gettext("Tool")}
        ]}
      >
        <:pill>
          <Frame.pill tone={elem(@state, 0)} label={elem(@state, 1)} big testid="tool-state" />
          <Components.chip :if={!@tool.missing?} testid="tool-risk">
            {Tools.risk_name(@tool.risk)}
          </Components.chip>
          <Components.chip :if={@tool.locked?} testid="tool-locked">
            {gettext("locked")}
          </Components.chip>
        </:pill>
        <:sub>
          {@tool.summary}
          <span :if={@tool.source}>· {gettext("from %{source}", source: @tool.source)}</span>
        </:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
        </:actions>
        <:actions :if={!@tool.missing?}>
          <Components.action_button icon="beaker" phx-click="try" class="h-10" data-testid="tool-try">
            {gettext("Try it")}
          </Components.action_button>
          <Components.action_button
            icon="shield"
            phx-click="change_policy"
            class="h-10"
            data-testid="tool-change-policy"
          >
            {gettext("Change the policy")}
          </Components.action_button>
          <Components.action_button
            icon={(@off? && "play") || "stop"}
            phx-click="switch"
            class={["h-10", !@off? && "border-[#f0d5dc]! text-[#a23a52]!"]}
            data-testid="tool-switch"
          >
            {(@off? && gettext("Turn it on")) || gettext("Turn it off")}
          </Components.action_button>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />

      <.band :if={@off? or @tool.missing?} tool={@tool} site={@site} />

      <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="tool-stats" data-sample="true">
        <Frame.stat
          compact
          sample={@sample}
          testid="tool-stat-used"
          label={gettext("Used by")}
          value={ngettext("1 step", "%{count} steps", @use.steps)}
          note={
            if @use.bots == 0,
              do: gettext("and no bot"),
              else: ngettext("and 1 bot", "and %{count} bots", @use.bots)
          }
        />
        <Frame.stat
          compact
          sample={@sample}
          testid="tool-stat-calls"
          label={gettext("Calls today")}
          value={Frame.number((@off? && 0) || @use.calls)}
          note={calls_note(@off?, @policy, @use)}
        />
        <Frame.stat
          compact
          sample={@sample}
          testid="tool-stat-asked"
          label={gettext("Asked a person")}
          value={@use.asked}
          note={
            if @policy == :ask,
              do: gettext("before the call went out"),
              else: gettext("it does not ask")
          }
        />
        <Frame.stat
          compact
          sample={@sample}
          testid="tool-stat-refused"
          label={gettext("Refused")}
          value={@use.refused}
          note={
            if @policy == :never,
              do: gettext("every call, by its default"),
              else: gettext("a caller without the permission")
          }
        />
      </div>

      <RecordPage.tabs tabs={@tabs} tab={@tab} />

      <.overview :if={@tab == "overview"} tool={@tool} use={@use} off?={@off?} sample={@sample} />
      <.calls
        :if={@tab == "calls"}
        calls={@calls}
        filter={@filter}
        off?={@off?}
        use={@use}
        sample={@sample}
      />
      <.used
        :if={@tab == "used"}
        users={@users}
        off?={@off?}
        use={@use}
        policy={@policy}
        sample={@sample}
      />
      <.policy :if={@tab == "policy"} tool={@tool} policy={@policy} site={@site} />

      <Windows.drawer
        id="tool-call-drawer"
        title={(@call && @call.caller) || gettext("Call")}
        sub={@call && gettext("%{name} · %{when}", name: @tool.name, when: clock(@call.at))}
        icon="beaker"
        tone={@call && call_tone(@call.result)}
        ui={UIAdapter}
      >
        <div :if={@call} class="flex flex-col gap-[18px]" data-testid="tool-call" data-sample="true">
          <Components.drawer_section title={gettext("The call")}>
            <Components.drawer_rows rows={[
              {gettext("Caller"), @call.caller},
              {gettext("Acts as"), @call.acts_as},
              {gettext("Result"), result_text(@call.result)},
              {gettext("Took"), (@call.ms && "#{@call.ms} ms") || gettext("waiting")}
            ]} />
          </Components.drawer_section>
          <Components.drawer_section title={gettext("What was sent")}>
            <pre class={[
              "m-0 overflow-x-auto rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-[11.5px]",
              Components.mono_font()
            ]}>{@call.sent}</pre>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("What came back")}>
            <pre class={[
              "m-0 overflow-x-auto rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-[11.5px]",
              Components.mono_font()
            ]}>{@call.back}</pre>
          </Components.drawer_section>
        </div>
      </Windows.drawer>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # TODO: read how much a tool is used from the MCP hub's call log once AI steps, bots and the hub exist
  defp sample_note,
    do:
      gettext(
        "AI steps, bots and the MCP hub do not call tools yet. Every number here is a sample until they do."
      )

  defp calls_note(true, _policy, _use), do: gettext("none since it is off")
  defp calls_note(false, :never, _use), do: gettext("it may never be called")
  defp calls_note(false, _policy, %{calls: 0}), do: gettext("nobody called it today")

  defp calls_note(false, _policy, use),
    do: gettext("answered in %{ms} ms or less", ms: use.usual_ms)

  defp state(%{tool: %{missing?: true}}), do: {:mute, gettext("Not installed")}
  defp state(%{off?: true}), do: {:mute, gettext("Turned off")}
  defp state(%{policy: :alone}), do: {:ok, Tools.default_label(:alone)}
  defp state(%{policy: :ask}), do: {:warn, Tools.default_label(:ask)}
  defp state(%{policy: :never}), do: {:bad, Tools.default_label(:never)}

  defp tabs(assigns, calls, users) do
    path = Routes.tool_path(assigns.tool.name)

    [
      {"overview", gettext("Overview"), nil},
      {"calls", gettext("Calls"), if(assigns.off?, do: nil, else: length(calls))},
      {"used", gettext("Used by"), length(users)},
      {"policy", gettext("Policy"), nil}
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

  attr(:tool, :map, required: true)
  attr(:site, :string, required: true)

  defp band(%{tool: %{missing?: true}} = assigns) do
    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0d5dc] bg-[#fdf8f8] px-[18px] py-3.5"
      data-testid="tool-band"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbeef1] text-[#a23a52]">
        <Components.glyph name="warn" size={16} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Not in the list of this site yet")}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "No installed extension declares this tool. A step or a bot that names it is refused until one does."
          )}
        </div>
      </div>
      <Components.action_button navigate={Routes.library_path()} class="h-9">
        {gettext("Open the Library")}
      </Components.action_button>
    </section>
    """
  end

  defp band(assigns) do
    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f6f5f2] px-[18px] py-3.5"
      data-testid="tool-band"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
        <Components.glyph name="stop" size={16} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Turned off on %{site}", site: @site)}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "No step, bot or agent can call it. A run that reaches it stops there and tells its owner."
          )}
        </div>
      </div>
      <Components.action_button phx-click="switch" class="h-9" data-testid="tool-band-on">
        {gettext("Turn it on")}
      </Components.action_button>
    </section>
    """
  end

  ## Overview

  @tool_step "cms.tool_call"

  attr(:tool, :map, required: true)
  attr(:use, :map, required: true)
  attr(:off?, :boolean, required: true)
  attr(:sample, :string, required: true)

  defp overview(assigns) do
    {path, group} = Sample.hub_group(assigns.tool.name)

    assigns =
      assign(assigns,
        path: path,
        group: group,
        peak: max(Enum.max(assigns.use.bars), 1),
        way_cols: @way_cols,
        tool_step: @tool_step
      )

    ~H"""
    <div
      class="grid grid-cols-12 items-start gap-4 max-[980px]:grid-cols-1"
      data-testid="tool-overview"
    >
      <Frame.part
        title={gettext("What it is")}
        sub={gettext("Declared once by its extension. Automation never changes what a tool does.")}
        class="col-span-7 max-[980px]:col-span-1"
        testid="tool-facts"
      >
        <Frame.facts
          rows={facts(@tool)}
          mono={[gettext("Its action"), gettext("Can be undone")]}
        />
      </Frame.part>

      <Frame.part
        title={gettext("Calls, last 24 hours")}
        sub={bars_text(@off?, @use)}
        sample={@sample}
        class="col-span-5 max-[980px]:col-span-1"
        testid="tool-bars"
      >
        <div
          class="mt-3.5 flex h-16 items-end gap-[3px] border-b border-[#ecebe6]"
          data-sample="true"
        >
          <span
            :for={{count, hour} <- Enum.with_index(@use.bars)}
            class={[
              "flex-[1_1_0] rounded-t-[2px]",
              (hour == 23 && "bg-[#6d69e6]") || "bg-[#c9c7f2]"
            ]}
            style={"height: #{(@off? && 0) || round(count / @peak * 58)}px"}
          ></span>
        </div>
        <div class={[
          "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]",
          Components.mono_font()
        ]}>
          <span>{gettext("24 hours ago")}</span>
          <span>{gettext("now")}</span>
        </div>
      </Frame.part>

      <Frame.part
        title={gettext("One thing, used three ways")}
        sub={
          gettext(
            "The same declaration gives a step for the builder, a tool for an AI step or a bot, and an MCP tool for outside agents."
          )
        }
        sample={
          gettext(
            "How many steps and bots may call it, and its address on the MCP hub, are samples until AI steps, bots and the hub exist."
          )
        }
        flush
        flush_top={16}
        class="col-span-12 max-[980px]:col-span-1"
        testid="tool-ways"
      >
        <Components.list_head cols={@way_cols} class="max-[640px]:hidden">
          <span>{gettext("Way")}</span>
          <span>{gettext("Where")}</span>
          <span></span>
        </Components.list_head>
        <.way
          name={gettext("A step in the builder")}
          where={gettext(~s(As a "Tool call" step, with its inputs as fields))}
          link={gettext("Open the step type")}
          navigate={Routes.step_type_path(@tool_step)}
        />
        <.way
          name={gettext("A tool of an AI step or a bot")}
          where={
            gettext("%{steps} and %{bots} may call it",
              steps: ngettext("1 step", "%{count} steps", @use.steps),
              bots: ngettext("1 bot", "%{count} bots", @use.bots)
            )
          }
          link={gettext("Open the Library")}
          navigate={Routes.library_path()}
        />
        <.way
          name={gettext("An MCP tool on the hub")}
          where={"#{@path} · #{@group}"}
          mono
          link={gettext("Open the hub")}
          click="hub"
        />
      </Frame.part>
    </div>
    """
  end

  defp bars_text(true, _use), do: gettext("It is off, so nothing calls it.")
  defp bars_text(false, %{calls: 0}), do: gettext("Nobody called it in the last day.")
  defp bars_text(false, _use), do: gettext("Each bar is one hour. The last one is this hour.")

  attr(:name, :string, required: true)
  attr(:where, :string, required: true)
  attr(:link, :string, required: true)
  attr(:navigate, :string, default: nil)
  attr(:click, :string, default: nil)
  attr(:mono, :boolean, default: false)

  defp way(assigns) do
    assigns = assign(assigns, :cols, @way_cols)

    ~H"""
    <div
      class={[
        "relative grid items-center gap-3 border-b border-[#f0efea] px-5 py-[11px] last:border-b-0 max-[640px]:grid-cols-1 max-[640px]:gap-1",
        @cols
      ]}
      data-testid="tool-way"
    >
      <span class="min-w-0 truncate text-[12.5px] font-bold text-[#17161a]">{@name}</span>
      <span class={[
        "min-w-0 truncate text-xs font-medium text-[#5c5a54]",
        @mono && Components.mono_font()
      ]}>
        {@where}
      </span>
      <.link
        :if={@navigate}
        navigate={@navigate}
        class="text-right text-xs font-bold text-[#4f4bcc] no-underline max-[640px]:text-left"
        data-testid="tool-way-link"
      >
        {@link}
      </.link>
      <button
        :if={@click}
        type="button"
        phx-click={@click}
        class="cursor-pointer border-0 bg-transparent p-0 text-right text-xs font-bold text-[#4f4bcc] max-[640px]:text-left"
        data-testid="tool-way-link"
      >
        {@link}
      </button>
    </div>
    """
  end

  defp facts(%Tools{missing?: true} = tool),
    do: [{gettext("Name"), tool.name}, {gettext("Comes from"), gettext("No installed extension")}]

  defp facts(%Tools{} = tool) do
    [
      {gettext("Risk class"), Tools.risk_name(tool.risk)},
      {gettext("Runs as"), gettext("The person or bot that calls it")},
      {gettext("Needs"), needs(tool.needs)},
      {gettext("Takes"), takes(tool.takes)},
      {gettext("Gives"), tool.gives || gettext("an answer")},
      {gettext("Can be undone"), tool.undo || gettext("No")},
      {gettext("Comes from"), tool.source},
      {gettext("Its action"), action(tool)},
      {gettext("Its receipt checks"), checks(tool.checks)}
    ]
  end

  defp needs([]), do: gettext("Signed in")
  defp needs(permissions), do: Enum.join(permissions, ", ")

  defp takes([]), do: gettext("nothing")

  defp takes(inputs),
    do: Enum.map_join(inputs, ", ", &if(&1.needed?, do: &1.name <> " *", else: &1.name))

  defp action(%{resource: nil}), do: "—"
  defp action(%{resource: resource, action: action}), do: "#{inspect(resource)}.#{action}"

  defp checks([]), do: gettext("none")
  defp checks(names), do: Enum.map_join(names, ", ", &String.replace(&1, "_", " "))

  ## Calls

  @call_cols "grid-cols-[92px_minmax(0,1.2fr)_minmax(0,1.2fr)_150px_80px]"
  @used_cols "grid-cols-[minmax(0,1.2fr)_minmax(0,1.2fr)_100px_110px_150px]"

  attr(:calls, :list, required: true)
  attr(:filter, :string, required: true)
  attr(:off?, :boolean, required: true)
  attr(:use, :map, required: true)
  attr(:sample, :string, required: true)

  defp calls(assigns) do
    shown =
      Enum.filter(
        assigns.calls,
        &(assigns.filter == "all" or Atom.to_string(&1.result) == assigns.filter)
      )

    count = fn result -> Enum.count(assigns.calls, &(&1.result == result)) end

    assigns =
      assign(assigns,
        shown: shown,
        cols: @call_cols,
        options: [
          %{value: "all", label: gettext("All"), count: length(assigns.calls)},
          %{value: "answered", label: gettext("Answered"), count: count.(:answered)},
          %{value: "asked", label: gettext("Asked a person"), count: count.(:asked)},
          %{value: "refused", label: gettext("Refused"), count: count.(:refused)}
        ]
      )

    ~H"""
    <Frame.part
      title={gettext("Calls, as they pass")}
      sub={gettext("Press a call to see what was sent and what came back.")}
      sample={@sample}
      flush
      flush_top={16}
      testid="tool-calls"
    >
      <:tools>
        <Components.segmented
          options={@options}
          value={@filter}
          event="filter"
          param="filter"
          label={gettext("Result")}
          testid="tool-calls-filter"
        />
      </:tools>
      <div class="overflow-x-auto" data-sample="true">
        <div class={["min-w-[620px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
            <span>{gettext("Time")}</span>
            <span>{gettext("Caller")}</span>
            <span>{gettext("Acts as")}</span>
            <span>{gettext("Result")}</span>
            <span class="text-right">{gettext("Took")}</span>
          </Components.list_head>
          <button
            :for={call <- @shown}
            type="button"
            phx-click="call"
            phx-value-id={call.id}
            class={[
              "mk-row grid w-full cursor-pointer items-center gap-3 border-0 border-b border-[#f0efea] bg-transparent px-5 py-2.5 text-left",
              @cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="tool-call-line"
          >
            <span class={[
              "text-xs text-[#5c5a54]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Time")}</Components.card_label>
              {clock(call.at)}
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Caller")}</Components.card_label>
              <span class="block max-w-full truncate text-[12.5px] font-bold text-[#17161a]">
                {call.caller}
              </span>
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Acts as")}</Components.card_label>
              <span class="block max-w-full truncate text-xs font-medium text-[#5c5a54]">
                {call.acts_as}
              </span>
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("Result")}</Components.card_label>
              <Frame.pill tone={call_tone(call.result)} label={result_text(call.result)} />
            </span>
            <span class={[
              "text-right text-xs text-[#5c5a54]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Took")}</Components.card_label>
              {(call.ms && "#{call.ms} ms") || gettext("waiting")}
            </span>
          </button>
          <div :if={@shown == []} class="px-5 py-8 text-center" data-testid="tool-calls-empty">
            <div class="text-sm font-bold text-[#17161a]">
              {(@calls == [] && gettext("No call yet")) || gettext("No call of this kind")}
            </div>
            <div class="mt-1 text-xs font-medium text-[#6f6d68]">
              {(@calls == [] &&
                  gettext("Nothing on this site calls it: it has no workflow yet.")) ||
                gettext("None of its latest calls ended this way. Pick another filter.")}
            </div>
          </div>
        </div>
      </div>
      <p class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "Showing the latest %{n} of %{total} calls today. The log keeps every call for 30 days. Secrets are replaced before a line is written.",
          n: length(@calls),
          total: Frame.number(calls_total(@off?, @use))
        )}
      </p>
    </Frame.part>
    """
  end

  # Every call today: a tool that may never be called has only refused ones.
  defp calls_total(true, _use), do: 0
  defp calls_total(false, %{calls: 0, refused: refused}), do: refused
  defp calls_total(false, %{calls: calls}), do: calls

  defp clock(at), do: Calendar.strftime(at, "%H:%M:%S")

  defp call_tone(:answered), do: :ok
  defp call_tone(:asked), do: :warn
  defp call_tone(_refused), do: :bad

  defp result_text(:answered), do: gettext("Answered")
  defp result_text(:asked), do: gettext("Asked a person")
  defp result_text(_refused), do: gettext("Refused")

  ## Used by

  attr(:users, :list, required: true)
  attr(:off?, :boolean, required: true)
  attr(:use, :map, required: true)
  attr(:policy, :atom, required: true)
  attr(:sample, :string, required: true)

  defp used(assigns) do
    assigns = assign(assigns, :cols, @used_cols)

    ~H"""
    <Frame.part
      title={gettext("Where it is used")}
      sub={gettext("A step or a bot can be stricter than the default, never looser.")}
      sample={@sample}
      flush
      flush_top={16}
      testid="tool-used"
    >
      <div class="overflow-x-auto" data-sample="true">
        <div class={["min-w-[620px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
            <span>{gettext("Step or bot")}</span>
            <span>{gettext("In")}</span>
            <span>{gettext("Kind")}</span>
            <span class="text-right">{gettext("Calls today")}</span>
            <span>{gettext("There it")}</span>
          </Components.list_head>
          <div
            :for={user <- @users}
            class={[
              "grid items-center gap-3 border-b border-[#f0efea] px-5 py-2.5",
              @cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="tool-used-row"
          >
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Step or bot")}</Components.card_label>
              <span class="block max-w-full truncate text-[12.5px] font-bold text-[#17161a]">
                {user.name}
              </span>
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("In")}</Components.card_label>
              <span class="block max-w-full truncate text-xs font-medium text-[#5c5a54]">
                {user.where}
              </span>
            </span>
            <span class={["text-xs font-medium text-[#5c5a54]", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Kind")}</Components.card_label>
              {user.kind}
            </span>
            <span class={[
              "text-right text-xs text-[#17161a]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Calls today")}</Components.card_label>
              {(@off? && 0) || user.calls}
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("There it")}</Components.card_label>
              <Frame.pill
                tone={(@off? && :mute) || policy_tone(stricter(user.there, @policy))}
                label={
                  (@off? && gettext("Off")) || Tools.default_label(stricter(user.there, @policy))
                }
              />
            </span>
          </div>
          <div :if={@users == []} class="px-5 py-8 text-center" data-testid="tool-used-empty">
            <div class="text-sm font-bold text-[#17161a]">{gettext("Nothing uses it yet")}</div>
            <div class="mt-1 text-xs font-medium text-[#6f6d68]">
              {gettext(
                "No step and no bot on this site has this tool. Add it to an AI step in the builder, or give it to a bot."
              )}
            </div>
          </div>
        </div>
      </div>
      <p :if={@users != []} class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "Showing the %{n} you can open from here. All %{steps}: filter Workflows by this tool.",
          n: length(@users),
          steps: ngettext("1 step", "%{count} steps", @use.steps)
        )}
      </p>
    </Frame.part>
    """
  end

  defp stricter(there, policy),
    do: if(Helpers.rank(there) > Helpers.rank(policy), do: there, else: policy)

  defp policy_tone(:alone), do: :ok
  defp policy_tone(:ask), do: :warn
  defp policy_tone(:never), do: :bad

  ## Policy

  attr(:tool, :map, required: true)
  attr(:policy, :atom, required: true)
  attr(:site, :string, required: true)

  defp policy(assigns) do
    assigns = assign(assigns, :levels, levels(assigns.tool, assigns.policy))

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4 max-[980px]:grid-cols-1" data-testid="tool-policy">
      <Frame.part
        title={gettext("What it may do by default on %{site}", site: @site)}
        sub={
          if @tool.locked?,
            do:
              gettext(
                "This tool deletes, so it is locked: it stays with a person at every level, on every site."
              ),
            else: gettext("Pick one. A step or a bot can be stricter, never looser.")
        }
        flush
        flush_top={16}
        class="col-span-12 max-[980px]:col-span-1"
      >
        <div class="grid grid-cols-3 gap-[9px] px-5 pb-4 max-[640px]:grid-cols-1">
          <button
            :for={choice <- [:alone, :ask, :never]}
            type="button"
            phx-click="policy"
            phx-value-policy={choice}
            disabled={@tool.locked? and @policy != choice}
            aria-disabled={to_string(@tool.locked? and @policy != choice)}
            aria-pressed={to_string(@policy == choice)}
            class={[
              "mk-card flex items-start gap-[9px] rounded-[13px] border px-3 py-[11px] text-left text-[#1b1a18]",
              @policy == choice && "cursor-pointer border-[#5b57d6] bg-[#faf9ff]",
              @policy != choice && !@tool.locked? && "cursor-pointer border-[#e2e0d9] bg-white",
              @policy != choice && @tool.locked? &&
                "cursor-not-allowed border-[#e2e0d9] bg-[#f7f6f3] opacity-60"
            ]}
            data-testid={"tool-policy-#{choice}"}
          >
            <span class={[
              "mt-px box-border h-4 w-4 flex-none rounded-full bg-white",
              (@policy == choice && "border-[5px] border-[#5b57d6]") ||
                "border-2 border-[#cfcdc6]"
            ]}></span>
            <span class="min-w-0 flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {Tools.default_label(choice)}
              </span>
              <span class="mt-0.5 block text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]">
                {Page.policy_text(choice)}
              </span>
            </span>
          </button>
        </div>
      </Frame.part>

      <Frame.part
        title={gettext("What that means at each level")}
        sub={gettext("The level belongs to the workflow or the bot that calls it.")}
        flush
        flush_top={16}
        class="col-span-7 max-[980px]:col-span-1"
        testid="tool-levels"
      >
        <Components.list_head cols="grid-cols-[110px_minmax(0,1fr)_190px]">
          <span>{gettext("Level")}</span>
          <span>{gettext("Rule of the level")}</span>
          <span>{gettext("This tool")}</span>
        </Components.list_head>
        <div
          :for={{level, rule, here, tone} <- @levels}
          class="grid grid-cols-[110px_minmax(0,1fr)_190px] items-center gap-3 border-b border-[#f0efea] px-5 py-2.5 last:border-b-0"
          data-testid="tool-level"
        >
          <span class="text-[12.5px] font-bold text-[#17161a]">{level}</span>
          <span class="text-xs font-medium text-[#5c5a54]">{rule}</span>
          <span><Frame.pill tone={tone} label={here} /></span>
        </div>
      </Frame.part>

      <Frame.part
        title={gettext("Kept safe")}
        sub={gettext("The same for every tool.")}
        class="col-span-5 max-[980px]:col-span-1"
        testid="tool-safe"
      >
        <div class="mt-3 flex flex-col">
          <.safe
            title={gettext(~s(The caller needs "%{needs}"), needs: needs(@tool.needs))}
            note={gettext("A caller without it does not even see the tool in its list")}
            tone={:ok}
          />
          <.safe
            title={gettext("A change of the default asks first")}
            note={
              gettext("A looser one asks why. Each is kept in the activity log, with who and why")
            }
            tone={:ok}
          />
          <.safe
            title={(@tool.locked? && gettext("Locked on every site")) || gettext("Not locked")}
            note={
              (@tool.locked? && gettext("A master cannot open it to bots either")) ||
                gettext("A master sets the default of every site on All sites")
            }
            tone={(@tool.locked? && :bad) || :mute}
          />
          <.safe
            title={gettext("Its receipt is checked")}
            note={gettext("It worked only when %{checks} pass", checks: checks(@tool.checks))}
            tone={:ok}
          />
        </div>
      </Frame.part>
    </div>
    """
  end

  attr(:title, :string, required: true)
  attr(:note, :string, required: true)
  attr(:tone, :atom, required: true)

  defp safe(assigns) do
    ~H"""
    <div class="flex items-start gap-2.5 border-t border-[#f0efea] py-2.5">
      <span class="pt-1"><Components.dot tone={@tone} /></span>
      <span class="min-w-0">
        <span class="block text-[12.5px] font-bold text-[#17161a]">{@title}</span>
        <span class="block text-[11.5px] font-medium text-[#6f6d68]">{@note}</span>
      </span>
    </div>
    """
  end

  # What the tool does at each level: a read runs alone everywhere; otherwise its default decides,
  # as the Trust ladder's rules say.
  defp levels(tool, policy) do
    here =
      cond do
        tool.risk == :read and policy != :never -> List.duplicate(:alone, 4)
        policy == :never -> List.duplicate(:never, 4)
        policy == :ask and tool.locked? -> List.duplicate(:ask_every, 4)
        policy == :ask -> [:ask_every, :ask_every, :ask_unsure, :reports]
        true -> [:ask_every, :alone, :alone, :alone]
      end

    rules = [
      gettext("Asks every time"),
      gettext("Asks before outside actions"),
      gettext("Asks only when unsure"),
      gettext("Runs alone, reports after")
    ]

    for {{rule, mode}, n} <- Enum.with_index(Enum.zip(rules, here), 1) do
      {label, tone} = mode(mode)
      {gettext("Level %{n}", n: n), rule, label, tone}
    end
  end

  defp mode(:alone), do: {gettext("Runs alone"), :ok}
  defp mode(:reports), do: {gettext("Runs alone, reports after"), :ok}
  defp mode(:ask_every), do: {gettext("Asks every time"), :warn}
  defp mode(:ask_unsure), do: {gettext("Asks only when unsure"), :info}
  defp mode(:never), do: {gettext("Never"), :bad}
end
