# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.Index do
  @moduledoc """
  The Library (#35) at `/admin/dashboard/automation/library?q=&risk=&pol=&source=&tq=&page=&cat=&all=`:
  the shelves every workflow and bot picks from. Its words, filters and page are in the address:
  `q` the words of the whole page, `tq` a part of a tool's name, typed beside the Tools table's
  source pick (`MishkaAutomation.Library.SourcePick`).

  The page is thin. What it draws is read by `MishkaAutomationWeb.Library.Page`:

    * **Step types**: every step type the installed plugins register, on their families' shelves,
      each with how many workflows of the site hold it, and the keys workflows hold that no plugin
      brings (two queries, read again once for a burst of workflow changes, and of step types
      turned off or on, `MishkaAutomation.Topics.step_type_switches/1`);
    * **Tools**: every operation the installed extensions declare (`MishkaAutomation.Tools`, no
      query), each with what it may do by default on the site. A press on Runs alone, Asks first
      or Never asks first, then sets it for the site (`MishkaAutomation.Settings.StandIns`, under
      the settings area), with Undo; a looser one asks why, and each is a line of the activity
      log (`MishkaAutomationWeb.Library.ToolChanges`). A tool that deletes stays with a person
      and says so, a rule that holds it with a lock in the choice it keeps. Each says how many
      workflows call it, how many agents called it through the MCP hub in the last 30 days and
      its calls today (`MishkaAutomation.Tools.Use.library/3`, four queries), read
      again once for a burst of calls (`MishkaAutomation.Topics.tool_calls/1`).

  The step types and tools are read after the page connects, with a skeleton until then; a failed
  read says so with **Try again** (`MishkaAutomationWeb.PageRead`).

  A site admin reads and sets their own site; a master their picked site, or on All sites every
  site's numbers and the default of every site.

  Connect a tool server opens the MCP hub with its Add a server window open (`?add=server`), for a
  person who may see that button of the hub (its manage area, the hub's own header part); others
  do not see it.

  The skills are the site's and the global ones with the plugins', every site's on All sites with the
  site's name, twenty a page (`MishkaAutomation.Skills.library/2`,
  #262; on All sites the global ones alone), read with the shelves and again once for a burst of their changes; a card opens the
  skill's page, and New skill, for who may write one, is a form over a window
  (`MishkaAutomation.Library.SkillForm`, #65) that opens the new skill's page. Their chips are the
  site's categories, and Manage categories arranges them
  (`MishkaAutomationWeb.Library.CategoryWindow`, #435). "How one step is put together" is a real AI step of the site
  (`MishkaAutomationWeb.Library.Anatomy`, #266), read with the shelves. The evals button counts
  the real suites (`MishkaAutomationWeb.Evals.Pill`, #329).
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.library")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Hub.{Catalog, Numbers, Rules}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.Library.SkillForm
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.{Skill, SkillCategory, SkillCategoryOrder, Skills, StepTypeSwitch}
  alias MishkaAutomation.Skills.Categories
  alias MishkaAutomation.{Tools, Topics}
  alias MishkaAutomationWeb.{Components, PageRead, Routes, UIAdapter}
  alias MishkaAutomationWeb.Library.{Anatomy, CategoryWindow, Page, Parts, ToolChanges, ToolNeeds}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers, as: LibraryHelpers

  import MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers, only: [is_rules_message: 1]
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Windows}
  alias MishkaGervaz.Toast

  @risks ~w(all flow read change outside person missing)
  @pols ~w(all ask never person)
  @skill_window "library-skill-window"
  @first_skills 7
  @keys ~w(q risk pol source tq page cat all spage)
  @no_skills %{cards: [], found: 0, hits: 0, all: 0, categories: []}
  @no_library %{types: [], shelves: [], top: [], missing: [], workflows: 0}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    new_socket =
      socket
      |> assign(page_title: gettext("Library"), context: %{actor: user})
      |> assign(site_id: user.site_id, site: site(user))
      |> assign(params: %{}, q: nil, tq: nil, risk: "all", pol: "all", source: "all", page: 1)
      |> assign(cat: "all", all?: false, spage: 1, add_server?: add_server?(user))
      |> assign(skills: @no_skills, anatomy: nil)
      |> assign(writer?: Skills.Page.writer?(user), round: 0, more_cats?: false)
      |> CategoryWindow.attach()
      |> assign(library: @no_library, tools: [], uncallable: 0, dropped: [], source_param: nil)
      |> assign(choosing: nil)
      |> Ask.attach()
      |> Windows.attach(start_over: :round)
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&library_topics/1)

    # A plugin of "hub:rules" started or stopped changes the caps too (the installer's own
    # broadcast, `MishkaAutomation.Hub.Rules.changed?/1`).
    if connected?(socket), do: MishkaInstaller.subscribe("event")

    {:ok, new_socket}
  end

  defp library_topics(site_id),
    do:
      Topics.workflows(site_id) ++
        Topics.step_type_switches(site_id) ++
        StandIns.topics(site_id) ++
        Topics.tool_calls(site_id) ++ Topics.hub_rules(site_id) ++ skill_topics(site_id)

  # The changes of a global skill and of a category for every site are told on every site's topic.
  defp skill_topics(site_id) do
    [site_id, nil]
    |> Enum.uniq()
    |> Enum.flat_map(&(Topics.skills(&1) ++ Topics.skill_categories(&1)))
  end

  # Whether the person sees the hub's Add a server, by the hub's own header part and its rule.
  defp add_server?(user) do
    MishkaAutomation.Events.hub_page()
    |> PageParts.all(:header_action, %{actor: user, site_id: user.site_id})
    |> Enum.any?(&(&1.key == "automation.hub.add_server"))
  end

  defp site(%{site_id: nil}), do: gettext("every site")
  defp site(_user), do: gettext("this site")

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      assign(socket,
        params: Map.take(params, @keys),
        q: Helpers.search_text(params["q"]),
        tq: Helpers.search_text(params["tq"]),
        risk: Helpers.pick(params["risk"], @risks, "all"),
        pol: Helpers.pick(params["pol"], @pols, "all"),
        source: source(params["source"], socket.assigns.tools),
        source_param: params["source"],
        page: number(params["page"]),
        cat: Helpers.search_text(params["cat"]) || "all",
        all?: params["all"] == "yes",
        spage: number(params["spage"])
      )

    {:noreply, read_params(new_socket, asked(socket.assigns))}
  end

  # The words, the category and the page of the skills are asked of the database, so a change of
  # one reads them again, in place; the first read brings them with the shelves.
  defp read_params(%{assigns: %{shelves: %{ok?: true}}} = socket, before) do
    case asked(socket.assigns) do
      ^before -> socket
      _other_skills -> start_skills(socket)
    end
  end

  defp read_params(%{assigns: %{shelves: _being_read}} = socket, _before), do: socket
  defp read_params(socket, _before), do: start_read(socket)

  defp asked(assigns), do: Map.take(assigns, [:q, :cat, :all?, :spage])

  defp source(value, tools) when is_binary(value) do
    if Enum.any?(tools, &(&1.source == value)), do: value, else: "all"
  end

  defp source(_value, _tools), do: "all"

  defp number(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 and n < 10_000 -> n
      _other -> 1
    end
  end

  defp number(_value), do: 1

  defp page_path(socket, changes) do
    socket.assigns.params
    |> Map.merge(changes)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", "all", "1", 1, false] end)
    |> Enum.sort()
    |> Routes.library_path()
  end

  defp go(socket, changes), do: push_patch(socket, to: page_path(socket, changes), replace: true)

  # A way back that drops the words also empties the search box: the box is a gervaz form, and
  # once something was typed into it new defaults no longer reach it, so the empty value is put
  # into it (`MishkaGervaz.Form.Web.Live.put_values/2`), which keeps it free of changes.
  defp cleared(socket, changes) do
    MishkaGervaz.Form.Web.Live.put_values("library-search-form", %{q: nil})
    go(socket, Map.merge(changes, %{"q" => nil, "spage" => nil}))
  end

  ## Reading

  defp start_read(socket) do
    %{site_id: site_id, current_user: user} = socket.assigns

    {asked, skills} = {asked(socket.assigns), skills_read(socket.assigns)}

    PageRead.start(socket, :shelves, fn ->
      library = Page.step_types(site_id)

      %{
        library: library,
        tools: Page.tools(site_id, user),
        skills: skills.(),
        anatomy: Anatomy.read(site_id, user),
        uncallable: Catalog.uncallable(),
        dropped: Catalog.dropped()
      }
      |> then(&{asked, &1})
    end)
  end

  @impl true
  def handle_async(:shelves, {:ok, {asked, read}}, socket) do
    new_socket =
      socket
      |> assign(read)
      |> assign(source: source(socket.assigns.source_param, read.tools))
      |> PageRead.ok(:shelves)
      |> read_params(asked)

    {:noreply, new_socket}
  end

  def handle_async(:shelves, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :shelves, __MODULE__, reason)}

  def handle_async(:skills, {:ok, skills}, socket),
    do: {:noreply, assign(socket, :skills, skills)}

  def handle_async(:skills, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :shelves, __MODULE__, reason)}

  defp read_library(socket), do: assign(socket, :library, Page.step_types(socket.assigns.site_id))

  defp start_skills(socket),
    do: MishkaGervaz.Messages.start_async(socket, :skills, skills_read(socket.assigns))

  # The seven first of every category, or a page of what the words, the category or Show all find.
  defp skills_read(%{site_id: site_id, q: q, cat: cat, all?: all?, spage: page}) do
    category = if cat != "all", do: cat

    opts =
      case q || category || all? do
        nothing when nothing in [nil, false] -> [per: @first_skills]
        _asked -> [q: q, category: category, page: page, per: Skills.Page.per()]
      end

    fn -> Skills.library(site_id, opts) end
  end

  defp read_tools(socket) do
    assign(socket, :tools, Page.tools(socket.assigns.site_id, socket.assigns.current_user))
  end

  ## What the person presses

  @impl true
  def handle_event("risk", %{"risk" => risk}, socket) when risk in @risks,
    do: {:noreply, go(socket, %{"risk" => risk})}

  def handle_event("pol", %{"pol" => pol}, socket) when pol in @pols,
    do: {:noreply, go(socket, %{"pol" => pol, "page" => nil})}

  def handle_event("cat", %{"cat" => cat}, socket),
    do: {:noreply, go(socket, %{"cat" => Helpers.search_text(cat), "spage" => nil})}

  def handle_event("more_cats", _params, socket),
    do: {:noreply, update(socket, :more_cats?, &(not &1))}

  def handle_event("category_" <> _what = event, params, %{assigns: %{writer?: true}} = socket),
    do: {:noreply, CategoryWindow.handle(event, params, socket)}

  def handle_event("skills_page", %{"page" => page}, socket),
    do: {:noreply, go(socket, %{"spage" => to_string(number(page))})}

  def handle_event("page", %{"page" => page}, socket) do
    shown = shown(socket.assigns)
    pages = max(1, ceil(length(shown) / Page.per()))

    new_socket =
      case number(page) do
        n when n < 1 or page == "0" ->
          Toast.push(socket, :info, gettext("This is the first page."), ms: 1600)

        n when n > pages ->
          Toast.push(socket, :info, gettext("This is the last page."), ms: 1600)

        n ->
          go(socket, %{"page" => to_string(n)})
      end

    {:noreply, new_socket}
  end

  def handle_event("clear_q", _params, socket), do: {:noreply, cleared(socket, %{})}

  def handle_event("clear_steps", _params, socket),
    do: {:noreply, cleared(socket, %{"risk" => nil})}

  def handle_event("read_retry", %{"key" => "shelves"}, socket),
    do: {:noreply, start_read(socket)}

  def handle_event("clear_tools", _params, socket) do
    MishkaGervaz.Form.Web.Live.put_values("library-source-form", %{source: "all", tq: nil})
    {:noreply, cleared(socket, %{"pol" => nil, "source" => nil, "tq" => nil, "page" => nil})}
  end

  def handle_event("clear_skills", _params, socket),
    do: {:noreply, cleared(socket, %{"cat" => nil, "spage" => nil})}

  def handle_event("all_skills", _params, socket),
    do:
      {:noreply,
       go(socket, %{"all" => if(socket.assigns.all?, do: nil, else: "yes"), "spage" => nil})}

  def handle_event("policy", %{"name" => name, "policy" => policy}, socket)
      when policy in ~w(alone ask never) do
    policy = String.to_existing_atom(policy)
    {:noreply, ask_policy(socket, Enum.find(socket.assigns.tools, &(&1.name == name)), policy)}
  end

  def handle_event("set_policy", %{"name" => name, "policy" => policy} = params, socket)
      when policy in ~w(alone ask never) do
    policy = String.to_existing_atom(policy)
    tool = Enum.find(socket.assigns.tools, &(&1.name == name))
    {:noreply, set_policy(socket, tool, policy, params["reason"], true)}
  end

  def handle_event("new_skill", _params, %{assigns: %{writer?: true}} = socket),
    do: {:noreply, Windows.open(socket, @skill_window)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp ask_policy(socket, nil, _policy),
    do: Toast.push(socket, :warn, gettext("This tool is not installed any more."))

  defp ask_policy(socket, %{policy: policy}, policy), do: socket

  defp ask_policy(socket, %{locked?: true} = tool, _policy),
    do:
      Toast.push(
        socket,
        :warn,
        gettext(
          ~s("{$name}" is locked to "Never". A tool that deletes stays with a person and cannot be opened to bots.),
          name: Tools.name_of(tool.name)
        ),
        ms: 6000
      )

  defp ask_policy(socket, tool, policy) do
    case Rules.looser?(policy, tool[:cap]) do
      true -> Toast.push(socket, :warn, held(tool), ms: 6000)
      false -> ask_open(socket, tool, policy)
    end
  end

  defp ask_open(socket, tool, policy) do
    looser? = LibraryHelpers.rank(policy) < LibraryHelpers.rank(tool.policy)
    use = tool.use

    lead =
      if looser?,
        do:
          gettext("This gives every step and bot that uses it more freedom, on {$site}.",
            site: socket.assigns.site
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
          [lead, Page.policy_text(policy), use_line(use) | waits(policy, tool, socket)],
          " "
        ),
      tone: if(policy == :never, do: :danger, else: :info),
      confirm_label: gettext("Set it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The editors review every post first"),
        required: looser?
      ]
    ]

    socket
    |> assign(:choosing, seen(tool.tool, socket.assigns.site_id))
    |> Ask.ask(confirm, tool, "set_policy", %{
      "name" => tool.name,
      "policy" => Atom.to_string(policy)
    })
  end

  # What the person lets run alone is the tool as it stands when they are asked: an outside one is
  # read with its mark, one query.
  defp seen(%{claim: %{}, name: name}, site_id), do: Tools.of(name, site_id)
  defp seen(tool, _site_id), do: tool

  # The workflows whose new starts will wait for it, asked only when it stops running here.
  defp waits(:never, %{name: name}, %{assigns: %{site_id: site_id, current_user: user}}) do
    case ToolNeeds.read(name, Numbers.scope(user, site_id)) do
      %{live: 0} -> []
      needed -> [ToolNeeds.before(needed)]
    end
  end

  defp waits(_policy, _tool, _socket), do: []

  defp use_line(use),
    do: gettext("Used by {$who} now.", who: Parts.used_text(use))

  defp set_policy(socket, nil, _policy, _reason, _undo?),
    do: Toast.push(socket, :warn, gettext("This tool is not installed any more."))

  defp set_policy(socket, tool, policy, reason, undo?) do
    %{current_user: user, site_id: site_id, site: site, choosing: choosing} = socket.assigns
    before = StandIns.own_tool_policy(site_id, tool.tool)

    chosen =
      if match?(%{name: name} when name == tool.name, choosing), do: choosing, else: tool.tool

    case ToolChanges.policy(user, site_id, chosen, tool.policy, policy, reason) do
      :ok ->
        text =
          gettext(~s("{$name}" is set to "{$policy}" on {$site}.),
            name: Tools.name_of(tool.name),
            policy: Tools.default_label(Page.policy(tool.tool, StandIns.tool_policies(site_id))),
            site: site
          )

        opts = if undo?, do: [undo: {:tool_policy, tool.name, before}], else: []

        socket
        |> read_tools()
        |> Toast.push(:ok, text, opts)

      {:error, reason} when reason in [:locked, :why] ->
        ask_policy(socket, tool, policy)

      {:error, _refused} ->
        Toast.push(
          socket,
          :error,
          gettext("You may not change what a tool may do. It needs the Automation settings area.")
        )
    end
  end

  defp held(tool),
    do:
      gettext(
        ~s("{$name}" is held at "{$cap}" by a rule: {$source}. Its rule decides, so a looser choice here would change nothing.),
        name: Tools.name_of(tool.name),
        cap: Agent.cap_text(tool.cap.cap),
        source: Agent.source_text(tool.cap.source)
      )

  @impl true
  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{resource: StepTypeSwitch}},
        socket
      ),
      do: {:noreply, LivePage.soon(socket, &read_library/1)}

  def handle_info(%Phoenix.Socket.Broadcast{payload: %{data: %Skill{site_id: whose}}}, socket) do
    case is_nil(socket.assigns.site_id) or whose in [nil, socket.assigns.site_id] do
      true -> {:noreply, LivePage.soon(socket, &start_skills/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{payload: %{resource: resource}}, socket)
      when resource in [SkillCategory, SkillCategoryOrder],
      do: {:noreply, LivePage.soon(socket, &start_skills/1)}

  def handle_info({:form_saved, :create, %SkillForm{skill: skill}}, socket) do
    whose = if is_nil(socket.assigns.site_id), do: skill.site_id
    {:noreply, push_navigate(socket, to: Routes.skill_path(skill.slug, "versions", whose))}
  end

  def handle_info({:form_cancelled, SkillForm}, socket),
    do: {:noreply, Windows.close(socket, @skill_window)}

  def handle_info(%Phoenix.Socket.Broadcast{}, socket) do
    new_socket =
      socket
      |> LivePage.soon(&read_library/1)
      |> LivePage.soon(&read_tools/1)

    {:noreply, new_socket}
  end

  def handle_info({:automation_settings, _site_id, "automation.tools." <> _key}, socket),
    do: {:noreply, LivePage.soon(socket, &read_tools/1)}

  def handle_info(message, socket) when is_rules_message(message),
    do: LibraryHelpers.rules_heard(socket, message, &read_tools/1)

  def handle_info({:library_q, text}, socket) do
    new_socket =
      case Helpers.search_text(text) == socket.assigns.q do
        true ->
          socket

        false ->
          go(socket, %{"q" => Helpers.search_text(text), "page" => nil, "spage" => nil})
      end

    {:noreply, new_socket}
  end

  def handle_info({:library_tool_q, text}, socket) do
    new_socket =
      case Helpers.search_text(text) == socket.assigns.tq do
        true -> socket
        false -> go(socket, %{"tq" => Helpers.search_text(text), "page" => nil})
      end

    {:noreply, new_socket}
  end

  def handle_info({:library_source, source}, socket) do
    new_socket =
      case source == socket.assigns.source do
        true -> socket
        false -> go(socket, %{"source" => source, "page" => nil})
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:tool_policy, name, policy}}, socket) do
    tool = Enum.find(socket.assigns.tools, &(&1.name == name))
    {:noreply, set_policy(socket, tool, policy, ToolChanges.undo_reason(), false)}
  end

  def handle_info(message, socket), do: {:noreply, CategoryWindow.told(message, socket) || socket}

  defp shown(assigns),
    do:
      assigns.tools
      |> Page.filter_tools(assigns.pol, assigns.source, assigns.q)
      |> Enum.filter(&Page.name_hit?(&1, assigns.tq))

  ## The page

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        shown: shown(assigns),
        counts: counts(assigns)
      )

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-library-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Steps, tools and skills")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Library")}
        ]}
      >
        <:sub>
          {gettext(
            "The shelves every workflow and bot picks from. Set once here what a tool may do alone. A step or a bot can be stricter, never looser."
          )}
        </:sub>
        <:actions>
          <.live_component
            module={MishkaAutomationWeb.Evals.Pill}
            id="library-evals"
            user={@current_user}
            view={:parts}
          />
          <Components.action_button
            :if={@writer?}
            icon="plus"
            icon_stroke="2.2"
            phx-click="new_skill"
            class="h-10"
            data-testid="library-new-skill"
          >
            {gettext("New skill")}
          </Components.action_button>
          <Components.action_button
            :if={@add_server?}
            variant={:primary}
            icon="plug"
            navigate={Routes.hub_path(add: "server")}
            data-testid="library-connect-server"
          >
            {gettext("Connect a tool server")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.search q={@q} counts={@counts} read={@shelves} user={@current_user} />

      <Parts.anatomy :if={@anatomy} anatomy={@anatomy} />

      <Components.read_state
        read={@shelves}
        key="shelves"
        title={gettext("The step types and tools could not be read")}
        testid="library-read"
      >
        <div class="grid grid-cols-[minmax(0,1fr)_304px] items-start gap-4 max-[980px]:grid-cols-1">
          <Parts.step_types library={@library} risk={@risk} q={@q} />
          <div class="flex min-w-0 flex-col gap-4">
            <Parts.top top={@library.top} />
            <Parts.missing missing={@library.missing} />
          </div>
        </div>

        <Parts.tools
          tools={@tools}
          shown={@shown}
          page={@page}
          pol={@pol}
          source={@source}
          q={@q}
          tq={@tq}
          user={@current_user}
          site={@site}
          uncallable={@uncallable}
          dropped={@dropped}
        />

        <Parts.skills
          skills={@skills}
          cat={@cat}
          more_cats?={@more_cats?}
          all?={@all?}
          page={@spage}
          sites?={is_nil(@site_id)}
          q={@q}
          writer?={@writer?}
        />
      </Components.read_state>

      <UIAdapter.window
        :if={@writer?}
        id="library-skill-window"
        icon="book"
        title={gettext("New skill")}
        sub={
          gettext(
            "A folder with a SKILL.md. It goes with every call of the steps that name it, after it is live."
          )
        }
        request_close={Windows.ask_close("library-skill-window")}
        class="sm:w-[min(720px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"library-skill-#{@round}"}
          resource={SkillForm}
          current_user={@current_user}
          defaults={%{category: Categories.first(@skills.categories)}}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("It starts as a draft. You make it live on its page.")}
          </span>
          <Components.action_button
            phx-click={Windows.ask_close("library-skill-window")}
            data-testid="library-skill-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={"library-skill-#{@round}-form"}
            data-testid="library-skill-save"
          >
            {gettext("Create the skill")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <CategoryWindow.window
        :if={@writer?}
        categories={@skills.categories}
        open={@category_open}
        said={@category_said}
        site_id={@site_id}
        round={@round}
        current_user={@current_user}
      />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp counts(assigns) do
    %{library: library, tools: tools, skills: skills, q: q} = assigns

    [
      {gettext("Step types"), "steps", Enum.count(library.types, &Page.step_hit?(&1, q)),
       length(library.types)},
      {gettext("Tools"), "tools", Enum.count(tools, &Page.tool_hit?(&1, q)), length(tools)},
      {gettext("Skills"), "skills", skills.hits, skills.all}
    ]
  end
end
