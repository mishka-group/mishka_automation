# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.People.Show do
  @moduledoc """
  One person (#62) at `/admin/dashboard/automation/people/:id?tab=&act=`: their numbers, their
  role in each project and what they may do on top, the cards they have to answer, the workflows
  they made and what they did.

  The person is read as the reader reads People (`MishkaAutomationWeb.People.Page`): a person of
  another site is "not here". A master is named "A master" to a site's people, and the reader's own
  page says "You".

    * **Has to answer** is the deck of Decisions read as the person, a page at a time.
    * **Made by them** is the workflows they own as the reader may read them, a page at a time.
    * **Activity** merges the cards they answered, the levels they changed, the versions they
      published and the runs they started, a page at a time; an entry opens its drawer.
    * **Add a role** and a role's **Edit** open `MishkaAutomation.People.AccessForm` (one role in
      one project and "May answer decision cards of this project", on for a new role), with
      **Undo**; a role that replaces another in the same project says which it replaced. Add a
      role is not offered on a master's page (a master is no site's user and holds every role)
      nor on the reader's own (a person never gives themselves a role).
    * A role's **Take this role away** asks first, then takes that one role through
      `MishkaAutomation.ProjectMember`'s `:remove` (`:master_remove` for a master), as the
      Projects page's People does, with **Undo** (`:add`, the role as it was). The other roles
      stay, and the page stays when it was the last one. Three queries: the member read by its
      id, the check of the delete's policy and the delete; Undo costs what `:add` does (its checks
      of the project, the person and the site, then the insert).
    * A person who holds all of Automation has a first row that says which CMS permission gives
      it. When it is Automation's own (`admin:dashboard:automation:*`), its **Edit** opens "Access
      of X in Automation", whose **Take all of Automation away** takes it through the core's
      `:remove_permission` as the reader (`MishkaAutomation.People.CmsAccess`), with **Undo**
      (`:add_permission`), then offers Add a role; it is turned off, with why, for a reader who
      may not change permissions. A CMS wildcard (`*`, `admin:*`, `admin:dashboard:*`) is the
      site's full admin, changed on the CMS's Users page; a master has no Edit.
    * **Remove from Automation** asks why, then keeps the person's roles and takes them away, and
      hands what they own to the first publisher of each project (`MishkaAutomation.Removal`);
      its toast's **Undo** and **Give the roles back** give it all back. It is offered only to a
      full admin of Automation and a master, whom Removal asks for, and not for
      a holder of all of Automation, a master or the reader themselves, whom Removal refuses.
      The person's CMS permissions are not touched.
    * The ⋯ menu is the core's `MishkaCmsCoreWeb.Live.Admin.RecordPage.more/1`, as on One
      workflow. Its **Cards to answer** patches the address to Overview with `#person-cards`,
      which LiveView scrolls to, and focuses Has to answer, all of whose cards are reached
      with its Show more (`Phoenix.LiveView.JS`, no round trip of its own).

  Spend this month, the person's month budget and the steps on their own agent come with the
  person's read (`MishkaAutomation.People.Roster`), their 14 days of "Usage this month" with their
  numbers (`MishkaAutomationWeb.People.Page.usage_days/3`), shown to a reader of usage and live on
  the site's spend and budgets (`MishkaAutomation.Topics.spend/1`, `budgets/1`). The bots they answer
  for are read with them, for a reader of the bots area, and so are the paired machines they own
  (`MishkaAutomation.Coding.Machines.owned/3`), for a reader of the coding agents.

  Another extension adds a tab after the page's own three as a `:tab` part of
  `automation.person` (`MishkaAutomation.Events.person_page/0`) on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`), asked once the person is read and drawn with the
  person as `record` and `%{actor:, site_id:, record:}` as its context; the MCP hub's "Agent
  access" is one (`MishkaAutomation.Hooks.HubPage`). A part's press reaches the page as
  `part_<key>` and runs the part's `handle` with the page's socket, so a part asks first in the
  page's own question window (`MishkaCmsCoreWeb.Live.Admin.Ask`) and answers with its toasts. The
  gervaz tables a part draws follow their own topics (`MishkaGervaz.Table.Realtime`).

  A tab drawn by a LiveComponent holds its own windows, as a part of the Settings page does
  (`MishkaAutomationWeb.Settings.Parts`): the page hands the tab it shows every message it hears
  that is not its own (a gervaz form's `{:form_saved, ...}`, `{:form_cancelled, ...}` and
  `{:form_dirty, ...}`, a broadcast the tab subscribed to, a toast's Undo) as
  `send_update(component, id: "person-part-<key>", heard: message)`; it opens or closes a window
  it draws with `{:person_window, :open | :close, id}` (`{:person_window, :open, id, :drawer}`
  for a drawer, `MishkaCmsCoreWeb.Live.Admin.Windows`) and asks a question with
  `{:person_ask, confirm, fun}` (`fun` answers the page's socket). So the page never learns a
  tab's forms.

  The person is read after the page connects (`start_async/3`), with the head's skeleton while it
  reads; then their numbers and only the panel the shown tab draws (Has to answer on Overview, Made
  by them, Activity; none on a part's tab), each on its own, and another panel when its tab opens. When the person or a panel cannot be read, it says so with **Try again**
  (`panel_retry`), which reads only that part again; the reason goes to the log, never to the
  page, and a panel never shows its empty text for a read that failed.

  Live: it follows the site's workflows (a version published and a level changed move the
  workflow too), runs, cards, projects, roles, removals and the CMS permissions of its people
  (`MishkaAutomation.Topics`), and reads the person's head and numbers again once for a burst of
  changes, off the page's process and at most once every two seconds
  (`MishkaAutomationWeb.Live.Refresh`); the pages of its panels stay as
  they are, and a panel reads its first page again only when its count moved. So "active now",
  the runs they started and when they were last seen move as their runs do. A person who is no
  longer one of the site's (the Undo of the only role they had) goes back to People with a note.
  Each card's time left counts down in the browser
  (`MishkaAutomationWeb.Decisions.Parts.time_left/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_person, :read_failed]` (`read_failed_event/0`) when a part
      could not be read, with the measurement `:count` (`1`) and the metadata `:part` (`:person`,
      `:cards`, `:made`, `:acts`, `:numbers` or their `_more` pages) and `:site_id`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.people.person")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :person})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query
  require Logger

  alias MishkaAutomation.{Events, PlainWords, ProjectMember, Removal, Scope, Topics}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.People.{AccessForm, CmsAccess, Roster}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.{Components, RecordSite, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Admin.Dashboard.People.Helpers, as: Follows
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaAutomationWeb.People.{Page, Parts}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @window "person-access-window"
  @full_window "person-full-window"
  @drawer "person-drawer"
  @tabs ~w(overview made activity)
  @page Events.person_page()
  @failed_event [:mishka_cms, :automation_person, :read_failed]
  @panels %{
    cards: :cards,
    cards_more: :cards,
    made: :made,
    made_more: :made,
    acts: :acts,
    acts_more: :acts,
    numbers: :numbers
  }
  @tab_panel %{"overview" => :cards, "made" => :made, "activity" => :acts}

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Person"), context: %{actor: socket.assigns.current_user})
      |> assign(id: nil, found: nil, head: :loading, failed: %{})
      |> assign(tab: "overview", act: "all", form: nil, form_round: 0, part_tabs: [])
      |> assign(cards_shown: 0, cards_more?: false, cards_loading?: true)
      |> assign(made_shown: 0, made_more?: false, made_loading?: true, made_total: nil)
      |> assign(acts_shown: 0, acts_more?: false, acts_loading?: true, acts: %{})
      |> assign(counts: %{"all" => 0, "card" => 0, "change" => 0, "run" => 0})
      |> assign(
        answer_time: nil,
        usage_days: nil,
        drawer: nil,
        act_key: nil,
        started: MapSet.new()
      )
      |> stream(:cards, [])
      |> stream(:made, [])
      |> stream(:entries, [])
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaGervaz.Table.Realtime.attach()
      |> LivePage.follow(&(Follows.topics(&1) ++ Topics.coding(&1)))

    {:ok, new_socket}
  end

  @doc "The telemetry event of a part that could not be read, see the moduledoc."
  @spec read_failed_event() :: [atom()]
  def read_failed_event, do: @failed_event

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    new_socket =
      socket
      |> assign(tab: tab_param(params["tab"]))
      |> assign(act: Helpers.pick(params["act"], Page.kinds(), "all"))
      |> open_person(id)
      |> read_tab()

    {:noreply, new_socket}
  end

  # The tab the address names: one of the page's own, or a part's key, which is known only once
  # the person is read (`shown_tab/2` falls back to Overview for a key no part has).
  defp tab_param(tab) when is_binary(tab) and byte_size(tab) <= 120, do: tab
  defp tab_param(_tab), do: "overview"

  defp shown_tab(tab, _parts) when tab in @tabs, do: tab

  defp shown_tab(tab, parts) do
    case PageParts.find(parts, tab) do
      nil -> "overview"
      _part -> tab
    end
  end

  defp page_path(%{assigns: assigns}, changes), do: page_path(assigns, changes)

  defp page_path(%{tab: tab, act: act, id: id}, changes) do
    query =
      %{"tab" => tab, "act" => act}
      |> Map.merge(changes)
      |> Enum.reject(fn {_key, value} -> value in [nil, "overview", "all"] end)
      |> Enum.sort()

    case query do
      [] -> Routes.person_path(id)
      query -> Routes.person_path(id) <> "?" <> URI.encode_query(query)
    end
  end

  ## Reading

  # The person is read once the page connects on them, and their first pages after; a change of
  # tab or of the kind of entry reads only what it shows.
  defp open_person(%{assigns: %{id: id}} = socket, id), do: socket

  defp open_person(socket, id) do
    case {Ecto.UUID.cast(id), connected?(socket)} do
      {{:ok, id}, true} ->
        socket
        |> assign(id: id, found: nil, head: :loading)
        |> start_person()

      {{:ok, _id}, false} ->
        assign(socket, found: nil, head: :loading)

      {:error, _connected?} ->
        assign(socket, id: id, found: nil, head: :ok, page_title: gettext("Not here"))
    end
  end

  defp start_person(%{assigns: %{current_user: user, id: id}} = socket) do
    socket
    |> assign(head: :loading)
    |> MishkaGervaz.Messages.start_async(:person, fn -> Page.person(user, id) end)
  end

  defp put_person(socket, found) do
    socket
    |> assign(found: found, head: :ok, act_key: nil, failed: %{})
    |> assign(part_tabs: part_tabs(socket.assigns.current_user, found))
    |> assign(page_title: (found && found.person.name) || gettext("Not here"))
    |> read_pages()
  end

  defp part_tabs(_user, nil), do: []

  defp part_tabs(user, %{person: person, site_id: site_id}),
    do: PageParts.all(@page, :tab, %{actor: user, site_id: site_id, record: person})

  defp read_pages(%{assigns: %{found: nil}} = socket), do: socket

  defp read_pages(socket) do
    socket
    |> assign(started: MapSet.new())
    |> start_part(:numbers)
    |> read_tab()
  end

  # The panel the shown tab draws, started once; a part's tab (Agent access) draws none of them.
  defp read_tab(%{assigns: %{found: nil}} = socket), do: socket

  defp read_tab(%{assigns: %{tab: tab, part_tabs: parts}} = socket),
    do: read_panel(socket, Map.get(@tab_panel, shown_tab(tab, parts)))

  defp read_panel(socket, nil), do: socket
  defp read_panel(socket, :acts), do: read_acts(socket)

  defp read_panel(socket, panel) do
    case started?(socket, panel) do
      true ->
        socket

      false ->
        socket
        |> assign(started: MapSet.put(socket.assigns.started, panel))
        |> start_part(panel)
    end
  end

  # Whether a panel's read has started: Activity's once it read a kind, the others once begun.
  defp started?(socket, :acts), do: socket.assigns.act_key != nil
  defp started?(socket, panel), do: MapSet.member?(socket.assigns.started, panel)

  defp read_acts(%{assigns: %{found: nil}} = socket), do: socket
  defp read_acts(%{assigns: %{act: act, act_key: act}} = socket), do: socket

  defp read_acts(socket) do
    socket
    |> assign(act_key: socket.assigns.act)
    |> start_part(:acts)
  end

  # Starts the read `part` of the person, the first page or the next one (`_more`).
  defp start_part(%{assigns: %{found: %{person: person, site_id: site_id}}} = socket, part) do
    %{current_user: user} = assigns = socket.assigns
    panel = Map.fetch!(@panels, part)

    socket
    |> assign(failed: Map.delete(assigns.failed, panel))
    |> loading(part)
    |> MishkaGervaz.Messages.start_async(part, part_read(part, person, site_id, user, assigns))
  end

  defp start_part(socket, _part), do: socket

  defp loading(socket, :cards), do: assign(socket, cards_loading?: true)
  defp loading(socket, :made), do: assign(socket, made_loading?: true)
  defp loading(socket, :acts), do: assign(socket, acts_loading?: true)
  defp loading(socket, _part), do: socket

  defp part_read(:cards, person, site_id, user, _assigns),
    do: fn -> Page.waiting(person, site_id, 0, user) end

  defp part_read(:cards_more, person, site_id, user, %{cards_shown: shown}),
    do: fn -> Page.waiting(person, site_id, shown, user) end

  defp part_read(:made, person, _site_id, user, _assigns),
    do: fn -> Page.made(user, person, 0) end

  defp part_read(:made_more, person, _site_id, user, %{made_shown: shown}),
    do: fn -> Page.made(user, person, shown) end

  defp part_read(:acts, person, site_id, user, %{act: act}),
    do: fn -> Page.activity(person, site_id, act, 0, user) end

  defp part_read(:acts_more, person, site_id, user, %{act: act, acts_shown: shown}),
    do: fn -> Page.activity(person, site_id, act, shown, user) end

  defp part_read(:numbers, person, site_id, user, _assigns),
    do: fn -> numbers(person, site_id, user) end

  defp failed(socket, part, reason) do
    Logger.warning("The Person page could not read its #{part}: #{Raised.kinds(reason)}")

    :telemetry.execute(@failed_event, %{count: 1}, %{
      part: part,
      site_id: socket.assigns.current_user.site_id
    })

    socket
  end

  @impl true
  def handle_async(:person, {:ok, found}, socket), do: {:noreply, put_person(socket, found)}

  def handle_async(:person, {:exit, reason}, socket) do
    new_socket =
      socket
      |> failed(:person, reason)
      |> assign(head: :failed)

    {:noreply, new_socket}
  end

  def handle_async(:cards, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:cards, page.cards, reset: true)
      |> assign(cards_shown: length(page.cards), cards_more?: page.more?, cards_loading?: false)

    {:noreply, new_socket}
  end

  def handle_async(:cards_more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:cards, page.cards, at: -1)
      |> assign(
        cards_shown: socket.assigns.cards_shown + length(page.cards),
        cards_more?: page.more?
      )

    {:noreply, new_socket}
  end

  def handle_async(:made, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:made, page.workflows, reset: true)
      |> assign(
        made_shown: length(page.workflows),
        made_more?: page.more?,
        made_loading?: false,
        made_total: page.count
      )

    {:noreply, new_socket}
  end

  def handle_async(:made_more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:made, page.workflows, at: -1)
      |> assign(
        made_shown: socket.assigns.made_shown + length(page.workflows),
        made_more?: page.more?
      )

    {:noreply, new_socket}
  end

  def handle_async(:acts, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:entries, page.entries, reset: true)
      |> assign(
        acts_shown: length(page.entries),
        acts_more?: page.more?,
        acts_loading?: false,
        acts: Map.new(page.entries, &{&1.id, &1})
      )

    {:noreply, new_socket}
  end

  def handle_async(:acts_more, {:ok, page}, socket) do
    new_socket =
      socket
      |> stream(:entries, page.entries, at: -1)
      |> assign(
        acts_shown: socket.assigns.acts_shown + length(page.entries),
        acts_more?: page.more?,
        acts: Map.merge(socket.assigns.acts, Map.new(page.entries, &{&1.id, &1}))
      )

    {:noreply, new_socket}
  end

  def handle_async(:numbers, {:ok, {answer_time, counts, days}}, socket),
    do: {:noreply, assign(socket, answer_time: answer_time, counts: counts, usage_days: days)}

  def handle_async(:refresh, {:ok, {found, numbers}}, socket) do
    new_socket =
      socket
      |> again(found, numbers)
      |> Refresh.refreshed(&read_again/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, reason}, socket) do
    new_socket =
      socket
      |> failed(:person, reason)
      |> Refresh.refreshed(&read_again/1)

    {:noreply, new_socket}
  end

  def handle_async(part, {:exit, reason}, socket) do
    panel = Map.fetch!(@panels, part)

    new_socket =
      socket
      |> failed(part, reason)
      |> assign(failed: Map.put(socket.assigns.failed, panel, Atom.to_string(part)))
      |> stopped(panel)

    {:noreply, new_socket}
  end

  defp stopped(socket, :cards), do: assign(socket, cards_loading?: false)
  defp stopped(socket, :made), do: assign(socket, made_loading?: false)
  defp stopped(socket, :acts), do: assign(socket, acts_loading?: false)
  defp stopped(socket, :numbers), do: socket

  defp refresh(socket, opts \\ []), do: Refresh.refresh(socket, &read_again/1, opts)

  # What a change reads again, off the page's process: the person's head and their numbers.
  defp read_again(%{assigns: %{id: id, current_user: user, found: %{} = found} = assigns}) do
    kept? = Map.get(assigns, :kept?, false)

    fn ->
      case Page.person(user, id, DateTime.utc_now(), kept?) do
        nil -> {nil, nil}
        again -> {again, numbers(again.person, found.site_id, user)}
      end
    end
  end

  defp read_again(_socket), do: fn -> {:none, nil} end

  defp numbers(person, site_id, user),
    do:
      {Page.answer_time(person, site_id), Page.activity_counts(person, site_id),
       Page.usage_days(person, site_id, user)}

  # The person read again: their head and numbers change, their panels keep their pages, and a
  # panel whose count moved reads its first page again. Gone from the site: back to People.
  defp again(socket, :none, _numbers), do: socket

  defp again(socket, nil, _numbers) do
    name = (socket.assigns.found && socket.assigns.found.person.name) || gettext("They")

    socket
    |> put_flash(:info, gettext("{$name} has no part in Automation here any more.", name: name))
    |> push_navigate(to: Routes.people_path())
  end

  defp again(
         %{assigns: %{found: was, act: act} = assigns} = socket,
         found,
         {answer_time, counts, days}
       ) do
    socket
    |> assign(found: found, answer_time: answer_time, counts: counts, usage_days: days)
    |> assign(page_title: found.person.name)
    |> moved(:cards, was.waiting != found.waiting)
    |> moved(:made, was.person.made != found.person.made)
    |> moved(:acts, counts[act] != assigns.counts[act])
  end

  defp moved(socket, part, true) do
    case started?(socket, part) do
      true -> start_part(socket, part)
      false -> socket
    end
  end

  defp moved(socket, _part, false), do: socket

  ## What the person presses

  @impl true
  def handle_event("tab", %{"tab" => tab}, socket) when is_binary(tab) do
    shown = shown_tab(tab, socket.assigns.part_tabs)
    {:noreply, push_patch(socket, to: page_path(socket, %{"tab" => shown}))}
  end

  def handle_event("part_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.part_tabs, key, socket, params)}

  def handle_event("act", %{"act" => act}, socket),
    do:
      {:noreply,
       push_patch(socket,
         to: page_path(socket, %{"act" => Helpers.pick(act, Page.kinds(), "all")})
       )}

  def handle_event("cards_more", _params, socket), do: {:noreply, start_part(socket, :cards_more)}
  def handle_event("made_more", _params, socket), do: {:noreply, start_part(socket, :made_more)}
  def handle_event("acts_more", _params, socket), do: {:noreply, start_part(socket, :acts_more)}

  def handle_event("panel_retry", %{"key" => "person"}, %{assigns: %{head: :failed}} = socket),
    do: {:noreply, start_person(socket)}

  def handle_event("panel_retry", %{"key" => key}, socket) do
    new_socket =
      case Enum.find(Map.keys(@panels), &(Atom.to_string(&1) == key)) do
        nil -> socket
        part -> start_part(socket, part)
      end

    {:noreply, new_socket}
  end

  def handle_event("open_entry", %{"id" => id}, socket) do
    new_socket =
      case Map.get(socket.assigns.acts, id) do
        nil -> socket
        entry -> socket |> assign(:drawer, entry) |> Windows.open(@drawer, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("add_role", _params, %{assigns: %{found: %{person: person}}} = socket)
      when person.master? or person.me? do
    text =
      case person.master? do
        true -> gettext("A master has every role on every site. There is no role to add.")
        false -> gettext("You cannot give yourself a role.")
      end

    {:noreply, Toast.push(socket, :info, text)}
  end

  def handle_event(
        "add_role",
        _params,
        %{assigns: %{found: %{person: %{removed?: true} = person}}} = socket
      ) do
    text =
      gettext("{$name} has no role any more. Give the roles back first.", name: person.name)

    {:noreply, Toast.push(socket, :warn, text)}
  end

  def handle_event("add_role", _params, %{assigns: %{found: %{}}} = socket),
    do: {:noreply, open_add_role(socket)}

  def handle_event("edit_role", %{"id" => id}, %{assigns: %{found: %{} = found}} = socket) do
    new_socket =
      case Enum.find(found.person.roles, &(&1.id == id)) do
        nil ->
          socket

        member ->
          defaults = %{
            site_id: member.site_id || found.site_id,
            user_id: found.person.id,
            project_id: member.project_id,
            fixed_project: true,
            role: to_string(member.role),
            may_answer: member.may_answer,
            raise_to: to_string(member.raise_to || 0)
          }

          title =
            gettext("Role of {$name} in {$project}",
              name: found.person.name,
              project: member.project || gettext("a project")
            )

          open_form(socket, %{title: title, defaults: defaults})
      end

    {:noreply, new_socket}
  end

  def handle_event("remove_role", %{"id" => id}, %{assigns: %{found: %{person: person}}} = socket) do
    new_socket =
      case Enum.find(person.roles, &(&1.id == id)) do
        nil -> socket
        member -> ask_take_role(socket, person, member)
      end

    {:noreply, new_socket}
  end

  def handle_event("full_access", _params, %{assigns: %{found: %{person: person}}} = socket) do
    new_socket =
      case {person.full, CmsAccess.may_change(socket.assigns.current_user, person.user)} do
        {{:automation, _names}, :ok} -> Windows.open(socket, @full_window)
        {{:automation, _names}, {:error, reason}} -> Toast.push(socket, :warn, reason)
        _other -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("take_full", _params, %{assigns: %{found: %{person: person}}} = socket) do
    reader = socket.assigns.current_user

    new_socket =
      with :ok <- CmsAccess.may_change(reader, person.user),
           %{} = user <- CmsAccess.user(person.id),
           {:ok, [_ | _] = ids} <- CmsAccess.take_all(user, reader) do
        socket
        |> assign(:kept?, true)
        |> Windows.close(@full_window)
        |> Toast.push(
          :ok,
          gettext("{$name} no longer holds all of Automation. Give them a role now.",
            name: person.name
          ),
          undo: {:full_back, person.id, ids}
        )
        |> open_add_role()
        |> refresh(now: true)
      else
        {:error, reason} when is_binary(reason) -> Toast.push(socket, :warn, reason)
        {:ok, []} -> Toast.push(socket, :info, gettext("Nothing was there to take."))
        {:error, error} -> Toast.push(socket, :error, refusal(error), ms: 8000)
        nil -> Toast.push(socket, :warn, gettext("This person is not here any more."))
      end

    {:noreply, new_socket}
  end

  def handle_event("remove", _params, %{assigns: %{found: %{person: person}}} = socket) do
    new_socket =
      cond do
        person.owner? ->
          Toast.push(socket, :warn, Removal.owner_text())

        person.me? ->
          Toast.push(socket, :warn, gettext("You cannot remove yourself."))

        true ->
          confirm = [
            title: gettext("Remove {$name} from Automation?", name: person.name),
            body:
              with_last_publisher(
                gettext(
                  "They lose every role here. What they made stays and goes to the first publisher of each project. Their account and their permissions in the CMS are not changed: a permission that opens Automation stays until it is taken on the CMS's Users page."
                ),
                Page.last_publisher_in(socket.assigns.found.members, person.id)
              ),
            tone: :danger,
            confirm_label: gettext("Remove them"),
            reason: [
              label: gettext("Why"),
              placeholder: gettext("They left the team"),
              required: true
            ]
          ]

          Ask.ask(socket, confirm, person, "do_remove", %{"id" => person.id})
      end

    {:noreply, new_socket}
  end

  def handle_event("do_remove", params, %{assigns: %{found: %{} = found}} = socket) do
    user = socket.assigns.current_user
    reason = String.trim(params["reason"] || "")
    input = %{user_id: found.person.id, reason: reason}

    new_socket =
      case Scope.create(Removal, :remove, input, user, found.site_id) do
        {:ok, removal} ->
          socket
          |> Toast.push(
            :ok,
            gettext("{$name} has no role in Automation any more.", name: found.person.name),
            undo: {:give_back, removal.id}
          )
          |> refresh(now: true)

        {:error, error} ->
          Toast.push(socket, :error, refusal(error), ms: 8000)
      end

    {:noreply, new_socket}
  end

  def handle_event("give_back", _params, %{assigns: %{found: %{} = found}} = socket),
    do: {:noreply, give_back(socket, open_removal(found))}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp ask_take_role(socket, person, member) do
    project = member.project || gettext("a project")

    confirm = [
      title: gettext("Take {$name} out of {$project}?", name: person.name, project: project),
      body:
        with_last_publisher(
          gettext("They lose what this role gave them in it at once. What they made stays."),
          socket.assigns.found.members
          |> Enum.filter(&(&1.project_id == member.project_id))
          |> Page.last_publisher_in(person.id)
        ),
      tone: :danger,
      confirm_label: gettext("Take this role away")
    ]

    Ask.ask(socket, confirm, member, &take_role(&1, person.name, member))
  end

  defp with_last_publisher(body, projects) do
    [body, Page.last_publisher_text(projects)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp take_role(socket, name, member) do
    user = socket.assigns.current_user
    project = member.project || gettext("a project")

    ProjectMember
    |> Ash.get(member.id, tenant: member.site_id, authorize?: false, not_found_error?: false)
    |> case do
      {:ok, %ProjectMember{} = record} -> Scope.destroy(record, :remove, user)
      {:ok, nil} -> :gone
      {:error, error} -> {:error, error}
    end
    |> case do
      :ok ->
        socket
        |> assign(:kept?, true)
        |> Toast.push(
          :ok,
          gettext("{$name} has no role in {$project} now.", name: name, project: project),
          undo: {:role_back, name, member}
        )
        |> refresh(now: true)

      :gone ->
        Toast.push(socket, :warn, gettext("This role is not there any more."))

      {:error, error} ->
        Toast.push(socket, :error, refusal(error), ms: 8000)
    end
  end

  # The role as it was, for `:add`. Its ceiling goes back only from someone who may give one
  # (`MishkaAutomation.Resources.Changes.RaiseCeiling`); anyone else gives the role without it.
  defp role_back(member, user) do
    params = Map.take(member, [:project_id, :user_id, :role, :may_answer])

    case member.raise_to != nil and Trust.raiser?(user) do
      true -> Map.put(params, :raise_to, member.raise_to)
      false -> params
    end
  end

  defp open_add_role(%{assigns: %{found: found}} = socket) do
    defaults = %{
      site_id: found.site_id,
      user_id: found.person.id,
      role: "runner",
      may_answer: true
    }

    open_form(socket, %{title: gettext("Add a role"), defaults: defaults})
  end

  defp open_form(socket, form) do
    socket
    |> assign(:form, form)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@window)
  end

  defp open_removal(%{person: person, site_id: site_id}) do
    id = person.id

    Removal
    |> Ash.Query.filter(user_id == ^id and is_nil(given_back_at))
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp give_back(socket, nil),
    do: Toast.push(socket, :warn, gettext("The roles are given back already."))

  defp give_back(socket, removal) do
    user = socket.assigns.current_user

    case Scope.update(removal, :give_back, %{}, user) do
      {:ok, _given} ->
        name = (socket.assigns.found && socket.assigns.found.person.name) || gettext("They")

        socket
        |> Toast.push(:ok, gettext("{$name} has the roles back.", name: name))
        |> refresh(now: true)

      {:error, error} ->
        Toast.push(socket, :error, refusal(error), ms: 8000)
    end
  end

  defp refusal(%Ash.Error.Forbidden{}),
    do: gettext("You may not do this. It needs a full admin of Automation or a master.")

  defp refusal(%{errors: [error | _rest]}), do: MishkaGervaz.Errors.extract_error_message(error)
  defp refusal(_error), do: gettext("It could not be done.")

  @impl true
  # Of the coding agents only a machine shows here, not what its tasks say.
  def handle_info(%Phoenix.Socket.Broadcast{event: event}, socket)
      when event in ~w(task line message),
      do: {:noreply, socket}

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    tell_tab(socket, message)

    case Follows.moves?(message) do
      true -> {:noreply, LivePage.heard_row(socket, message, %{}, &refresh/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(:refresh_due, socket), do: {:noreply, Refresh.due(socket, &read_again/1)}

  def handle_info({:toast_undo, {:full_back, user_id, ids}}, socket) do
    reader = socket.assigns.current_user

    new_socket =
      with %{} = user <- CmsAccess.user(user_id),
           :ok <- CmsAccess.give(user, ids, reader) do
        socket
        |> Windows.close(@window)
        |> assign(:form, nil)
        |> Toast.push(:info, gettext("Given back. They hold all of Automation again."))
        |> refresh(now: true)
      else
        _refused -> Toast.push(socket, :warn, gettext("It could not be given back."))
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %AccessForm{} = saved}, socket) do
    text =
      case socket.assigns.found do
        %{person: person, members: members} -> Page.saved_text(saved, person.name, members)
        nil -> Page.saved_text(saved, gettext("They"), [])
      end

    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:form, nil)
      |> Toast.push(:ok, text, undo: {:access, saved})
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
          |> Toast.push(:info, gettext("Taken back. The role is as it was."))
          |> refresh(now: true)

        {:error, _error} ->
          Toast.push(socket, :warn, gettext("It could not be taken back."))
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:role_back, name, member}}, socket) do
    user = socket.assigns.current_user
    project = member.project || gettext("a project")

    new_socket =
      case Scope.create(ProjectMember, :add, role_back(member, user), user, member.site_id) do
        {:ok, _member} ->
          socket
          |> Toast.push(
            :info,
            gettext("Given back. {$name} has the role in {$project} again.",
              name: name,
              project: project
            )
          )
          |> refresh(now: true)

        {:error, _error} ->
          Toast.push(socket, :warn, gettext("It could not be given back."))
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:give_back, id}}, socket) do
    removal =
      Removal
      |> Ash.Query.filter(id == ^id and is_nil(given_back_at))
      |> Ash.read_one!(
        tenant: socket.assigns.found && socket.assigns.found.site_id,
        authorize?: false
      )

    {:noreply, give_back(socket, removal)}
  end

  # A person whose access a window changes stays on the page when it was their only part in Automation,
  # so its Undo stays on hand.
  def handle_info({:person_window, :open, id}, socket) when is_binary(id),
    do: {:noreply, socket |> assign(:kept?, true) |> Windows.open(id)}

  def handle_info({:person_window, :open, id, :drawer}, socket) when is_binary(id),
    do: {:noreply, Windows.open(socket, id, :drawer)}

  def handle_info({:person_window, :close, id}, socket) when is_binary(id),
    do: {:noreply, Windows.close(socket, id)}

  def handle_info({:person_ask, confirm, fun}, socket) when is_function(fun, 1),
    do: {:noreply, Ask.ask(socket, confirm, nil, fun)}

  def handle_info(message, socket) do
    tell_tab(socket, message)
    {:noreply, socket}
  end

  defp tell_tab(%{assigns: %{part_tabs: tabs, tab: key}}, message) do
    case Enum.find(tabs, &(&1.key == key)) do
      %PageParts.Part{component: component} when component != nil ->
        send_update(component, id: "person-part-" <> key, heard: message)

      _own_or_drawn ->
        :ok
    end
  end

  defp tell_tab(_socket, _message), do: :ok

  ## The page

  @impl true
  def render(%{head: head} = assigns) when head in [:loading, :failed] do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-person-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        title={gettext("Person")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("People"), navigate: Routes.people_path()}
        ]}
      />
      <section
        :if={@head == :loading}
        class="flex flex-col gap-3"
        aria-busy="true"
        aria-label={gettext("Loading")}
        data-testid="person-head-loading"
      >
        <div class="mk-skel h-[86px] rounded-2xl"></div>
        <div class="grid grid-cols-4 gap-3 max-[980px]:grid-cols-2">
          <div :for={_ <- 1..4} class="mk-skel h-[78px] rounded-2xl"></div>
        </div>
      </section>
      <section
        :if={@head == :failed}
        class="rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
        data-testid="person-head-error"
      >
        <Components.list_state
          status={:error}
          title={gettext("This person could not be read")}
          text={gettext("Nothing was changed. Try again in a moment.")}
        >
          <:action>
            <Components.action_button
              phx-click="panel_retry"
              phx-value-key="person"
              data-testid="person-head-retry"
            >
              {gettext("Try again")}
            </Components.action_button>
          </:action>
        </Components.list_state>
      </section>
    </div>
    """
  end

  def render(%{found: nil} = assigns) do
    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-person-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        title={gettext("Not here")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("People"), navigate: Routes.people_path()}
        ]}
      />
      <section
        class="rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
        data-testid="person-not-found"
      >
        <Components.list_state
          status={:empty}
          title={gettext("This person is not here")}
          text={
            RecordSite.why(
              @current_user,
              gettext(
                "Nobody of the sites you read has this address. They may belong to another site."
              )
            )
          }
        >
          <:action>
            <Components.action_button navigate={Routes.people_path()}>
              {gettext("Back to People")}
            </Components.action_button>
          </:action>
        </Components.list_state>
      </section>
    </div>
    """
  end

  def render(assigns) do
    person = assigns.found.person

    assigns =
      assign(assigns,
        person: person,
        tab: shown_tab(assigns.tab, assigns.part_tabs),
        part_context: %{
          actor: assigns.current_user,
          site_id: assigns.found.site_id,
          record: person
        },
        managed: Page.managed(assigns.current_user, assigns.found.members),
        removes?: Roster.owner?(assigns.current_user),
        full_edit: CmsAccess.may_change(assigns.current_user, person.user),
        cms_users?: CmsAccess.opens_users?(assigns.current_user),
        tiles: tiles(person, assigns.found, assigns.answer_time, assigns.current_user),
        usage: Page.usage(person, assigns.usage_days, assigns.current_user),
        bots: assigns.found.bots,
        extras: Page.extras(person),
        cards_path: page_path(assigns, %{"tab" => "overview"}) <> "#person-cards"
      )

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-person-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={(@person.me? && gettext("You")) || @person.name}
        crumbs={crumbs(@person)}
        testid="person-head"
      >
        <:pill>
          <span
            :if={@person.live? and not @person.removed?}
            class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] bg-[#edf7f1] px-[11px] py-1 text-[10.5px] font-bold text-[#177a53]"
            data-testid="person-live"
          >
            <span class="mk-pulse-g h-[7px] w-[7px] rounded-full bg-[#1f9d6b]"></span>
            {gettext("active now")}
          </span>
          <Components.chip :for={tag <- tags(@person)} testid="person-tag">{tag}</Components.chip>
          <Components.site_label :if={@all_sites and @person.site} name={@person.site} />
        </:pill>
        <:sub>
          <span data-testid="person-sub" title={@person[:permission] || nil}>
            {gettext("{$role} · last seen {$seen}", role: @person.role_text, seen: @person.seen)}
          </span>
        </:sub>
        <:actions>
          <Components.action_button
            :if={
              @usage && not @person.removed? && SidebarMenu.opens?(@current_user, "automation.trust")
            }
            icon="coin"
            navigate={MishkaAutomationWeb.Trust.Budgets.Form.path(person: @person.id)}
            data-testid="person-change-budget"
          >
            {gettext("Change the budget")}
          </Components.action_button>
          <Components.action_button
            :if={@managed != [] and may_add?(@person)}
            variant={:primary}
            icon="plus"
            icon_stroke="2.2"
            phx-click="add_role"
            data-testid="person-add-role"
          >
            {gettext("Add a role")}
          </Components.action_button>
          <div data-testid="person-more">
            <RecordPage.more id="person-more" icon_only>
              <button
                type="button"
                role="menuitem"
                phx-click={
                  JS.set_attribute({"hidden", "hidden"}, to: "#person-more-menu")
                  |> JS.patch(@cards_path)
                  |> JS.focus(to: "#person-cards")
                }
                data-testid="person-their-cards"
              >
                {gettext("Cards to answer")}
              </button>
              <button
                :if={@removes? and not @person.removed? and not @person.owner? and not @person.me?}
                type="button"
                role="menuitem"
                phx-click={
                  JS.push("remove") |> JS.set_attribute({"hidden", "hidden"}, to: "#person-more-menu")
                }
                class="text-[#a23a52]!"
                data-testid="person-remove"
              >
                {gettext("Remove from Automation")}
              </button>
            </RecordPage.more>
          </div>
        </:actions>
      </Components.page_head>

      <Parts.gone :if={@person.removed?} name={@person.name} gives_back?={@removes?} />

      <Parts.person_stats tiles={@tiles} />

      <Components.tabs
        options={
          [
            %{value: "overview", label: gettext("Overview")},
            %{
              value: "made",
              label: gettext("Made by them"),
              count: count_or_nil(@made_total || @person.made)
            },
            %{value: "activity", label: gettext("Activity · 30 days"), count: @counts["all"]}
          ] ++ part_options(@part_tabs, @person)
        }
        value={@tab}
        event="tab"
        testid="person-tabs"
      />

      <%!-- Every tab stays in the page, the others hidden, so their streams keep their rows. --%>
      <div
        class={[
          "grid grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)] items-start gap-4 max-[980px]:grid-cols-1",
          @tab != "overview" && "hidden"
        ]}
        data-testid="person-overview"
      >
        <div class="flex min-w-0 flex-col gap-4">
          <Parts.roles_card
            person={@person}
            extras={@extras}
            managed={if(@person.removed?, do: [], else: @managed)}
            may_add?={may_add?(@person)}
            full_edit={@full_edit}
            cms_users?={@cms_users?}
          />
          <Parts.has_to_answer
            cards={@streams.cards}
            shown={@cards_shown}
            more?={@cards_more?}
            loading?={@cards_loading?}
            failed={@failed[:cards]}
            person={@person}
            only_read={@found.only_read}
            answer_time={@answer_time}
          />
        </div>
        <div class="flex min-w-0 flex-col gap-4">
          <Parts.usage usage={@usage} person_id={if(@person.removed?, do: nil, else: @person.id)} />
          <Parts.agent :if={@found.machines} machines={@found.machines} />
          <Parts.bots_of :if={@bots} bots={@bots} />
        </div>
      </div>

      <div class={@tab != "made" && "hidden"}>
        <Parts.made
          workflows={@streams.made}
          shown={@made_shown}
          total={@made_total || 0}
          owned={@person.made}
          more?={@made_more?}
          loading?={@made_loading?}
          failed={@failed[:made]}
          person={@person}
          notes?={SidebarMenu.opens?(@current_user, "automation.knowledge")}
        />
      </div>

      <div class={@tab != "activity" && "hidden"}>
        <Parts.activity
          entries={@streams.entries}
          shown={@acts_shown}
          more?={@acts_more?}
          loading?={@acts_loading?}
          failed={@failed[:acts]}
          kind={@act}
          counts={@counts}
          person={@person}
        />
      </div>

      <div :for={part <- @part_tabs} :if={@tab == part.key} data-testid={"person-part-" <> part.key}>
        <PageParts.part
          part={part}
          id={"person-part-" <> part.key}
          record={@person}
          context={@part_context}
        />
      </div>

      <Windows.drawer
        id="person-drawer"
        title={(@drawer && @drawer.text) || ""}
        sub={(@drawer && "#{@person.name} · #{@drawer.when}") || ""}
        icon={drawer_icon(@drawer)}
        tone={drawer_tone(@drawer)}
        chips={(@drawer && [{:mute, Parts.kind_word(@drawer.kind)}]) || []}
        ui={UIAdapter}
      >
        <div :if={@drawer} class="flex flex-col gap-3" data-testid="person-entry">
          <Components.drawer_section title={gettext("The entry")}>
            <Components.drawer_rows rows={entry_rows(@drawer, @person)} />
          </Components.drawer_section>
          <Components.drawer_note :if={@drawer.note} tone={:mute}>
            {@drawer.note}
          </Components.drawer_note>
          <Components.drawer_note tone={:mute}>
            {gettext("An entry is read from the record it names. It cannot be changed here.")}
          </Components.drawer_note>
        </div>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("person-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@drawer && entry_link(@drawer)}
            variant={:primary}
            navigate={entry_link(@drawer)}
            data-testid="person-entry-open"
          >
            {gettext("Open it")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <.access_window :if={@form} form={@form} round={@form_round} user={@current_user} />
      <.full_window person={@person} />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp crumbs(person) do
    [
      %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
      %{label: gettext("People"), navigate: Routes.people_path()}
      | (person.main_project && [%{label: person.main_project}]) || []
    ]
  end

  defp tags(person) do
    tags =
      [
        person.made > 0 && gettext("Maker"),
        person.approver? && gettext("Approver")
      ]
      |> Enum.filter(& &1)

    case tags do
      [] -> [gettext("No work of their own yet")]
      tags -> tags
    end
  end

  defp part_options(parts, person) do
    for part <- parts do
      %{
        value: part.key,
        label: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label),
        count: PageParts.count(part, person)
      }
    end
  end

  defp count_or_nil(count) when count in [nil, 0], do: nil
  defp count_or_nil(count), do: count

  # A master is no site's user and holds every role; a person never gives themselves one.
  defp may_add?(person), do: not person.master? and not person.me?

  defp tiles(person, found, answer_time, user) do
    spend = Page.spend(person, user)

    [
      %{
        key: "runs",
        label: gettext("Runs started"),
        value: person.runs,
        note:
          gettext("this month, since {$day}",
            day:
              person.site_id
              |> SiteClock.month_start()
              |> Localized.date(:MMMd, time_zone: SiteClock.zone(person.site_id))
          ),
        class: "bg-[#f2f1fc] text-[#4f4bcc]"
      },
      %{
        key: "made",
        label: gettext("Workflows made"),
        value: person.made,
        note: gettext("they own now"),
        class: "bg-[#eef1fb] text-[#3d55b8]"
      },
      %{
        key: "answered",
        label: gettext("Cards answered"),
        value: answered_value(person, found.waiting),
        note: answered_note(person, found.waiting),
        class: "bg-[#fbf1df] text-[#8a5a00]"
      },
      %{
        key: "answer_time",
        label: gettext("Usual answer time"),
        value: Page.duration(answer_time),
        note: gettext("last 30 days"),
        class: "bg-[#edf7f1] text-[#177a53]"
      },
      %{
        key: "spend",
        label: gettext("Spend this month"),
        value: (spend && Page.spent_text(spend)) || "—",
        note: Page.cap_text(spend),
        class: "bg-[#f2f1ec] text-[#5c5a54]"
      }
    ]
  end

  defp answered_value(%{approver?: false, answered: 0}, 0), do: gettext("n/a")
  defp answered_value(person, _waiting), do: person.answered

  # A person whose roles send them no card still answers a card that names them (`user:<id>`).
  defp answered_note(%{approver?: true}, 0), do: gettext("last 7 days · none waits now")

  defp answered_note(%{approver?: true}, waiting),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{last 7 days · 1 card waits now}}\n* {{last 7 days · {$count} cards wait now}}",
        count: waiting
      )

  defp answered_note(_person, 0), do: gettext("no role sends them cards")

  defp answered_note(_person, waiting),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{no role sends them cards · 1 names them}}\n* {{no role sends them cards · {$count} name them}}",
        count: waiting
      )

  defp drawer_icon(%{kind: "card"}), do: "checkc"
  defp drawer_icon(%{kind: "run"}), do: "play"
  defp drawer_icon(_entry), do: "edit"

  defp drawer_tone(%{tone: :ok}), do: :ok
  defp drawer_tone(%{tone: :bad}), do: :danger
  defp drawer_tone(%{tone: :warn}), do: :warn
  defp drawer_tone(%{tone: :info}), do: :info
  defp drawer_tone(_entry), do: :mute

  defp entry_rows(entry, person) do
    [
      {gettext("Who"), (person.me? && gettext("You")) || person.name},
      {gettext("When"), SiteClock.full(entry.at)},
      {gettext("Kind"), Parts.kind_word(entry.kind)},
      {gettext("Entry"), entry.ref}
    ]
  end

  defp entry_link(%{link: {:card, id}}), do: "/admin/dashboard/automation/decisions?card=" <> id
  defp entry_link(%{link: {:workflow, id}}) when is_binary(id), do: Routes.workflow_path(id)
  defp entry_link(%{link: {:run, id}}), do: Routes.run_path(id)
  defp entry_link(_entry), do: nil

  attr(:person, :map, required: true)

  # "Access of X in Automation": what gives them all of it, and Take all of Automation away.
  defp full_window(assigns) do
    assigns =
      assign(assigns,
        names: full_names(assigns.person.full),
        keeps?: CmsAccess.keeps_a_part?(assigns.person.user)
      )

    ~H"""
    <UIAdapter.window
      id="person-full-window"
      icon="shield"
      title={gettext("Access of {$name} in Automation", name: @person.name)}
      sub={gettext("It is a permission of the CMS. It changes at once.")}
      request_close={Windows.ask_close("person-full-window")}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <div
        class="flex flex-col gap-3 text-[12.5px] font-medium text-[#3a382f]"
        data-testid="person-full"
      >
        <p class="m-0">
          {gettext(
            "{$name} holds \"{$permission}\" in the CMS: every part of Automation in every project, every card, and raising levels.",
            name: @person.name,
            permission: @names
          )}
        </p>
        <p class="m-0">
          {gettext(
            "Taking it away leaves them with the roles they hold in projects. Give them a role after it, so they keep what they need."
          )}
        </p>
        <p
          :if={!@keeps?}
          class="m-0 rounded-xl border border-[#f0e1b8] bg-[#fffaf0] px-3 py-2 font-semibold text-[#8a5a00]"
          data-testid="person-full-warn"
        >
          {gettext(
            "They would then hold no permission of any part of Automation, so they could not open Automation. A role given here also gives them the one that opens it."
          )}
        </p>
      </div>
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("Undo is offered for 10 seconds.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close("person-full-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:danger}
          phx-click="take_full"
          data-testid="person-full-take"
        >
          {gettext("Take all of Automation away")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp full_names({:automation, names}), do: Enum.map_join(names, ", ", &PlainWords.permission/1)
  defp full_names(_other), do: ""

  attr(:form, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp access_window(assigns) do
    assigns = assign(assigns, :form_id, "person-access-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="person-access-window"
      icon="users"
      title={@form.title}
      sub={gettext("One role in one project. It takes effect at once.")}
      request_close={Windows.ask_close("person-access-window")}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={AccessForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@form.defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("Undo is offered for 10 seconds.")}
        </span>
        <button
          type="button"
          phx-click={Windows.ask_close("person-access-window")}
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="person-access-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Save the role")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
