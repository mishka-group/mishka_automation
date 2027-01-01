# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.People.Index do
  @moduledoc """
  People (#32) at `/admin/dashboard/automation/people?q=&project=&filter=`: every person who takes
  part in Automation on the site, what they made, the runs they started, the cards they answered
  and the cards waiting for them; the cards waiting on people, what a role allows, and Give
  access.

  The page is thin. Everything is read as the person on the page (`MishkaAutomationWeb.People.Page`,
  `MishkaAutomation.People.Roster`): a site admin reads their site, a master the site picked or
  every site on All sites, each row with its site. A master is named "A master" to a site's
  people, and the reader's own row says "You".

    * The numbers at the top, the segment counts, "Waiting on people" and "What a role allows"
      are counted in the database, the page's first ones off its first paint (`start_async/3`),
      the next ones computed once for every reader of the site after a change and heard on
      `MishkaAutomation.Topics.people_tiles/1` (`MishkaAutomation.People.Tiles`).
    * The table is a gervaz table (`MishkaAutomation.PeopleRow`), a stream read ten at a time, its
      words, project and kind (`filter`) in the address.
    * **Give access** opens `MishkaAutomation.People.AccessForm`, which gives a person of the site
      a role in a project through `MishkaAutomation.ProjectMember`'s own actions; its toast opens
      the person and has **Undo** (`MishkaAutomation.People.AccessForm.undo/2`).

  Each person's spend this month and their budget are numbers of the people's read
  (`MishkaAutomation.People.Roster`), shown to a reader of usage
  (`MishkaAutomationWeb.People.Page.spend/2`). The site's newest bots are shown with who answers for
  each, to a reader of the bots area.

    * **Give access** is offered to whoever may give a role: a master, a full admin of Automation,
      or a publisher of a project (`MishkaAutomationWeb.People.Page.manager?/1`).

  Live: it follows the site's workflows (a version published and a level changed move the
  workflow too), runs, cards, projects, roles, removals, the CMS permissions of its people
  (`MishkaAutomation.Topics.people/1`), its spend and its budgets
  (`MishkaAutomation.Topics.spend/1`, `budgets/1`). Each change says whose row it moves
  (`MishkaAutomationWeb.People.Heard`), and only those rows are read again
  (`MishkaGervaz.Table.Web.Live.touch/3`), a burst together, off the page's process and at most once every
  two seconds (`MishkaAutomationWeb.Live.Refresh`), so "active now", the
  runs started and when a person was last seen move as their runs do. The projects, the scale of
  the run bars and the reader's right to give a role are read again only by a change of them. A waiting card's time left
  counts down in the browser (`MishkaAutomationWeb.Decisions.Parts.time_left/1`).
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.people")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.People.{AccessForm, Roster, Tiles}
  alias MishkaAutomation.PeopleRow
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Admin.Dashboard.People.Helpers, as: Follows
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaAutomationWeb.People.{Heard, Page, Parts}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, UrlNames, Windows}
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @window "people-access-window"
  @table "people-table"
  @names [prefix: "pp", filters: [:q, :project, :site, :kind]]
  @kinds ~w(all makers approvers)

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("People"), context: %{actor: socket.assigns.current_user})
      |> assign(params: %{}, q: nil, project: nil, site: nil, kind: "all", url_state: nil)
      |> assign(top: nil, numbers: nil, projects: [{gettext("All projects"), "all"}], max_runs: 1)
      |> assign(manager?: false, failed?: false, form_round: 0)
      |> assign(heard: Heard.none(), none_heard: Heard.none())
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> LivePage.follow(&Follows.topics/1)
      |> share_tiles()

    {:ok, new_socket}
  end

  # The numbers at the top are computed once for every reader of the site: once connected, the
  # page tells `MishkaAutomation.People.Tiles` it shows them and hears each new computation.
  defp share_tiles(socket) do
    case connected?(socket) do
      true ->
        site_id = Page.site_id(socket.assigns.current_user)
        :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.people_tiles(site_id))
        :ok = Tiles.view(site_id)
        socket

      false ->
        socket
    end
  end

  @impl true
  def handle_params(params, uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ~w(q project site filter)))
      |> assign(q: Helpers.search_text(params["q"]), project: Helpers.uuid(params["project"]))
      |> assign(site: Helpers.id(params["site"]))
      |> assign(kind: Helpers.pick(params["filter"], @kinds, "all"))
      |> url_state(uri)
      |> read()

    {:noreply, new_socket}
  end

  # What the address keeps, as the table reads it: only what is valid of it.
  defp url_state(socket, uri) do
    %{q: q, project: project, site: site, kind: kind} = socket.assigns

    kept =
      for {name, value} when is_binary(value) and value != "all" <- [
            {"q", q},
            {"project", project},
            {"site", site},
            {"kind", kind}
          ],
          into: %{},
          do: {name, value}

    assign(socket, :url_state, UrlNames.decode(kept, uri, PeopleRow, @names))
  end

  defp page_path(socket, changes) do
    socket.assigns.params
    |> Map.merge(changes)
    |> Enum.reject(fn {_key, value} -> value in [nil, "", "all"] end)
    |> Enum.sort()
    |> Routes.people_path()
  end

  defp go(socket, changes), do: push_patch(socket, to: page_path(socket, changes), replace: true)

  ## Reading

  # The top is read once for the page, and again after it failed.
  defp read(%{assigns: %{top: %{}}} = socket), do: socket

  defp read(socket) do
    user = socket.assigns.current_user

    socket
    |> assign(:failed?, false)
    |> MishkaGervaz.Messages.start_async(:first, fn ->
      site_id = Page.site_id(user)

      {Tiles.compute(site_id), Page.projects(user), Roster.max_runs(site_id), Page.manager?(user)}
    end)
  end

  @impl true
  def handle_async(:first, {:ok, {numbers, projects, max_runs, manager?}}, socket) do
    new_socket =
      socket
      |> tiles(numbers)
      |> assign(projects: projects, max_runs: max_runs, manager?: manager?)

    name_project(socket.assigns.project)
    {:noreply, new_socket}
  end

  def handle_async(:first, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :failed?, true)}

  def handle_async(:tiles, _done, socket), do: {:noreply, socket}

  def handle_async(:refresh, {:ok, %{assigns: changed, people: people, come: come}}, socket) do
    Table.touch(@table, people)
    Table.touch(@table, come, slide_in: true)

    new_socket =
      socket
      |> assign(changed)
      |> Refresh.refreshed(&read_again/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, Refresh.refreshed(socket, &read_again/1)}

  # A project of the address was picked before the list that names it was read, so the select is given
  # it again once it can say its name.
  defp name_project(nil), do: :ok

  defp name_project(id),
    do: MishkaGervaz.Form.Web.Live.put_values("people-project-form", %{project: id})

  # The newest numbers of the site win: a page's own first ones may land after a shared one.
  defp tiles(%{assigns: %{numbers: %{at: kept}}} = socket, %{at: at}) when at < kept, do: socket

  defp tiles(socket, numbers) do
    top = Page.tiles(numbers, socket.assigns.current_user)
    assign(socket, top: top, numbers: numbers)
  end

  defp refresh(socket, opts \\ []), do: Refresh.refresh(socket, &read_again/1, opts)

  # What the changes heard since the last read move, read off the page's process.
  defp read_again(socket) do
    %{current_user: user, heard: heard} = socket.assigns
    fn -> Heard.read(heard, user) end
  end

  ## What the person presses

  @impl true
  def handle_event("filter", %{"filter" => kind}, socket) when kind in @kinds,
    do: {:noreply, go(socket, %{"filter" => kind})}

  # A page that failed draws its table anew, which reads; else only the table's read failed.
  def handle_event("retry", _params, %{assigns: %{failed?: true}} = socket),
    do: {:noreply, read(socket)}

  def handle_event("retry", _params, socket) do
    send_update(Table, id: @table, gervaz_refresh: true)
    {:noreply, socket}
  end

  # What was typed or picked stays in a gervaz form when its defaults change, so the search box and
  # the project are put back (`MishkaGervaz.Form.Web.Live.put_values/2`).
  def handle_event("clear", _params, socket) do
    MishkaGervaz.Form.Web.Live.put_values("people-search-form", %{q: nil})
    MishkaGervaz.Form.Web.Live.put_values("people-project-form", %{project: "all"})
    {:noreply, push_patch(socket, to: Routes.people_path())}
  end

  def handle_event("give", _params, %{assigns: %{top: top}} = socket) when not is_nil(top) do
    new_socket =
      case socket.assigns.manager? do
        true -> open_give(socket)
        false -> Toast.push(socket, :warn, gettext("You may not give a role here."))
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open_give(socket) do
    socket
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@window)
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    case Follows.moves?(message) do
      true ->
        {:noreply, socket |> gather(message) |> LivePage.heard_row(message, %{}, &refresh/1)}

      false ->
        {:noreply, socket}
    end
  end

  def handle_info(:refresh_due, socket), do: {:noreply, Refresh.due(socket, &read_again/1)}

  def handle_info({:people_tiles_compute, site_id}, socket) do
    new_socket = MishkaGervaz.Messages.start_async(socket, :tiles, fn -> Tiles.run(site_id) end)
    {:noreply, new_socket}
  end

  def handle_info({:people_tiles, site_id, numbers}, socket) do
    new_socket =
      case Page.site_id(socket.assigns.current_user) == site_id do
        true -> tiles(socket, numbers)
        false -> socket
      end

    {:noreply, new_socket}
  end

  def handle_info({:people_q, text}, socket) do
    new_socket =
      case Helpers.search_text(text) == socket.assigns.q do
        true -> socket
        false -> go(socket, %{"q" => Helpers.search_text(text)})
      end

    {:noreply, new_socket}
  end

  def handle_info({:page_filter, "site", value}, socket),
    do: {:noreply, go(socket, %{"site" => value})}

  def handle_info({:people_project, project}, socket) do
    new_socket =
      case Helpers.uuid(project) == socket.assigns.project do
        true -> socket
        false -> go(socket, %{"project" => Helpers.uuid(project)})
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %AccessForm{} = saved}, socket) do
    name = person_name(socket, saved.user_id)

    text =
      case saved.created? do
        false -> Page.saved_text(saved, name, saved_members(socket, saved))
        true -> gettext("{$name} has a role in Automation now.", name: name)
      end

    new_socket =
      socket
      |> Windows.close(@window)
      |> update(:form_round, &(&1 + 1))
      |> Toast.push(:ok, text,
        undo: {:access, saved},
        navigate: Routes.person_path(saved.user_id),
        link_label: gettext("Open them")
      )
      |> refresh(now: true)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, AccessForm}, socket),
    do: {:noreply, Windows.close(socket, @window)}

  def handle_info({:toast_undo, {:access, saved}}, socket) do
    new_socket =
      case AccessForm.undo(saved, socket.assigns.current_user) do
        :ok ->
          socket
          |> Toast.push(:info, gettext("Taken back. They have no role from it."))
          |> refresh(now: true)

        {:error, _error} ->
          Toast.push(socket, :warn, gettext("It could not be taken back."))
      end

    {:noreply, new_socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp gather(socket, message), do: update(socket, :heard, &Heard.add(&1, message))

  defp person_name(_socket, user_id) do
    case Ash.get(MishkaCmsCore.Accounts.User, user_id, authorize?: false, tenant: nil) do
      {:ok, user} -> MishkaAutomation.People.display(user)
      _missing -> gettext("They")
    end
  end

  defp saved_members(socket, saved),
    do: Roster.members(Page.site_id(socket.assigns.current_user), [saved.user_id])

  ## The page

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :stats, stats(assigns.top, assigns.all_sites))

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-people-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("People")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("People")}
        ]}
      >
        <:sub>
          {gettext(
            "Every workflow has a person behind it. See who made what, who has to answer a card, and what each person may do. Press a person to open them."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            :if={SidebarMenu.opens?(@current_user, "automation.projects")}
            icon="folder"
            navigate={Routes.projects_path()}
            class="h-10"
            data-testid="people-open-projects"
          >
            {gettext("Projects")}
          </Components.action_button>
          <Components.action_button
            icon="checkc"
            navigate="/admin/dashboard/automation/decisions"
            class="h-10"
            data-testid="people-open-decisions"
          >
            {gettext("Open the decisions")}
          </Components.action_button>
          <Components.action_button
            :if={@manager?}
            variant={:primary}
            icon="plus"
            icon_stroke="2.2"
            phx-click="give"
            data-testid="people-give"
          >
            {gettext("Give access")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.stats :if={@stats} stats={@stats} />
      <div
        :if={!@stats and !@failed?}
        class="grid grid-cols-5 gap-3.5 max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2"
        data-testid="people-stats-loading"
      >
        <div :for={_ <- 1..5} class="mk-skel h-[68px] rounded-2xl"></div>
      </div>

      <div class="grid grid-cols-[minmax(0,1.65fr)_minmax(0,1fr)] items-start gap-4 max-[1320px]:grid-cols-1">
        <Parts.table
          url_state={@url_state}
          total={(@top && @top.kinds["all"]) || 0}
          max_runs={@max_runs}
          narrowed?={Roster.narrowed?(%{q: @q, project: @project, site: @site, kind: @kind})}
          kind={@kind}
          kinds={(@top && @top.kinds) || %{}}
          q={@q}
          project={@project}
          projects={@projects}
          loaded?={not is_nil(@top)}
          failed?={@failed?}
          user={@current_user}
          all_sites={@all_sites}
        />
        <div class="flex min-w-0 flex-col gap-4">
          <Parts.waits
            waits={(@top && @top.waits) || []}
            total={(@top && @top.stats.waiting) || 0}
            all_sites={@all_sites}
            loading?={is_nil(@top) and !@failed?}
          />
          <Parts.bots :if={@top && @top.bots.list} bots={@top.bots} />
          <Parts.roles
            roles={(@top && @top.roles) || Enum.map(Page.roles(), &Map.put(&1, :count, nil))}
            loading?={is_nil(@top) and !@failed?}
          />
        </div>
      </div>

      <.access_window round={@form_round} user={@current_user} all_sites={@all_sites} />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp stats(nil, _all_sites), do: nil

  # The table lists the people removed from Automation and those who show only in its records
  # too; the note of "People with access" says how many the list holds and how many of them, so
  # it and the table's All add up.
  defp stats(%{stats: stats}, all_sites) do
    where =
      case all_sites do
        true -> gettext("on every site")
        _one -> gettext("on this site")
      end

    others =
      Enum.filter(
        [
          stats.removed > 0 &&
            gettext(
              ".input {$count :number}\n.match $count\none {{1 removed}}\n* {{{$count} removed}}",
              count: stats.removed
            ),
          stats.without > 0 &&
            gettext(
              ".input {$count :number}\n.match $count\none {{1 without access}}\n* {{{$count} without access}}",
              count: stats.without
            )
        ],
        & &1
      )

    Map.put(stats, :where, Enum.join([where | listed(stats, others)], " · "))
  end

  defp listed(_stats, []), do: []

  defp listed(stats, others) do
    [
      gettext("{$count} in the list, with {$others}",
        count: stats.access + stats.removed + stats.without,
        others: Enum.join(others, gettext(" and "))
      )
    ]
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:all_sites, :boolean, default: false)

  defp access_window(assigns) do
    assigns =
      assign(assigns,
        form_id: "people-access-form-#{assigns.round}",
        defaults: defaults(assigns.user, assigns.all_sites)
      )

    ~H"""
    <UIAdapter.window
      id="people-access-window"
      icon="users"
      title={gettext("Give a person access")}
      sub={gettext("One role in one project. More roles can be added on their page.")}
      request_close={Windows.ask_close("people-access-window")}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={AccessForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("It takes effect at once. Undo is offered for 10 seconds.")}
        </span>
        <button
          type="button"
          phx-click={Windows.ask_close("people-access-window")}
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="people-access-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Give access")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end

  # Runner, the role offered first, answers the cards sent to them, so its cards start on.
  # The month budget only for who may set one: the form asks nobody else.
  defp defaults(user, all_sites) do
    %{
      site_id: if(!all_sites, do: user.site_id),
      role: "runner",
      may_answer: true,
      budget: if(AccessForm.sets_budget?(user, user.site_id), do: "10")
    }
    |> Map.reject(fn {_name, value} -> is_nil(value) end)
  end
end
