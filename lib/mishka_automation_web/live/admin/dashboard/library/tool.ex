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
  A name no installed extension declares is still drawn, with a band that says so, no buttons and
  no Policy tab, never an error.

  An outside server's tool is one site's. A master on All sites opens it as that site's admin, its
  name at the head: the site `?site=` names, which every link from a site's own record carries,
  else the only site that has it; when several have it the page asks which
  (`MishkaAutomation.Hub.Page.ToolSiteForm`).

  What it may do on the site is real: the Policy tab's three cards and the head's Turn it off or
  on ask first, then are kept for the site (`MishkaAutomation.Settings.StandIns`, under the
  settings area), with Undo. A choice made there can be taken back, so the tool follows All sites'
  choice or its default again. A change that loosens the tool asks why, and each change is a line of
  the activity log (`MishkaAutomationWeb.Library.ToolChanges`); a tool that deletes is locked to Never and says so. A master on All
  sites sets the default of every site. A tool of an outside server that says it only reads is a
  change until a person confirms it here (`:claim` on the Policy tab, ADR 0046), with a why; the row
  says who confirmed it and when, and, once the server changed the tool, that the confirmation no
  longer holds and why. While its server does not answer the head and a band say so, with Open the
  server; the page follows the server's row. A tool a rule of the site's blocklist refuses
  (`MishkaAutomation.BlockRule.blocks_step?/2`, read once with the page) says "Blocked by a rule"
  at its head and on its Used by rows instead of its policy, each a link to Trust's Never allowed;
  a rule added or lifted on the site reads it again in place (`MishkaAutomation.Topics.block_rules/1`).

  How much it is used is real, read from the step runs of the site's "Use a CMS tool" steps and
  the MCP hub's call log, where an AI agent step's calls are (`MishkaAutomation.Tools.Use`) after the page connects, with a skeleton
  until then and **Try again** when the read failed (`MishkaAutomationWeb.PageRead`), in eight
  queries: the four numbers and the 24 bars in two (one of each log, a step's own hub call
  counted once), the workflows that call it (Used by) with their calls today in
  one, how many they are and how many AI steps name it in one, the agents that called it through the hub in the last 30 days (Used by,
  the ones the Library's row counts, `MishkaAutomation.Tools.Use.agents/4`) with their calls and
  last call in one and its count, its latest calls (Calls, each opening what was sent and what came back) in two, its
  workflow steps' and the agents' through the MCP hub, newest first together
  (`MishkaAutomation.Tools.Use.merged/2`). A new or changed call of this tool, from a step or the
  hub, reads them again in place, once for a burst, and a new one is marked for a moment in Calls
  (`MishkaAutomation.Topics.tool_calls/1`, `MishkaAutomation.Topics.hub_calls/1`). A master on All
  sites reads all of it for every site at once (`MishkaAutomation.Hub.Numbers.scope/2`): each workflow,
  agent, bot and call names its site, and what it does there is that site's own rule. The Site filter
  opens the page on one of them (`?site=`), with its choices, its use and its calls.

  Its place on the MCP hub is real: the third way names the addresses of the hub's groups that
  hold it (`MishkaAutomation.Hub.Page.Facts.groups_of/1`, no query) and opens the hub. Try it of a
  tool that reads opens the hub's Try it with the tool described, ready to call as the person,
  read only; of a tool that changes things it opens a window on this page
  (`MishkaAutomationWeb.Hub.ToolTry`) that calls it once through the hub's door as the person,
  with its arguments, as a key that may change things or a read-only one, or only checks it
  and shows what it would set (Dry run, `MishkaAutomation.Hub.Call.dry_run/3`). Under
  the Overview come the `:panel` parts of `automation.tool` (`MishkaCmsCoreWeb.Live.Admin.PageParts`):
  the hub's own "On the MCP hub" (`MishkaAutomationWeb.Hub.ToolHub`) and any extension's, each
  given the tool as `record` and `%{actor:, site_id:, origin:, closed?:}`: `closed?` says that no
  agent finds it here, as it is off or a rule makes it Never.

  What really happens with it on the site under the tightest rule is one answer
  (`MishkaAutomation.Hub.Rules.here/3`): the state in the head, the Used by rows, "What that means
  at each level" and the result over "Rules on this tool" all read it, so a rule that asks first
  shows in each of them while the three cards keep the site's own choice. The Policy tab's "Rules on
  this tool" lists every rule of the site's set that covers it (`MishkaAutomation.Hub.Rules.on/2`:
  All sites', the site's, the extensions' and its action's), strictest first, each with where it
  comes from and its line, under the result in one sentence; a choice of the three cards looser
  than the rule that caps it (`MishkaAutomation.Hub.Rules.cap/2`) is disabled with the cap named.
  A rule added or taken away anywhere reads it again in place (`MishkaAutomation.Topics.hub_rules/1`
  and the installer's broadcast for a plugin of `"hub:rules"`).

  The bots that may call it are one read more (`MishkaAutomation.Tools.Use.bots/4`), after them.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.library.tool")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :tool})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{
    BlockRule,
    Events,
    HubServer,
    People,
    PlainWords,
    Run,
    Scope,
    SiteClock,
    Tools,
    Topics,
    Wait
  }

  alias MishkaAutomation.Engine.Needs.Waiters
  alias MishkaAutomation.Hub.AloneWhen
  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.Hub.Page.{Agent, Facts, ToolArgs, ToolSiteForm}
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Hub.Rules.Names
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools.{AsksWhen, Use}
  alias MishkaAutomationWeb.Bots.Words, as: BotWords
  alias MishkaAutomationWeb.{Components, Design, PageRead, Routes, UIAdapter, Undo}
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.Hub.{ToolTry, Tried}
  alias MishkaAutomationWeb.Library.{Page, Parts, ToolChanges, ToolNeeds}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers

  import MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers, only: [is_rules_message: 1]
  alias MishkaAutomationWeb.Needs, as: Story
  alias MishkaAutomationWeb.People.Parts, as: PeopleParts
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Trust.Cells
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @tabs ~w(overview calls used policy)
  @filters ~w(all answered asked waits refused)
  @drawer "tool-call-drawer"
  @way_cols "grid-cols-[minmax(0,1fr)_minmax(0,1.6fr)_120px]"
  @unused %{
    workflows: [],
    count: 0,
    tool_steps: 0,
    ai_steps: 0,
    agents: [],
    agents_count: 0,
    bots: [],
    bots_count: 0
  }

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(page_title: gettext("Tool"), site_id: user.site_id, site: site(user))
      |> assign(which_site?: which_site?(socket.assigns, params))
      |> assign(sites?: sites?(user, params))
      |> assign(scope: Numbers.scope(user, user.site_id))
      |> assign(site_name: site_name(user))
      |> assign(params: %{}, tab: "overview", filter: "all", tool: nil, call: nil, trying?: false)
      |> assign(confirming: nil, choosing: nil)
      |> assign(needed: Waiters.none(), said: [])
      |> assign(use: Use.none(), used: @unused, calls: [], use_of: nil, fresh: [], there: %{})
      |> Ask.attach()
      |> Windows.attach()
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&tool_topics/1)

    if connected?(socket), do: MishkaInstaller.subscribe("event")

    {:ok, new_socket}
  end

  # On All sites the tool of an outside server that several sites have asks which one
  # (`MishkaAutomationWeb.RecordSite` opened it for the one that has it).
  defp which_site?(%{current_user: %{site_id: nil}}, %{"name" => name}),
    do: Servers.prefix(name) != nil and Servers.tool_site(name, nil) == :several

  defp which_site?(_one_site, _params), do: false

  # A master with All sites picked keeps the page of a tool every site has to one of them.
  defp sites?(user, %{"name" => name}),
    do:
      Servers.prefix(name) == nil and AdminSite.master?(user) and
        AdminSite.chosen(user) == AdminSite.all()

  defp tool_topics(site_id),
    do:
      StandIns.topics(site_id) ++
        Topics.tool_calls(site_id) ++
        Topics.runs(site_id) ++
        Topics.cards(site_id) ++
        Topics.hub_calls(site_id) ++
        Topics.hub_rules(site_id) ++ Topics.block_rules(site_id) ++ Topics.hub_servers(site_id)

  defp site_name(user) do
    with true <- AdminSite.master?(user),
         name when is_binary(name) <- MishkaAutomationWeb.Helpers.site_name(user) do
      name
    else
      _site_admin_or_all_sites -> nil
    end
  end

  defp site(%{site_id: nil}), do: gettext("every site")
  defp site(_user), do: gettext("this site")

  @impl true
  def handle_params(%{"name" => name} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(origin: Facts.origin(socket.assigns.site_id))
      |> assign(params: Map.take(params, ["tab", "site"]), fresh: [])
      |> read(String.slice(name, 0, 200))
      |> start_use()
      |> pick_tab(params["tab"])

    {:noreply, new_socket}
  end

  # A tool nobody has holds no policy, so its page has no Policy tab.
  defp pick_tab(%{assigns: %{tool: tool}} = socket, tab) do
    shown? = tab in @tabs and not (tab == "policy" and tool.missing?)
    assign(socket, :tab, if(shown?, do: tab, else: "overview"))
  end

  defp read(socket, name) do
    site_id = socket.assigns.site_id
    tool = Tools.of(name, site_id)
    policy = Page.policy(tool, StandIns.tool_policies(site_id))
    off? = MapSet.member?(StandIns.tools_off(site_id), tool.name)
    blocks = blocks(tool, socket.assigns.current_user)
    rules = Rules.of(site_id)
    here = Rules.here(rules, tool, socket.assigns.current_user)

    context = %{
      actor: socket.assigns.current_user,
      site_id: site_id,
      origin: socket.assigns.origin,
      closed?: off? or here.agent.cap == :never
    }

    socket
    |> assign(
      page_title: Tools.name_of(tool.name),
      tool: tool,
      policy: policy,
      own_policy: StandIns.own_tool_policy(site_id, tool),
      confirmed_by: confirmed_by(tool, socket.assigns.current_user),
      off?: off?,
      said: ToolNeeds.said(tool.name, site_id, socket.assigns.current_user),
      needed: ToolNeeds.read(tool.name, socket.assigns.scope),
      blocks: blocks,
      blocked: blocks[site_id],
      rules: Rules.on(rules, tool),
      cap: Rules.cap(rules, tool),
      here: here,
      context: context,
      parts: PageParts.all(Events.tool_page(), :panel, context),
      hub_groups: Facts.groups_of(tool.name, site_id)
    )
    |> assign_there()
  end

  # Who said that an outside tool only reads, as this reader may see them: one query, only then.
  defp confirmed_by(%{claim: %{by_id: id}}, user) when is_binary(id),
    do: [id] |> People.by_id(user) |> Map.get(id)

  defp confirmed_by(_tool, _user), do: nil

  # The pattern of the first block rule of each site the person reads that refuses every call of
  # `tool`, by the site's id: none for a tool no extension declares, or when the person may not read
  # the blocklist. One query.
  defp blocks(%Tools{missing?: true}, _user), do: %{}

  defp blocks(tool, user) do
    step = %{"type" => "cms.tool_call", "settings" => %{"tool" => tool.name}}
    action = if Scope.master?(user), do: :master_list, else: :list

    BlockRule
    |> Ash.Query.for_read(action, %{}, actor: user, tenant: user.site_id)
    |> Ash.Query.select([:site_id, :pattern])
    |> Ash.read()
    |> case do
      {:ok, rules} ->
        rules
        |> Enum.filter(&BlockRule.blocks_step?(&1.pattern, step))
        |> Enum.reduce(%{}, &Map.put_new(&2, &1.site_id, &1.pattern))

      {:error, _refused} ->
        %{}
    end
  end

  # What a step does with the tool on each site whose workflows the page lists. No query.
  defp assign_there(socket) do
    %{tool: tool, used: used, blocks: blocks, current_user: user} = socket.assigns

    there =
      for site_id <- used.workflows |> Enum.map(& &1.site_id) |> Enum.uniq(),
          into: %{},
          do: {site_id, there(tool, site_id, blocks, user)}

    assign(socket, :there, there)
  end

  defp there(_tool, site_id, blocks, _user) when is_map_key(blocks, site_id), do: :blocked

  defp there(tool, site_id, _blocks, user) do
    case MapSet.member?(StandIns.tools_off(site_id), tool.name) do
      true -> :off
      false -> site_id |> Rules.of() |> Rules.here(tool, user) |> then(& &1.step.cap)
    end
  end

  defp reread(socket), do: read(socket, socket.assigns.tool.name)

  defp reread_needed(%{assigns: %{tool: tool, scope: scope}} = socket),
    do: assign(socket, :needed, ToolNeeds.read(tool.name, scope))

  ## How much it is used

  # A tab's patch keeps what was read for the same tool.
  defp start_use(%{assigns: %{tool: %{name: name}, use_of: name}} = socket), do: socket

  defp start_use(socket) do
    %{tool: %{name: name}, scope: scope, current_user: viewer} = socket.assigns

    socket
    |> assign(:use_of, name)
    |> PageRead.start(:use_read, fn -> read_use(name, scope, viewer) end)
  end

  defp read_use(name, scope, viewer) do
    with {:ok, numbers} <- Use.numbers(name, scope),
         {:ok, used} <- Use.used_by(name, scope),
         {:ok, agents} <- Use.agents(name, scope),
         {:ok, bots} <- Use.bots(name, scope, viewer),
         {:ok, calls} <- Use.calls(name, scope, viewer),
         {:ok, hub_calls} <- Use.hub_calls(name, scope, viewer) do
      %{
        name: name,
        use: numbers,
        used:
          Map.merge(used, %{
            agents: agents.agents,
            agents_count: agents.count,
            bots: bots.bots,
            bots_count: bots.count
          }),
        calls: Use.merged(calls, hub_calls)
      }
    end
  end

  defp used_words(used), do: %{workflows: used.count, agents: used.agents_count}

  defp off_text(site_id, used, needed) do
    Enum.join(
      [
        gettext(
          "No step, bot or agent can call it until it is turned on again. Used by {$who}.",
          who: used |> used_words() |> Parts.used_text()
        ),
        ToolNeeds.before(needed),
        gettext(
          "What is live stays live, and a new version whose step uses it is not published. Nothing is deleted."
        )
        | own_choices(site_id)
      ],
      " "
    )
  end

  # The choice for every site is the one of the sites that made none of their own.
  defp own_choices(nil), do: [gettext("A site with a choice of its own keeps it.")]
  defp own_choices(_site_id), do: []

  defp used_now(used),
    do: gettext("Used by {$who} now.", who: used |> used_words() |> Parts.used_text())

  # A call of this tool made or changed: read again in place, no skeleton.
  defp reread_use(socket) do
    %{tool: %{name: name}, scope: scope, current_user: viewer} = socket.assigns

    MishkaGervaz.Messages.start_async(socket, :use_read, fn ->
      read_use(name, scope, viewer)
    end)
  end

  @impl true
  def handle_async(:use_read, {:ok, %{name: name} = read}, %{assigns: %{use_of: name}} = socket) do
    new_socket =
      socket
      |> assign(use: read.use, used: read.used, fresh: fresh(socket.assigns, read.calls))
      |> assign(:calls, read.calls)
      |> assign_there()
      |> PageRead.ok(:use_read)

    {:noreply, new_socket}
  end

  def handle_async(:use_read, {:ok, %{name: _other}}, socket), do: {:noreply, socket}

  def handle_async(:use_read, {:ok, {:error, reason}}, socket),
    do: {:noreply, PageRead.failed(socket, :use_read, __MODULE__, reason)}

  def handle_async(:use_read, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :use_read, __MODULE__, reason)}

  # The calls that came while the page is open, each marked for a moment as its row is drawn. The
  # first read of a tool marks none; one call can bring more than one read, so a mark stays.
  defp fresh(%{use_read: %{ok?: true}, calls: before, fresh: fresh}, calls),
    do: for(%{id: id} <- calls, id in fresh or not Enum.any?(before, &(&1.id == id)), do: id)

  defp fresh(_first_read, _calls), do: []

  ## What the person presses

  @impl true
  def handle_event("try", _params, %{assigns: %{tool: %{risk: :read}}} = socket),
    do: {:noreply, push_navigate(socket, to: Routes.hub_path(try: socket.assigns.tool.name))}

  def handle_event("try", _params, socket),
    do: {:noreply, socket |> assign(:trying?, true) |> Windows.open(ToolTry.id())}

  def handle_event("change_policy", _params, %{assigns: %{tab: "policy"}} = socket),
    do: {:noreply, Toast.push(socket, :info, gettext("Pick one of the three cards below."))}

  def handle_event("change_policy", _params, socket),
    do: {:noreply, push_patch(socket, to: tab_path(socket.assigns, "policy"))}

  def handle_event("policy", %{"policy" => policy}, socket) when policy in ~w(alone ask never),
    do: {:noreply, ask_policy(socket, String.to_existing_atom(policy))}

  def handle_event("set_policy", %{"policy" => policy} = params, socket)
      when policy in ~w(alone ask never),
      do: {:noreply, set_policy(socket, String.to_existing_atom(policy), params["reason"], true)}

  def handle_event("follow_policy", _params, socket), do: {:noreply, ask_follow(socket)}

  def handle_event("do_follow_policy", params, socket),
    do: {:noreply, set_policy(socket, nil, params["reason"], true)}

  # What the person confirms is the tool as it stood when they were asked.
  def handle_event("confirm_reads", _params, %{assigns: %{tool: tool}} = socket),
    do: {:noreply, socket |> assign(:confirming, tool) |> ToolChanges.ask_reads(tool)}

  def handle_event("do_confirm_reads", params, %{assigns: %{confirming: %{} = tool}} = socket),
    do: {:noreply, reads(socket, tool, true, params["reason"])}

  def handle_event("withdraw_reads", _params, %{assigns: %{tool: tool}} = socket),
    do: {:noreply, reads(socket, tool, false, nil)}

  def handle_event("switch", _params, %{assigns: %{off?: true}} = socket) do
    %{tool: tool, site: site} = socket.assigns

    confirm = [
      title:
        gettext("Turn on \"{$name}\" on {$site}?", name: Tools.name_of(tool.name), site: site),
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
    %{tool: tool, used: used, needed: needed, site: site, site_id: site_id} = socket.assigns

    confirm = [
      title:
        gettext("Turn off \"{$name}\" on {$site}?", name: Tools.name_of(tool.name), site: site),
      body: off_text(site_id, used, needed),
      tone: :danger,
      confirm_label: gettext("Turn it off"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("It sent mail it should not have"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, tool, "do_off")}
  end

  def handle_event("do_off", params, socket),
    do: {:noreply, switch(socket, false, params["reason"], true)}

  def handle_event("filter", %{"filter" => filter}, socket) when filter in @filters,
    do: {:noreply, assign(socket, :filter, filter)}

  def handle_event("call", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.calls, &(&1.id == id)) do
      nil -> {:noreply, socket}
      call -> {:noreply, socket |> assign(:call, call) |> Windows.open(@drawer, :drawer)}
    end
  end

  def handle_event("read_retry", %{"key" => "use"}, socket),
    do: {:noreply, socket |> assign(:use_of, nil) |> start_use()}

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

  defp ask_policy(%{assigns: %{cap: cap}} = socket, policy) when not is_nil(cap) do
    case Rules.looser?(policy, cap) do
      true -> Toast.push(socket, :warn, held_text(cap, socket.assigns.site_name), ms: 6000)
      false -> ask_open(socket, policy)
    end
  end

  defp ask_policy(socket, policy), do: ask_open(socket, policy)

  defp ask_open(socket, policy) do
    %{tool: tool, policy: before, used: used, needed: needed, site: site} = socket.assigns

    lead =
      if Helpers.rank(policy) < Helpers.rank(before),
        do:
          gettext("This gives every step and bot that uses it more freedom, on {$site}.",
            site: site
          ),
        else: gettext("This is stricter. Steps and bots that use it follow at once.")

    confirm = [
      title:
        gettext(~s(Set "{$name}" to "{$policy}"?),
          name: Tools.name_of(tool.name),
          policy: Tools.default_label(policy)
        ),
      body:
        Enum.join(
          [
            lead,
            Page.policy_text(policy),
            used_now(used)
            | if(policy == :never and needed.live > 0, do: [ToolNeeds.before(needed)], else: [])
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

    socket
    |> assign(:choosing, tool)
    |> Ask.ask(confirm, tool, "set_policy", %{"policy" => Atom.to_string(policy)})
  end

  # Takes the site's own choice back.
  defp ask_follow(socket) do
    %{tool: tool, policy: before, site_id: site_id, used: used} = socket.assigns
    follows = StandIns.followed_policy(site_id, tool)

    confirm = [
      title: gettext(~s(Take the choice for "{$name}" back?), name: Tools.name_of(tool.name)),
      body:
        Enum.join(
          [
            follows_text(site_id, follows),
            Page.policy_text(follows),
            used_now(used)
          ],
          " "
        ),
      tone: :info,
      confirm_label: gettext("Take it back"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The rules already ask where it matters"),
        required: ToolChanges.looser?(follows, before)
      ]
    ]

    socket |> assign(:choosing, tool) |> Ask.ask(confirm, tool, "do_follow_policy")
  end

  defp set_policy(socket, policy, reason, undo?) do
    %{current_user: user, site_id: site_id, tool: tool, site: site, policy: from} = socket.assigns
    before = StandIns.own_tool_policy(site_id, tool)

    case ToolChanges.policy(user, site_id, seen(socket), from, policy, reason) do
      :ok ->
        read = reread(socket)

        text =
          policy
          |> set_text(tool, Tools.default_label(read.assigns.policy), site)
          |> and_go_on(socket, read)

        opts = if undo?, do: [undo: {:tool_policy, before}], else: []
        Toast.push(read, :ok, text, opts)

      {:error, :why} when is_nil(policy) ->
        ask_follow(socket)

      {:error, reason} when reason in [:locked, :why] ->
        ask_policy(socket, policy)

      {:error, _refused} ->
        refused(socket)
    end
  end

  # What the person lets run alone is the tool as it stood when they were asked, and an Undo puts that
  # one back.
  defp seen(%{assigns: %{choosing: %{name: name} = choosing, tool: %{name: name}}}), do: choosing
  defp seen(%{assigns: %{tool: tool}}), do: tool

  defp set_text(nil, tool, label, site),
    do:
      gettext(~s("{$name}" has no choice of its own on {$site} now: "{$policy}".),
        name: Tools.name_of(tool.name),
        policy: label,
        site: site
      )

  defp set_text(_policy, tool, label, site),
    do:
      gettext(~s("{$name}" is set to "{$policy}" on {$site}.),
        name: Tools.name_of(tool.name),
        policy: label,
        site: site
      )

  defp switch(socket, on?, reason, undo?) do
    %{current_user: user, site_id: site_id, tool: tool, site: site} = socket.assigns
    before = StandIns.own_tool_off(site_id, tool.name)

    case ToolChanges.switch(user, site_id, tool, on?, reason) do
      :ok ->
        read = reread(socket)

        {tone, text} =
          if read.assigns.off?,
            do:
              {:warn,
               gettext("\"{$name}\" is off on {$site}.",
                 name: Tools.name_of(tool.name),
                 site: site
               )},
            else:
              {:ok,
               and_go_on(
                 gettext("\"{$name}\" is on again.", name: Tools.name_of(tool.name)),
                 socket,
                 read
               )}

        opts = if undo?, do: [undo: {:tool_on, own_on(before)}], else: []

        read
        |> Undo.forget(&match?({:tool_on, _on?}, &1))
        |> Toast.push(tone, text, opts)

      {:error, _refused} ->
        refused(socket)
    end
  end

  # What waited goes on once the tool runs again, whatever held it: a rule may hold it still.
  defp and_go_on(text, %{assigns: %{said: [_why | _more], needed: needed}}, %{
         assigns: %{said: []}
       }),
       do: [text, ToolNeeds.on_again(needed)] |> Enum.reject(&is_nil/1) |> Enum.join(" ")

  defp and_go_on(text, _before, _read), do: text

  defp reads(socket, tool, only_reads?, reason) do
    %{current_user: user, site_id: site_id} = socket.assigns

    case ToolChanges.reads(user, site_id, tool, only_reads?, reason) do
      :ok ->
        read = socket |> assign(:confirming, nil) |> reread()
        {tone, text} = ToolChanges.reads_text(read.assigns.tool)
        Toast.push(read, tone, text)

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
  def handle_info({:site_picked, site_id}, %{assigns: %{sites?: true}} = socket) do
    path = Routes.tool_on_path(socket.assigns.tool.name, socket.assigns.params["tab"], site_id)
    {:noreply, push_navigate(socket, to: path)}
  end

  def handle_info({:site_picked, site_id}, socket) when is_binary(site_id) or is_nil(site_id),
    do: {:noreply, socket}

  def handle_info({:site_picked, ToolSiteForm, site_id}, socket) do
    path = Routes.tool_path(socket.assigns.tool.name, socket.assigns.params["tab"], site_id)
    {:noreply, push_navigate(socket, to: path)}
  end

  def handle_info({:form_saved, :create, %ToolArgs{} = form}, socket) do
    :ok = ToolTry.called(form)
    {:noreply, socket}
  end

  def handle_info({:form_failed, "tool-try-args" = form_id, _failure}, socket),
    do: {:noreply, MishkaAutomationWeb.Helpers.to_refused(socket, form_id)}

  def handle_info(%Phoenix.Socket.Broadcast{payload: %{data: %Wait{id: id}}}, socket) do
    :ok = Tried.changed(ToolTry.component(), id)
    {:noreply, socket}
  end

  # A start began or stopped waiting for the tool, or a run at a step while it does not run.
  def handle_info(%Phoenix.Socket.Broadcast{payload: %{data: %Run{} = run}}, socket) do
    case ToolNeeds.waits?(run, socket.assigns.tool.name) or
           (socket.assigns.said != [] and run.state == :waiting) do
      true -> {:noreply, LivePage.soon(socket, &reread_needed/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info({:toast_undo, {:tool_policy, policy}}, socket),
    do: {:noreply, set_policy(socket, policy, ToolChanges.undo_reason(), false)}

  def handle_info({:toast_undo, {:tool_on, on?}}, socket),
    do: {:noreply, switch(socket, on?, ToolChanges.undo_reason(), false)}

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &reread/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: BlockRule}},
        socket
      ),
      do: {:noreply, LivePage.soon(socket, &reread/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %{data: %HubServer{id: id}}},
        %{assigns: %{tool: %{server_id: id}}} = socket
      ),
      do: {:noreply, LivePage.soon(socket, &reread/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %{data: %{tool: name}}},
        %{assigns: %{tool: %{name: name}}} = socket
      ),
      do: {:noreply, LivePage.soon(socket, &reread_use/1)}

  def handle_info(message, socket) when is_rules_message(message),
    do: Helpers.rules_heard(socket, message, &reread/1)

  def handle_info(_message, socket), do: {:noreply, socket}

  defp held_text(cap, site_name),
    do:
      gettext(
        ~s(A rule holds this tool at "{$cap}": {$source}. Its rule decides, so a looser choice here would change nothing.),
        cap: Agent.cap_text(cap.cap),
        source: Agent.source_text(cap.source, site_name)
      )

  defp tab_path(assigns, key),
    do: RecordPage.tab_path(Routes.tool_path(assigns.tool.name), assigns.params, key)

  ## The page

  @impl true
  def render(%{which_site?: true} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="tool-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={Tools.name_of(@tool.name)}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={trail()}
      >
        <:sub>{gettext("Several sites have an outside server with this tool.")}</:sub>
      </RecordPage.head>

      <section
        class="rounded-2xl border border-[#ecebe6] bg-white px-[18px] py-4"
        data-testid="tool-which-site"
      >
        <h2 class={["m-0 text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Which site's tool?")}
        </h2>
        <p class="m-0 mt-[3px] mb-3 text-[12.5px] font-medium text-[#5c5a54]">
          {gettext("Each site's server has its own rule, calls and tools. Pick one to open it.")}
        </p>
        <div class="max-w-[420px]">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id="tool-site-form"
            resource={ToolSiteForm}
            current_user={@current_user}
            submit={:external}
            defaults={%{prefix: Servers.prefix(@tool.name)}}
          />
        </div>
      </section>
    </div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, tabs: tabs(assigns), state: state(assigns))

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="tool-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={Tools.name_of(@tool.name)}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={trail()}
      >
        <:pill>
          <.link
            :if={@blocked}
            navigate={blocked_path()}
            title={gettext("Never allowed: {$rule}", rule: PlainWords.rule(@blocked))}
            class="no-underline"
            data-testid="tool-blocked"
          >
            <Frame.pill tone={:bad} label={gettext("Blocked by a rule")} big />
          </.link>
          <Frame.pill
            :if={!@blocked}
            tone={elem(@state, 0)}
            label={elem(@state, 1)}
            big
            testid="tool-state"
          />
          <Components.chip :if={!@tool.missing?} testid="tool-risk">
            {Tools.risk_name(@tool.risk)}
          </Components.chip>
          <Components.chip :if={@tool.locked?} testid="tool-locked">
            {gettext("locked")}
          </Components.chip>
        </:pill>
        <:sub>
          <span
            class={["mr-1 text-[11.5px] text-[#8a8880]", Components.mono_font()]}
            data-testid="tool-name"
          >
            {@tool.name}
          </span>
          {@tool.summary}
          <span :if={@tool.source}>· {gettext("from {$source}", source: @tool.source)}</span>
          <Components.site_label :if={@whose} name={@whose} testid="tool-site" />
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
      <div :if={@sites?} class="flex items-center gap-2.5" data-testid="tool-site-filter">
        <span class="text-[12.5px] font-bold text-[#3a382f]">{gettext("Site")}</span>
        <.live_component
          module={SitePick}
          id="tool-site"
          current_user={%{@current_user | site_id: nil}}
          chosen={@site_id || AdminSite.all()}
          told={true}
          testid="tool-site-pick"
        />
      </div>

      <.band
        :if={@off? or @tool.missing? or @tool.down != nil}
        tool={@tool}
        site={@site}
        off?={@off?}
        said={@said}
        site_id={@site_id}
      />
      <ToolNeeds.waits needed={@needed} said={@said} site_id={@site_id} story?={!@off?} />
      <.changed_alone :if={ToolChanges.alone_changed?(@tool)} changed={@tool.claim.alone_changed} />

      <Components.read_state
        read={@use_read}
        key="use"
        title={gettext("How much this tool is used could not be read")}
        testid="tool-use-read"
        rows={2}
      >
        <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="tool-stats">
          <Frame.stat
            compact
            testid="tool-stat-used"
            label={gettext("Used by")}
            value={(@scope && used_value(@used)) || "—"}
            note={(@scope && used_note(@used)) || "—"}
          />
          <Frame.stat
            compact
            testid="tool-stat-calls"
            label={gettext("Calls today")}
            value={(@scope && Localized.number(@use.calls)) || "—"}
            note={(@scope && calls_note(@off?, @here.agent.cap, @use)) || "—"}
          />
          <Frame.stat
            compact
            testid="tool-stat-asked"
            label={gettext("Asked a person")}
            value={(@scope && @use.asked) || "—"}
            note={
              if @here.agent.cap == :ask,
                do: gettext("before the call went out"),
                else: gettext("today, by a level or a check")
            }
          />
          <Frame.stat
            compact
            testid="tool-stat-refused"
            label={gettext("Refused")}
            value={(@scope && @use.refused) || "—"}
            note={
              if @here.agent.cap == :never,
                do: gettext("every call, by its rule here"),
                else: gettext("today: blocked, turned down or failed")
            }
          />
        </div>
      </Components.read_state>

      <RecordPage.tabs tabs={@tabs} tab={@tab} />

      <.overview
        :if={@tab == "overview"}
        tool={@tool}
        use={@use}
        used={@used}
        off?={@off?}
        site_id={@site_id}
        counted?={@scope != nil}
        read={@use_read}
        hub_groups={@hub_groups}
        parts={@parts}
        context={@context}
      />
      <Components.read_state
        :if={@tab in ["calls", "used"]}
        read={@use_read}
        key="use"
        title={gettext("The calls of this tool could not be read")}
        testid="tool-list-read"
      >
        <.calls
          :if={@tab == "calls"}
          calls={@calls}
          fresh={@fresh}
          filter={@filter}
          use={@use}
          every_site?={@site_id == nil}
        />
        <.used :if={@tab == "used"} used={@used} there={@there} every_site?={@site_id == nil} />
      </Components.read_state>
      <.policy
        :if={@tab == "policy"}
        tool={@tool}
        policy={@policy}
        follows={@own_policy && StandIns.followed_policy(@site_id, @tool)}
        site_id={@site_id}
        confirmed_by={@confirmed_by}
        site={@site}
        site_name={@site_name}
        cap={@cap}
        rules={@rules}
        here={@here}
        off?={@off?}
      />

      <.live_component
        :if={@trying? and @tool}
        module={ToolTry}
        id="tool-try"
        tool={@tool}
        actor={@current_user}
        site_id={@site_id}
        open?={Windows.open?(assigns, ToolTry.id())}
      />

      <Windows.drawer
        id="tool-call-drawer"
        title={(@call && caller_name(@call)) || gettext("Call")}
        sub={
          @call &&
            gettext("{$name} · {$when}", name: Tools.name_of(@tool.name), when: clock(@call.at))
        }
        icon="beaker"
        tone={@call && call_tone(@call.result)}
        ui={UIAdapter}
      >
        <div :if={@call} class="flex flex-col gap-[18px]" data-testid="tool-call">
          <Components.drawer_section title={gettext("The call")}>
            <Components.drawer_rows rows={[
              {gettext("Workflow"), caller_name(@call)},
              {gettext("Run"), run_text(@call)},
              {gettext("Acts as"), acts_as(@call.acts_as)},
              {gettext("Result"), result_text(@call.result)},
              {gettext("Asked a person"), (@call.asked? && gettext("Yes")) || gettext("No")},
              {gettext("Took"), took(@call)}
            ]} />
            <.link
              :if={@call.run_id}
              navigate={Routes.run_path(@call.run_id)}
              class="mt-2 inline-block text-xs font-bold text-[#4f4bcc] no-underline"
              data-testid="tool-call-run"
            >
              {gettext("Open the run")}
            </.link>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("What was sent")}>
            <pre
              class={[
                "m-0 whitespace-pre-wrap [overflow-wrap:anywhere] rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-[11.5px]",
                Components.mono_font()
              ]}
              data-testid="tool-call-sent"
            >{@call.sent}</pre>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("What came back")}>
            <pre
              class={[
                "m-0 whitespace-pre-wrap [overflow-wrap:anywhere] rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-[11.5px]",
                Components.mono_font()
              ]}
              data-testid="tool-call-back"
            >{@call.back}</pre>
          </Components.drawer_section>
        </div>
      </Windows.drawer>

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # The tile holds one count on one line: with workflows and agents both, the agents are in its note.
  defp used_value(%{count: count} = used) when count > 0 or used.agents_count == 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  defp used_value(used), do: used |> used_words() |> Parts.used_text()

  defp used_note(%{agents_count: 0}), do: gettext("whose steps call it")

  defp used_note(%{count: 0}),
    do: gettext("that called it through the MCP hub in {$days} days", days: Use.agent_days())

  defp used_note(%{agents_count: agents}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{and 1 agent in {$days} days}}\n* {{and {$count} agents in {$days} days}}",
        count: agents,
        days: Use.agent_days()
      )

  defp calls_note(true, _policy, _use), do: gettext("it is off: a call is refused")
  defp calls_note(false, :never, _use), do: gettext("it may never be called")
  defp calls_note(false, _policy, %{calls: 0}), do: gettext("nobody called it today")
  defp calls_note(false, _policy, %{usual_ms: nil}), do: gettext("none answered in 7 days")

  defp calls_note(false, _policy, use),
    do: gettext("usually answered in {$ms} ms", ms: use.usual_ms)

  defp run_text(%{via: :hub}), do: gettext("through the MCP hub")
  defp run_text(%{run_number: nil}), do: "—"
  defp run_text(%{run_number: number}), do: "##{number}"

  defp caller_name(%{workflow_name: name}) when is_binary(name), do: name
  defp caller_name(%{via: :hub}), do: gettext("Agent")
  defp caller_name(_call), do: "—"

  defp acts_as({:person, name}), do: name
  defp acts_as(nil), do: gettext("nobody: no person started its run")
  defp acts_as(kind), do: gettext("nobody: started by a {$kind}", kind: kind)

  defp took(%{ms: nil, result: :asked}), do: gettext("waiting for a person")
  defp took(%{ms: nil, result: :waits}), do: gettext("not sent yet")
  defp took(%{ms: nil}), do: gettext("running")
  defp took(%{ms: ms}), do: Localized.number(ms) <> " ms"

  defp blocked_path, do: Routes.trust_path(tab: "never")

  defp state(%{tool: %{missing?: true}}), do: {:mute, gettext("Not installed")}
  defp state(%{off?: true}), do: {:mute, gettext("Turned off")}
  defp state(%{tool: %{down: %{}}}), do: {:bad, gettext("Server unreachable")}
  defp state(%{here: %{agent: %{cap: cap}}}), do: mode(cap)

  defp trail,
    do: [
      %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
      %{label: gettext("Library"), navigate: Routes.library_path()},
      %{label: gettext("Tool")}
    ]

  # What happens with the tool, in the same words wherever the page says it.
  defp mode(:off), do: {:mute, gettext("Off")}
  defp mode(:alone), do: {:ok, Tools.default_label(:alone)}
  defp mode(:reports), do: {:ok, gettext("Runs alone, reports after")}
  defp mode(:ask), do: {:warn, Tools.default_label(:ask)}
  defp mode(:person), do: {:bad, Agent.cap_text(:person)}
  defp mode(:never), do: {:bad, Tools.default_label(:never)}

  defp tabs(assigns) do
    path = Routes.tool_path(assigns.tool.name)

    [
      {"overview", gettext("Overview"), nil},
      {"calls", gettext("Calls"), length(assigns.calls)},
      {"used", gettext("Used by"),
       assigns.scope && assigns.used.count + assigns.used.agents_count},
      {"policy", gettext("Policy"), nil}
    ]
    |> Enum.reject(fn {key, _label, _count} -> key == "policy" and assigns.tool.missing? end)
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
  attr(:off?, :boolean, required: true)
  attr(:said, :list, default: [], doc: "since when, who and why (`ToolNeeds.said/3`)")
  attr(:site_id, :string, default: nil)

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

  # Its outside server does not answer; what a person turned off is said first.
  defp band(%{tool: %{down: %{}}, off?: false} = assigns) do
    ~H"""
    <section
      role="alert"
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-3.5"
      data-testid="tool-down"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbe3e8] text-[#a23a52]">
        <Components.glyph name="warn" size={16} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Its server does not answer")}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {down_text(@tool.down)}
        </div>
      </div>
      <Components.action_button
        navigate={Routes.hub_server_path(@tool.server_id)}
        class="h-9"
        data-testid="tool-down-open"
      >
        {gettext("Open the server")}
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
          {gettext("Turned off on {$site}", site: @site)}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "No step, bot or agent can call it. What can't run without it waits, and its owner is told."
          )}
        </div>
        <div :if={@said != []} class="text-[#5c5a54]">
          <Story.story said={@said} site_id={@site_id} what?={false} />
        </div>
      </div>
      <Components.action_button phx-click="switch" class="h-9" data-testid="tool-band-on">
        {gettext("Turn it on")}
      </Components.action_button>
    </section>
    """
  end

  defp down_text(%{server: name, since: %DateTime{} = since}),
    do:
      gettext(
        "\"{$name}\" is unreachable since {$time}, so every call fails. The hub tries again by itself.",
        name: name,
        time: SiteClock.full(since)
      )

  defp down_text(%{server: name}),
    do:
      gettext(
        "\"{$name}\" is unreachable, so every call fails. The hub tries again by itself.",
        name: name
      )

  ## Overview

  @tool_step "cms.tool_call"
  @no_bars List.duplicate(0, 24)

  attr(:tool, :map, required: true)
  attr(:use, :map, required: true)
  attr(:used, :map, required: true)
  attr(:off?, :boolean, required: true)
  attr(:site_id, :string, default: nil, doc: "nil for a master on All sites")
  attr(:counted?, :boolean, default: true, doc: "whether its numbers were counted")
  attr(:read, Phoenix.LiveView.AsyncResult, required: true)
  attr(:hub_groups, :list, required: true)
  attr(:parts, :list, required: true)
  attr(:context, :map, required: true)

  defp overview(assigns) do
    assigns =
      assign(assigns,
        hub_where: hub_where(assigns.hub_groups, assigns.context, assigns.site_id),
        bots: assigns.used.bots_count,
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

      <div class="col-span-5 max-[980px]:col-span-1">
        <Components.read_state
          read={@read}
          key="use"
          title={gettext("The calls of the last 24 hours could not be read")}
          testid="tool-bars-read"
          rows={3}
        >
          <Frame.part
            title={gettext("Calls, last 24 hours")}
            sub={bars_text(@off?, @use, @counted?)}
            testid="tool-bars"
          >
            <div class="mt-3.5 flex h-16 items-end gap-[3px] border-b border-[#ecebe6]">
              <span
                :for={{count, hour} <- Enum.with_index(@use.bars)}
                class={[
                  "flex-[1_1_0] rounded-t-[2px]",
                  (hour == 23 && "bg-[#6d69e6]") || "bg-[#c9c7f2]"
                ]}
                style={"height: #{round(count / @peak * 58)}px"}
                title={
                  gettext(
                    ".input {$count :number}\n.match $count\none {{1 call}}\n* {{{$count} calls}}",
                    count: count
                  )
                }
                data-testid="tool-bar"
                data-count={count}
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
        </Components.read_state>
      </div>

      <Frame.part
        title={gettext("One thing, used three ways")}
        sub={
          gettext(
            "The same declaration gives a step for the builder, a tool for an AI step or a bot, and an MCP tool for outside agents."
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
          read={@read}
          where={
            gettext("As a \"Use a CMS tool\" step, in {$workflows}",
              workflows:
                gettext(
                  ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
                  count: @used.tool_steps
                )
            )
          }
          link={gettext("Open the step type")}
          navigate={Routes.step_type_path(@tool_step)}
        />
        <.way
          name={gettext("A tool of an AI step or a bot")}
          read={@read}
          where={
            gettext("{$steps} and {$bots} may call it",
              steps:
                gettext(
                  ".input {$count :number}\n.match $count\none {{1 AI step}}\n* {{{$count} AI steps}}",
                  count: @used.ai_steps
                ),
              bots:
                gettext(".input {$count :number}\n.match $count\none {{1 bot}}\n* {{{$count} bots}}",
                  count: @bots
                )
            )
          }
          link={gettext("Open the Library")}
          navigate={Routes.library_path()}
        />
        <.way
          name={gettext("An MCP tool on the hub")}
          where={@hub_where}
          mono
          link={gettext("Open the hub")}
          navigate={Routes.hub_path([])}
        />
      </Frame.part>

      <div
        :for={part <- @parts}
        class="col-span-12 min-w-0 max-[980px]:col-span-1"
        data-testid={"tool-part-" <> part.key}
      >
        <PageParts.part
          part={part}
          id={"tool-part-" <> String.replace(part.key, ".", "-")}
          record={@tool}
          context={@context}
        />
      </div>
    </div>
    """
  end

  defp hub_where([], _context, _site_id),
    do: gettext("On no group of the hub: no extension declares it")

  defp hub_where(_groups, %{closed?: true}, _site_id),
    do: gettext("At no address here: it is off or Never, so no agent finds it")

  defp hub_where(groups, context, nil),
    do: gettext("Master site: {$addresses}", addresses: hub_where(groups, context, :one_site))

  defp hub_where(groups, %{origin: origin}, _site_id),
    do: Enum.map_join(groups, " · ", &Facts.address(origin, &1.path))

  defp bars_text(_off?, _use, false), do: gettext("Its calls could not be counted.")

  defp bars_text(true, %{bars: @no_bars}, _counted?),
    do: gettext("It is off, so nothing calls it.")

  defp bars_text(false, %{bars: @no_bars}, _counted?),
    do: gettext("Nobody called it in the last day.")

  defp bars_text(_off?, _use, _counted?),
    do: gettext("Each bar is one hour. The last one is this hour.")

  attr(:name, :string, required: true)
  attr(:where, :string, required: true)
  attr(:link, :string, required: true)
  attr(:navigate, :string, default: nil)
  attr(:click, :string, default: nil)
  attr(:mono, :boolean, default: false)
  attr(:read, :any, default: nil, doc: "the read of its numbers, for a way that has some")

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
      <span :if={@read && @read.loading} class="mk-skel block h-3.5 w-3/5 rounded" aria-hidden="true"></span>
      <span
        :if={!(@read && @read.loading)}
        class={[
          "min-w-0 truncate text-xs font-medium text-[#5c5a54]",
          @mono && Components.mono_font()
        ]}
      >
        {if is_nil(@read) or @read.ok?, do: @where, else: "—"}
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
      {gettext("Needs"), tool |> Tools.asked_for() |> needs()},
      {gettext("Takes"), takes(Tools.inputs(tool))},
      {gettext("Gives"), tool.gives || gettext("an answer")},
      {gettext("Can be undone"), undo(tool.undo)},
      {gettext("Comes from"), tool.source},
      {gettext("Its action"), action(tool)},
      {gettext("Its receipt checks"), checks(tool.checks)}
    ]
  end

  defp undo(nil), do: gettext("No")
  defp undo(name), do: Tools.name_of(name)

  defp needs_text([]), do: gettext("Signed in")
  defp needs_text(permissions), do: Tools.needs_words(permissions)

  defp needs([]), do: gettext("Signed in")

  # Any one of them is enough, so each stands on a line of its own.
  defp needs(permissions) do
    assigns = %{areas: Tools.needs_named(permissions)}

    ~H"""
    <span :if={match?([_one, _more | _], @areas)} class="block font-medium text-[#6f6d68]">
      {gettext("Any one of these")}
    </span>
    <span :for={{name, keys} <- @areas} class="mt-1 block first:mt-0" data-testid="tool-need">
      {name}<PeopleParts.permission_chip :for={key <- keys} key={key} />
    </span>
    """
  end

  defp takes([]), do: gettext("nothing")

  defp takes(inputs) do
    assigns = %{inputs: inputs}

    ~H"""
    <span :for={input <- @inputs} class="mt-1 block first:mt-0" data-testid="tool-input">
      {Tools.input_words(input.name)}<span
        :if={input.needed?}
        class="font-medium text-[#6f6d68]"
      >{" · "}{gettext("needed")}</span><PeopleParts.permission_chip key={input.name} />
    </span>
    """
  end

  defp action(%{resource: nil}), do: "—"
  defp action(%{resource: resource, action: action}), do: "#{inspect(resource)}.#{action}"

  defp checks([]), do: gettext("none")
  defp checks(names), do: Enum.map_join(names, ", ", &String.replace(&1, "_", " "))

  ## Calls

  @call_cols "grid-cols-[92px_minmax(0,1.2fr)_minmax(0,1.2fr)_150px_80px]"
  @used_cols "grid-cols-[minmax(0,1.2fr)_minmax(0,1.2fr)_100px_110px_150px]"
  @bot_cols "grid-cols-[minmax(0,1.6fr)_150px]"
  @agent_cols "grid-cols-[minmax(0,1.6fr)_minmax(0,1fr)_110px_150px]"

  # "Asked a person" is every call a person was asked about, however it ended, as the drawer and the
  # tile say it.
  defp under?(_call, "all"), do: true
  defp under?(call, "asked"), do: call.asked?
  defp under?(call, result), do: Atom.to_string(call.result) == result

  attr(:calls, :list, required: true)
  attr(:fresh, :list, default: [], doc: "the ids of the calls that came while the page is open")
  attr(:filter, :string, required: true)
  attr(:use, :map, required: true)

  attr(:every_site?, :boolean,
    required: true,
    doc: "a master on All sites: each call names its site"
  )

  defp calls(assigns) do
    shown =
      Enum.filter(
        assigns.calls,
        &under?(&1, assigns.filter)
      )

    count = fn filter -> Enum.count(assigns.calls, &under?(&1, filter)) end

    assigns =
      assign(assigns,
        shown: shown,
        cols: @call_cols,
        options: [
          %{value: "all", label: gettext("All"), count: length(assigns.calls)},
          %{value: "answered", label: gettext("Answered"), count: count.("answered")},
          %{value: "asked", label: gettext("Asked a person"), count: count.("asked")},
          %{value: "waits", label: gettext("Waiting"), count: count.("waits")},
          %{value: "refused", label: gettext("Refused"), count: count.("refused")}
        ]
      )

    ~H"""
    <Frame.part
      title={gettext("Calls, as they pass")}
      sub={gettext("Press a call to see what was sent and what came back.")}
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
      <div class="overflow-x-auto">
        <div class={["min-w-[620px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
            <span>{gettext("Time")}</span>
            <span>{gettext("Workflow")}</span>
            <span>{gettext("Acts as")}</span>
            <span>{gettext("Result")}</span>
            <span class="text-right">{gettext("Took")}</span>
          </Components.list_head>
          <button
            :for={call <- @shown}
            :key={call.id}
            id={"tool-call-line-" <> call.id}
            type="button"
            phx-click="call"
            phx-value-id={call.id}
            class={[
              "mk-row grid w-full cursor-pointer items-center gap-3 border-0 border-b border-[#f0efea] bg-transparent px-5 py-2.5 text-left",
              @cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white",
              call.id in @fresh && "mk-new"
            ]}
            data-fresh={to_string(call.id in @fresh)}
            data-testid="tool-call-line"
          >
            <span class={[
              "text-xs text-[#5c5a54]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Time")}</Components.card_label>
              <span data-testid="tool-call-at">{clock(call.at)}</span>
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Workflow")}</Components.card_label>
              <span class="block max-w-full truncate text-[12.5px] font-bold text-[#17161a]">
                {caller_name(call)}
                <span class="font-medium text-[#6f6d68]" data-testid="tool-call-via">
                  {run_text(call)}
                </span>
              </span>
              <.row_site :if={@every_site?} row={call} />
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Acts as")}</Components.card_label>
              <span class="block max-w-full truncate text-xs font-medium text-[#5c5a54]">
                {acts_as(call.acts_as)}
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
              {took(call)}
            </span>
          </button>
          <div :if={@shown == []} class="px-5 py-8 text-center" data-testid="tool-calls-empty">
            <div class="text-sm font-bold text-[#17161a]">
              {(@calls == [] && gettext("No call yet")) || gettext("No call of this kind")}
            </div>
            <div class="mt-1 text-xs font-medium text-[#6f6d68]">
              {(@calls == [] &&
                  gettext(
                    ~s(Nothing has called it yet. A "Use a CMS tool" step or an agent on the MCP hub calls it.)
                  )) ||
                gettext("None of its latest calls ended this way. Pick another filter.")}
            </div>
          </div>
        </div>
      </div>
      <p class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "Showing the latest {$n} calls; {$total} today. Secrets are hidden before a call is kept.",
          n: length(@calls),
          total: Localized.number(@use.calls)
        )}
      </p>
    </Frame.part>
    """
  end

  defp clock(at) do
    at = SiteClock.local(at)

    case DateTime.to_date(at) == SiteClock.page_today() do
      true -> Calendar.strftime(at, "%H:%M:%S")
      false -> Localized.datetime(at, :MMMdHms)
    end
  end

  defp call_tone(:answered), do: :ok
  defp call_tone(result) when result in [:asked, :waits], do: :warn
  defp call_tone(_refused), do: :bad

  defp result_text(:answered), do: gettext("Answered")
  defp result_text(:asked), do: gettext("Asked a person")
  defp result_text(:waits), do: gettext("Waits until it runs again")
  defp result_text(_refused), do: gettext("Refused")

  ## Used by

  attr(:used, :map, required: true)

  attr(:there, :map,
    required: true,
    doc: "by a site's id, what a workflow's step does with it there: a cap, `:off` or `:blocked`"
  )

  attr(:every_site?, :boolean,
    required: true,
    doc: "a master on All sites: each row names its site"
  )

  defp used(assigns) do
    assigns =
      assign(assigns,
        cols: @used_cols,
        agent_cols: @agent_cols,
        users: assigns.used.workflows,
        agents: assigns.used.agents,
        bots: assigns.used.bots,
        bots_count: assigns.used.bots_count,
        bot_cols: @bot_cols
      )

    ~H"""
    <Frame.part
      title={gettext("Where it is used")}
      sub={
        gettext(
          "The workflows whose steps call it or give it to an AI agent, the busiest today first, then the agents that called it through the MCP hub in the last 30 days, the busiest first, and the bots that may call it, by name."
        )
      }
      flush
      flush_top={16}
      testid="tool-used"
    >
      <div :if={@users != [] or (@agents == [] and @bots_count == 0)} class="overflow-x-auto">
        <div class={["min-w-[620px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
            <span>{gettext("Steps")}</span>
            <span>{gettext("Workflow")}</span>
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
              <Components.card_label>{gettext("Steps")}</Components.card_label>
              <span class="block max-w-full truncate text-[12.5px] font-bold text-[#17161a]">
                {Enum.join(user.steps, ", ")}
              </span>
            </span>
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Workflow")}</Components.card_label>
              <.link
                navigate={Routes.workflow_path(user.id)}
                class="block max-w-full truncate text-xs font-semibold text-[#4f4bcc] no-underline"
                data-testid="tool-used-workflow"
              >
                {user.name}
              </.link>
              <.row_site :if={@every_site?} row={user} />
            </span>
            <span class={["text-xs font-medium text-[#5c5a54]", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Kind")}</Components.card_label>
              {gettext("Workflow step")}
            </span>
            <span class={[
              "text-right text-xs text-[#17161a]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Calls today")}</Components.card_label>
              {Localized.number(user.calls)}
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("There it")}</Components.card_label>
              <.link
                :if={@there[user.site_id] == :blocked}
                navigate={blocked_path()}
                class="no-underline"
                data-testid="tool-used-blocked"
              >
                <Frame.pill tone={:bad} label={gettext("Blocked by a rule")} />
              </.link>
              <Frame.pill
                :if={@there[user.site_id] not in [nil, :blocked]}
                tone={elem(mode(@there[user.site_id]), 0)}
                label={elem(mode(@there[user.site_id]), 1)}
              />
            </span>
          </div>
          <div
            :if={@users == [] and @agents == [] and @bots_count == 0}
            class="px-5 py-8 text-center"
            data-testid="tool-used-empty"
          >
            <div class="text-sm font-bold text-[#17161a]">{gettext("Nothing uses it yet")}</div>
            <div class="mt-1 text-xs font-medium text-[#6f6d68]">
              {unused_text(@every_site?)}
            </div>
          </div>
        </div>
      </div>
      <p :if={@users != []} class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("Showing {$n} of {$count} workflows.", n: length(@users), count: @used.count)}
      </p>
      <div :if={@agents != []} class="overflow-x-auto" data-testid="tool-used-agents">
        <div class={["min-w-[560px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <Components.list_head cols={@agent_cols} class={Components.card_mode(:head)}>
            <span>{gettext("Agent")}</span>
            <span>{gettext("Kind")}</span>
            <span class="text-right">{gettext("Calls, 30 days")}</span>
            <span>{gettext("Last call")}</span>
          </Components.list_head>
          <div
            :for={agent <- @agents}
            class={[
              "grid items-center gap-3 border-b border-[#f0efea] px-5 py-2.5",
              @agent_cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="tool-used-agent"
          >
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Agent")}</Components.card_label>
              <.link
                navigate={Routes.hub_client_path(agent.id)}
                class="block max-w-full truncate text-xs font-semibold text-[#4f4bcc] no-underline"
                data-testid="tool-used-agent-name"
              >
                {agent.name}
              </.link>
              <.row_site :if={@every_site?} row={agent} />
            </span>
            <span class={["text-xs font-medium text-[#5c5a54]", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Kind")}</Components.card_label>
              {agent_kind(agent.kind)}
            </span>
            <span class={[
              "text-right text-xs text-[#17161a]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Calls, 30 days")}</Components.card_label>
              {Localized.number(agent.calls)}
            </span>
            <span class={["text-xs font-medium text-[#5c5a54]", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Last call")}</Components.card_label>
              {WorkflowParts.ago(agent.last_at)}
            </span>
          </div>
        </div>
      </div>
      <p :if={@agents != []} class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("Showing {$n} of {$count} agents.", n: length(@agents), count: @used.agents_count)}
      </p>
      <div :if={@bots != []} class="overflow-x-auto" data-testid="tool-used-bots">
        <div class={["min-w-[560px] max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
          <Components.list_head cols={@bot_cols} class={Components.card_mode(:head)}>
            <span>{gettext("Bot")}</span>
            <span>{gettext("Now")}</span>
          </Components.list_head>
          <div
            :for={bot <- @bots}
            class={[
              "grid items-center gap-3 border-b border-[#f0efea] px-5 py-2.5",
              @bot_cols,
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="tool-used-bot"
          >
            <span class={["min-w-0", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Bot")}</Components.card_label>
              <.link
                navigate={Routes.bot_path(bot.id)}
                class="block max-w-full truncate text-xs font-semibold text-[#4f4bcc] no-underline"
              >
                {bot.name}
              </.link>
              <.row_site :if={@every_site?} row={bot} />
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("Now")}</Components.card_label>
              <Components.pill entry={BotWords.state(bot.state)} />
            </span>
          </div>
        </div>
      </div>
      <p
        :if={@bots_count > 0}
        class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]"
        data-testid="tool-used-bots-count"
      >
        {bots_count_text(length(@bots), @bots_count)}
      </p>
    </Frame.part>
    """
  end

  defp unused_text(true),
    do:
      gettext(
        ~s(No workflow on any site calls this tool, no bot may, and no agent called it through the MCP hub in 30 days. Add a "Use a CMS tool" step to one in the builder.)
      )

  defp unused_text(false),
    do:
      gettext(
        ~s(No workflow on this site calls this tool, no bot may, and no agent called it through the MCP hub in 30 days. Add a "Use a CMS tool" step to one in the builder.)
      )

  attr(:row, :map, required: true, doc: "a row of `MishkaAutomation.Tools.Use`")

  defp row_site(assigns) do
    ~H"""
    <Components.site_label
      :if={@row.site}
      name={@row.site.name}
      class="max-w-full"
      testid="tool-row-site"
    />
    """
  end

  # Who may not read bots is told how many, not which.
  defp bots_count_text(0, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 bot may call it.}}\n* {{{$count} bots may call it.}}",
        count: count
      )

  defp bots_count_text(n, count),
    do: gettext("Showing {$n} of {$count} bots.", n: n, count: count)

  defp agent_kind(:agent), do: gettext("Agent sign-in")
  defp agent_kind(_key), do: gettext("Access key")

  ## Policy

  attr(:tool, :map, required: true)
  attr(:policy, :atom, required: true)
  attr(:site, :string, required: true)

  attr(:site_name, :string,
    default: nil,
    doc: "the picked site's name for a master, so its rules read under it; nil for a site admin"
  )

  attr(:follows, :atom,
    default: nil,
    doc: "what it may do once the choice made here is taken back; nil when none was made here"
  )

  attr(:site_id, :string, default: nil)
  attr(:confirmed_by, :any, default: nil, doc: "who confirmed that an outside tool only reads")
  attr(:cap, :any, default: nil, doc: "the rule that caps the tool for every caller, or nil")

  attr(:rules, :list,
    default: [],
    doc: "every rule of the site's set on the tool, strictest first"
  )

  attr(:here, :map, required: true, doc: "what really happens with it here, `Rules.here/3`")
  attr(:off?, :boolean, required: true)

  defp policy(assigns) do
    held? = Rules.looser?(assigns.policy, assigns.cap)

    assigns =
      assign(assigns,
        levels: levels(assigns.here, assigns.off?),
        held?: held?,
        in_force: if(held?, do: assigns.cap.cap, else: assigns.policy)
      )

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4 max-[980px]:grid-cols-1" data-testid="tool-policy">
      <Frame.part
        title={gettext("What it may do by default on {$site}", site: @site)}
        sub={
          if @tool.locked?,
            do:
              gettext(
                "This tool deletes, so it is locked: it stays with a person at every level, on every site."
              ),
            else: choice_text(@tool)
        }
        flush
        flush_top={16}
        class="col-span-12 max-[980px]:col-span-1"
      >
        <p
          :if={@held?}
          class="m-0 flex flex-wrap items-center gap-2 px-5 pb-3 text-[12px] font-medium text-[#3a382f]"
          data-testid="tool-policy-in-force"
        >
          <b>{gettext("In force now")}</b>
          <Frame.pill tone={cap_tone(@cap.cap)} label={Agent.cap_text(@cap.cap)} />
          <span>
            {gettext(
              ~s(by a rule: {$source}. Without that rule it would be "{$policy}".),
              source: Agent.source_text(@cap.source, @site_name),
              policy: Tools.default_label(@policy)
            )}
          </span>
        </p>
        <div class="grid grid-cols-3 gap-[9px] px-5 pb-4 max-[640px]:grid-cols-1">
          <button
            :for={choice <- [:alone, :ask, :never]}
            type="button"
            phx-click="policy"
            phx-value-policy={choice}
            disabled={held?(@tool, @policy, @cap, choice)}
            aria-disabled={to_string(held?(@tool, @policy, @cap, choice))}
            aria-pressed={to_string(@in_force == choice)}
            class={[
              "mk-card flex items-start gap-[9px] rounded-[13px] border px-3 py-[11px] text-left text-[#1b1a18]",
              @in_force == choice && "cursor-pointer border-[#5b57d6] bg-[#faf9ff]",
              @in_force != choice && !held?(@tool, @policy, @cap, choice) &&
                "cursor-pointer border-[#e2e0d9] bg-white",
              @in_force != choice && held?(@tool, @policy, @cap, choice) &&
                "cursor-not-allowed border-[#e2e0d9] bg-[#f7f6f3] opacity-60"
            ]}
            data-testid={"tool-policy-#{choice}"}
          >
            <span class={[
              "mt-px box-border h-4 w-4 flex-none rounded-full bg-white",
              (@in_force == choice && "border-[5px] border-[#5b57d6]") ||
                "border-2 border-[#cfcdc6]"
            ]}></span>
            <span class="min-w-0 flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {Tools.default_label(choice)}
              </span>
              <span class="mt-0.5 block text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]">
                {Page.policy_text(choice)}
              </span>
              <span
                :if={@held? and @policy == choice}
                class="mt-1 block text-[11px] font-bold text-[#3a382f]"
                data-testid="tool-policy-chosen"
              >
                {(@follows && gettext("Chosen on {$site}, not in force", site: @site)) ||
                  gettext("Its default, not in force")}
              </span>
              <span
                :if={Rules.looser?(choice, @cap)}
                class="mt-1 inline-flex items-center gap-1 text-[11px] font-bold text-[#a23a52]"
                data-testid={"tool-policy-held-#{choice}"}
              >
                <Components.glyph name="lock" size={11} />{held_text(@cap, @site_name)}
              </span>
            </span>
          </button>
        </div>
        <div
          :if={@follows && !@tool.locked?}
          class="flex flex-wrap items-center gap-x-3 gap-y-2 border-t border-[#f0efea] px-5 py-3"
          data-testid="tool-policy-own"
        >
          <span class="min-w-0 flex-[1_1_320px]">
            <span class="block text-[12.5px] font-bold text-[#17161a]">
              {gettext("Chosen on {$site}", site: @site)}
            </span>
            <span class="mt-0.5 block text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]">
              {follows_text(@site_id, @follows)}
            </span>
          </span>
          <Components.action_button
            phx-click="follow_policy"
            class="h-9"
            data-testid="tool-policy-follow"
          >
            {gettext("Take the choice back")}
          </Components.action_button>
        </div>
        <.claim :if={@tool.claim} claim={@tool.claim} by={@confirmed_by} />
      </Frame.part>

      <Frame.part
        title={gettext("Rules on this tool")}
        sub={result_text(@here.agent, @tool, @site, @site_name)}
        flush
        flush_top={16}
        class="col-span-12 max-[980px]:col-span-1"
        testid="tool-rules"
      >
        <div
          :for={rule <- @rules}
          class="grid grid-cols-[110px_minmax(0,1fr)_130px] items-center gap-3 border-b border-[#f0efea] px-5 py-2.5 last:border-b-0 max-[640px]:grid-cols-1"
          data-testid="tool-rule"
          data-cap={rule.cap}
          data-source={rule.source}
        >
          <span>
            <Frame.pill tone={cap_tone(rule.cap)} label={Agent.cap_text(rule.cap)} />
          </span>
          <span class="text-xs font-medium text-[#3a382f]">
            {(rule.line && Gettext.gettext(MishkaCmsCore.Gettext, rule.line)) ||
              AsksWhen.text(%{rule: rule.cap, rule_when: rule.when, rule_on: rule.on}) ||
              rule_cover(rule.tool)}
          </span>
          <span class="text-[11.5px] font-semibold text-[#5c5a54]">
            {Agent.source_text(rule.source, @site_name)}
          </span>
        </div>
        <div
          :if={@rules == []}
          class="px-5 pb-4 text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="tool-rules-empty"
        >
          {gettext("No rule covers this tool here. Agents follow the choice above.")}
        </div>
      </Frame.part>

      <Frame.part
        title={gettext("What that means at each level")}
        sub={levels_text(@here.step, @tool)}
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
          :for={{level, rule, {tone, here}} <- @levels}
          class="grid grid-cols-[110px_minmax(0,1fr)_190px] items-center gap-3 border-b border-[#f0efea] px-5 py-2.5 last:border-b-0"
          data-testid="tool-level"
        >
          <span class="text-[12.5px] font-bold text-[#17161a]">{level}</span>
          <span class="text-xs font-medium text-[#5c5a54]">{rule}</span>
          <span><Frame.pill tone={tone} label={here} /></span>
        </div>
      </Frame.part>

      <Frame.part
        title={gettext("Kept safe by the hub")}
        sub={gettext("What holds for every call of it, from a workflow or an agent.")}
        class="col-span-5 max-[980px]:col-span-1"
        testid="tool-safe"
      >
        <div class="mt-3 flex flex-col">
          <.safe
            title={gettext("The caller needs: {$needs}", needs: needs_text(Tools.asked_for(@tool)))}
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
            note={gettext("It worked only when {$checks} pass", checks: checks(@tool.checks))}
            tone={:ok}
          />
          <.safe
            :if={@tool.risk != :read}
            title={gettext("A read-only key cannot call it")}
            note={gettext("The hub offers a change only to a key or an agent that may change things")}
            tone={:ok}
            testid="tool-safe-read-only"
          />
          <.safe
            :if={@tool.risk == :read and (@off? or not open?(@here.agent))}
            title={gettext("No key may call it")}
            note={
              gettext("What this site lets it do keeps it from every agent, also one that only reads")
            }
            tone={:ok}
            testid="tool-safe-read-only"
          />
          <.safe
            :if={@tool.risk == :read and not @off? and open?(@here.agent)}
            title={gettext("A read-only key may call it")}
            note={gettext("It only reads, so every key of a group that holds it finds it")}
            tone={:mute}
            testid="tool-safe-read-only"
          />
          <.safe
            :if={@tool.risk != :read}
            title={gettext("The same call twice does it once")}
            note={
              gettext(
                "When the agent names its call with a key: sent again, it is told what the first one did. An AI agent step always sends one"
              )
            }
            tone={:ok}
            testid="tool-safe-key"
          />
          <.safe
            :if={@here.agent.cap == :ask}
            title={gettext("Ask first holds an agent's call for a person")}
            note={
              gettext(
                "A card goes to the caller's person in Decisions; the call runs once they say yes"
              )
            }
            tone={:ok}
            testid="tool-safe-ask"
          />
          <.safe
            title={gettext("Every call is kept in the hub's call log")}
            note={
              gettext("With who called it and how it ended; secrets are hidden before it is kept")
            }
            tone={:ok}
            testid="tool-safe-log"
          />
        </div>
      </Frame.part>
    </div>
    """
  end

  defp open?(%{cap: cap}), do: cap in [:alone, :ask]

  attr(:changed, :list, required: true)

  # Why a tool the site let run alone asks first, and where to choose again.
  defp changed_alone(assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      data-testid="tool-changed-alone"
    >
      <span class="min-w-0 flex-[1_1_380px]">
        <span class="block text-[13px] font-bold text-[#17161a]">{ToolChanges.alone_text()}</span>
        <span class="mt-0.5 block text-[12px] font-medium leading-[1.45] text-[#5c5a54]">
          {ToolChanges.alone_why(@changed)}
        </span>
      </span>
      <Components.action_button
        phx-click="change_policy"
        class="h-9"
        data-testid="tool-changed-alone-choose"
      >
        {gettext("Choose again")}
      </Components.action_button>
    </section>
    """
  end

  attr(:claim, :map, required: true)
  attr(:by, :any, required: true)

  # What an outside server says of its tool, who confirmed it and when, and the press that does.
  defp claim(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center gap-x-3 gap-y-2 border-t border-[#f0efea] px-5 py-3"
      data-testid="tool-claim"
      data-says={@claim.says}
      data-confirmed={to_string(@claim.confirmed?)}
    >
      <Frame.pill
        tone={(@claim.confirmed? && :ok) || :warn}
        label={(@claim.confirmed? && gettext("Only reads")) || gettext("Counts as a change")}
      />
      <span class="min-w-0 flex-[1_1_320px]">
        <span class="block text-[12.5px] font-bold text-[#17161a]">
          {ToolChanges.says_text(@claim)}
        </span>
        <span
          :if={@claim.at}
          class="mt-0.5 block text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]"
          data-testid="tool-claim-by"
        >
          {gettext("Confirmed by {$who}, {$when}.",
            who: DecisionParts.person(@by),
            when: confirmed_at(@claim.at)
          )}
        </span>
        <span class="mt-0.5 block text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]">
          {ToolChanges.means_text(@claim)}
        </span>
      </span>
      <Components.action_button
        :if={@claim.says == :reads and !@claim.confirmed?}
        phx-click="confirm_reads"
        class="h-9"
        data-testid="tool-claim-confirm"
      >
        {gettext("Confirm it only reads")}
      </Components.action_button>
      <Components.action_button
        :if={@claim.confirmed?}
        phx-click="withdraw_reads"
        class="h-9"
        data-testid="tool-claim-withdraw"
      >
        {gettext("Take it back")}
      </Components.action_button>
    </div>
    """
  end

  defp confirmed_at(at) do
    {:ok, at, _offset} = DateTime.from_iso8601(at)
    SiteClock.full(at)
  end

  attr(:title, :string, required: true)
  attr(:note, :string, required: true)
  attr(:tone, :atom, required: true)
  attr(:testid, :string, default: nil)

  defp safe(assigns) do
    ~H"""
    <div class="flex items-start gap-2.5 border-t border-[#f0efea] py-2.5" data-testid={@testid}>
      <span class="pt-1"><Components.dot tone={@tone} /></span>
      <span class="min-w-0">
        <span class="block text-[12.5px] font-bold text-[#17161a]">{@title}</span>
        <span class="block text-[11.5px] font-medium text-[#6f6d68]">{@note}</span>
      </span>
    </div>
    """
  end

  defp held?(tool, policy, cap, choice),
    do: (tool.locked? and policy != choice) or Rules.looser?(choice, cap)

  defp cap_tone(:ask), do: :warn
  defp cap_tone(_cap), do: :bad

  defp follows_text(nil, policy),
    do:
      gettext(~s(Without this choice it follows its own default, "{$policy}", and the rules.),
        policy: Tools.default_label(policy)
      )

  defp follows_text(_site_id, policy),
    do:
      gettext(
        ~s(Without this choice it follows every site's default, "{$policy}", and the rules.),
        policy: Tools.default_label(policy)
      )

  # The choice is the act's, so it says the other names it is kept for.
  defp choice_text(tool) do
    how = gettext("Pick one. A step or a bot can be stricter, never looser.")

    case tool.name |> Names.of() |> tl() do
      [] -> how
      names -> how <> " " <> Cells.beside_text(names)
    end
  end

  defp rule_cover("*"), do: gettext("Every tool")
  defp rule_cover(pattern), do: gettext("Covers {$tools}", tools: pattern)

  # The verdict in one sentence: what an agent does with the tool here, and which rule says so.
  defp result_text(verdict, tool, site, site_name) do
    said =
      gettext("On {$site} an agent {$does}: {$source}.",
        site: site,
        does: does(verdict.cap),
        source: Agent.source_text(verdict.source, site_name)
      )

    case AloneWhen.beside(tool, verdict) do
      beside when is_binary(beside) -> said <> " " <> beside <> "."
      nil -> said
    end
  end

  defp does(:alone), do: gettext("calls it alone")
  defp does(:ask), do: gettext("asks first")
  defp does(:person), do: gettext("leaves it to a person")
  defp does(_never), do: gettext("may never call it")

  # A level holds a tool by what it does (`MishkaAutomation.Trust.Gate.of_tool/1`), so one that
  # levels 2 and 3 ask before says why.
  defp levels_text(%{cap: :alone}, tool),
    do:
      [
        gettext(
          "What a workflow's step does with it, an AI step's call too. The level belongs to the workflow."
        ),
        asks_why(Tools.effect(tool)),
        asks_when(tool),
        step_beside(tool.name)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")

  defp levels_text(%{cap: cap}, tool) do
    [
      gettext("What a workflow's step does with it. This rule holds at every level."),
      if(cap == :ask, do: step_beside(tool.name))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  # Its own rule about some input holds at every level, 4 too.
  defp asks_when(tool) do
    if said = AsksWhen.text(tool), do: gettext("At every level: {$said}.", said: said)
  end

  defp asks_why(:permanent),
    do: gettext("Levels 2 and 3 ask before it, since no undo is declared for this tool.")

  defp asks_why(:outside),
    do: gettext("Levels 2 and 3 ask before it, since it reaches outside this site.")

  defp asks_why(_reads_or_undoable), do: nil

  # A person placed the step where it stands, and an AI chose the tool by itself.
  defp step_beside("knowledge.save"),
    do:
      gettext(
        ~s(The step "Keep a note" asks nobody: a person placed it, while an AI chooses this tool by itself.)
      )

  defp step_beside(_name), do: nil

  defp levels(here, off?) do
    for {does, n} <- Enum.with_index(here.levels, 1),
        level = Design.level(n),
        do: {level.label, level.rule, mode((off? && :off) || does)}
  end
end
