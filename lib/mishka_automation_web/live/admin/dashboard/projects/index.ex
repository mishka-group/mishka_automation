# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Projects.Index do
  @moduledoc """
  The Projects page at `/admin/dashboard/automation/projects`: every project of the site, or of
  every site for a master on All sites, and where a project is made, renamed, given its people and
  deleted. The design has no page of its own for projects (its People page, #32, gives a person a
  role in one); this is the smallest place the design implies to manage them.

  The page is thin. The list is `MishkaAutomation.Project`'s gervaz table
  (`MishkaAutomation.Resources.Fragments.ProjectAdmin`); its row actions are events of the page:

    * **People** opens the project's drawer, whose cards are the `automation.projects` page's
      `:panel` parts (area `project`), ours first (`MishkaAutomationWeb.Projects.People`);
    * **Rename** opens the project's form on it;
    * **Delete**, shown only while it holds no workflow, asks first and says what goes with it for good
      (`MishkaAutomation.Project.Losses`), read as the window opens. When that is no longer what goes
      once the person says yes, nothing is deleted and the window asks again with what it is now. A
      project with a coding task at work asks nothing: a toast names the task.

  The head's buttons are the page's `:header_action` parts, "New project" ours
  (`MishkaAutomation.Hooks.ProjectsPage`), each pressed through its `handle`. Every write goes
  through the project's own actions as the person on the page, so its policies decide. The table
  follows its projects, their workflows and their people live through its own `realtime`, its
  broadcasts handed to it by `MishkaGervaz.Table.Realtime.attach/1`, so a write here or in another
  tab reads only the rows it touched. The page hears those broadcasts too (`halt: false`): a change
  of the people of the project whose People drawer is open reads the drawer's people again.

  The People drawer opens at once and reads its project after (`MishkaAutomationWeb.PageRead`), a
  skeleton until then; a failed read says so with **Try again**. Rename and Delete say so in a
  toast when the project cannot be read, or is not here any more.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.projects")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{Project, ProjectMember}
  alias MishkaAutomation.Project.{Losses, PeopleForm}
  alias MishkaAutomation.Resources.Validations.NoTaskAtWork
  alias MishkaAutomationWeb.{Components, PageRead, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Projects.People
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, PageParts, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @page MishkaAutomation.Events.projects_page()
  @table "projects-table"
  @window "project-window"
  @drawer "project-drawer"

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    context = %{actor: user, site_id: user.site_id}

    new_socket =
      socket
      |> assign(page_title: gettext("Projects"), context: context)
      |> assign(header_parts: PageParts.all(@page, :header_action, context))
      |> assign(form_round: 0, drawer_round: 0, editing: nil)
      |> assign(opened: nil, opened_id: nil, panels: [])
      |> PageRead.ok(:opened_read)
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round, closed: &closed/2)
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.tables(&MishkaAutomationWeb.Live.none/1, &Function.identity/1,
        halt: false
      )

    {:ok, new_socket}
  end

  @doc false
  def table_id, do: @table

  @doc false
  def window_id, do: @window

  @doc false
  def drawer_id, do: @drawer

  @doc false
  def form_id(assigns), do: "project-form-#{assigns.form_round}"

  @doc "Opens the New project window: the `handle` of the `new` header action."
  @spec open_new(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def open_new(socket, _params) do
    socket
    |> assign(:editing, nil)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@window)
  end

  # A Discard moves `form_round` on; over the People drawer its forms start over too.
  defp closed(%{assigns: %{form_round: now, drawer_round: opened}} = socket, @drawer)
       when now != opened do
    send_update(People, id: panel_id("people"), discarded: true)
    socket
  end

  defp closed(socket, _window), do: socket

  ## What the person presses

  @impl true
  def handle_event("part", %{"kind" => "header_action", "key" => key} = params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event("do_delete", %{"id" => id, "losses" => told}, socket) do
    new_socket =
      with {:ok, project} <- project(socket.assigns, id),
           {:ok, ^told} <- Losses.of(project),
           :ok <- destroy(socket.assigns.current_user, project) do
        Toast.push(socket, :ok, gettext("\"{$name}\" was deleted.", name: project.name))
      else
        {:ok, _others_now} -> ask_delete(socket, id)
        {:error, %Ash.Error.Invalid{} = error} -> Toast.push(socket, :error, refused(error))
        _refused -> Toast.push(socket, :error, gettext("The project could not be deleted."))
      end

    {:noreply, new_socket}
  end

  def handle_event("read_retry", %{"key" => "opened_read"}, socket),
    do: {:noreply, read_opened(socket, socket.assigns.opened_id)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:row_action, "project_people", %{"id" => id}}, socket) do
    panels = PageParts.all(@page, :panel, socket.assigns.context)

    new_socket =
      socket
      |> assign(opened: nil, opened_id: id, panels: panels)
      |> assign(drawer_round: socket.assigns.form_round)
      |> Windows.open(@drawer, :drawer)
      |> read_opened(id)

    {:noreply, new_socket}
  end

  def handle_info({:row_action, "project_rename", %{"id" => id}}, socket) do
    new_socket =
      case project(socket.assigns, id) do
        {:ok, project} ->
          socket
          |> assign(:editing, project)
          |> update(:form_round, &(&1 + 1))
          |> Windows.open(@window)

        {:error, error} ->
          not_read(socket, error)
      end

    {:noreply, new_socket}
  end

  def handle_info({:row_action, "project_delete", %{"id" => id}}, socket),
    do: {:noreply, ask_delete(socket, id)}

  def handle_info({:form_saved, :create, %Project{name: name}}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> update(:form_round, &(&1 + 1))
      |> Toast.push(
        :ok,
        gettext("\"{$name}\" was made. You are its first publisher.", name: name)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :update, %Project{name: name}}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:editing, nil)
      |> update(:form_round, &(&1 + 1))
      |> Toast.push(:ok, gettext("\"{$name}\" was saved.", name: name))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %PeopleForm{added: added}}, socket) do
    send_update(People, id: panel_id("people"), reload: true)

    new_socket =
      Toast.push(
        socket,
        :ok,
        gettext(
          ".input {$count :number}\n.match $count\none {{They have a role in it now.}}\n* {{{$count} people have a role in it now.}}",
          count: added
        )
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :update, %ProjectMember{}}, socket) do
    send_update(People, id: panel_id("people"), reload: true)
    {:noreply, Toast.push(socket, :ok, gettext("The role was saved."))}
  end

  def handle_info({:form_cancelled, Project}, socket),
    do: {:noreply, Windows.close(socket, @window)}

  def handle_info({:projects_ask, confirm, run}, socket),
    do: {:noreply, Ask.ask(socket, confirm, nil, run)}

  def handle_info({:projects_leave_form, form_id, lost, run}, socket) do
    new_socket =
      case Windows.dirty?(socket.assigns, form_id) do
        true -> Ask.discard(socket, lost, run)
        false -> run.(socket)
      end

    {:noreply, new_socket}
  end

  def handle_info({:put_flash, kind, message}, socket),
    do: {:noreply, put_flash(socket, kind, message)}

  def handle_info(
        %Phoenix.Socket.Broadcast{
          payload: %Ash.Notifier.Notification{resource: ProjectMember, data: %{project_id: id}}
        },
        %{assigns: %{opened_id: id}} = socket
      ) do
    send_update(People, id: panel_id("people"), members_changed: true)
    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  ## Deleting one

  defp ask_delete(socket, id) do
    with {:ok, project} <- project(socket.assigns, id),
         nil <- NoTaskAtWork.sentence(project, socket.assigns.current_user),
         {:ok, losses} <- Losses.of(project) do
      confirm = [
        title: gettext("Delete \"{$name}\"?", name: project.name),
        body: delete_said(losses),
        tone: :danger,
        confirm_label: gettext("Delete it")
      ]

      Ask.ask(socket, confirm, project, "do_delete", %{"id" => project.id, "losses" => losses})
    else
      {:error, error} -> not_read(socket, error)
      at_work -> Toast.push(socket, :error, at_work)
    end
  end

  defp delete_said(losses) do
    [
      gettext("It holds no workflow. Its people lose their role in it."),
      Losses.said(losses),
      keep_a_note(losses[:note_count]),
      gettext("This cannot be taken back.")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp keep_a_note(nil), do: nil

  defp keep_a_note(_some),
    do: gettext("A note you want to keep can go to another memory first, on its own page.")

  defp refused(%{errors: [%{field: :id, message: message} | _more]}) when is_binary(message),
    do: message

  defp refused(_error), do: gettext("The project could not be deleted.")

  ## Reading one project

  defp read_opened(socket, id) do
    user = socket.assigns.current_user
    PageRead.start(socket, :opened_read, fn -> project(user, id) end)
  end

  @impl true
  def handle_async(:opened_read, {:ok, {:ok, project}}, socket),
    do: {:noreply, socket |> assign(opened: project) |> PageRead.ok(:opened_read)}

  def handle_async(:opened_read, {:ok, {:error, :not_found}}, socket) do
    new_socket =
      socket
      |> PageRead.ok(:opened_read)
      |> Windows.close(@drawer)
      |> not_read(:not_found)

    {:noreply, new_socket}
  end

  def handle_async(:opened_read, {:ok, {:error, reason}}, socket),
    do: {:noreply, PageRead.failed(socket, :opened_read, __MODULE__, reason)}

  def handle_async(:opened_read, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :opened_read, __MODULE__, reason)}

  defp not_read(socket, :not_found),
    do: Toast.push(socket, :warn, gettext("This project is not here any more."))

  defp not_read(socket, reason) do
    socket
    |> PageRead.failed(:project, __MODULE__, reason)
    |> Toast.push(:error, gettext("The project could not be read. Try again in a moment."))
  end

  defp project(%{current_user: user}, id), do: project(user, id)

  defp project(user, id) do
    Project
    |> Ash.Query.for_read(:read_any, %{}, actor: user)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one()
    |> case do
      {:ok, %Project{} = project} -> {:ok, project}
      {:ok, nil} -> {:error, :not_found}
      {:error, error} -> {:error, error}
    end
  end

  defp destroy(%{site_id: nil} = user, project),
    do: MishkaAutomation.master_destroy_project(project, actor: user)

  defp destroy(user, project),
    do: MishkaAutomation.destroy_project(project, actor: user, tenant: user.site_id)

  @doc false
  def panel_id(key), do: "project-panel-" <> key

  @doc false
  def window_title(nil), do: gettext("New project")
  def window_title(%Project{name: name}), do: gettext("Rename \"{$name}\"", name: name)

  @doc false
  def part_label(part), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)

  @doc false
  def variant(%{key: "new"}), do: :primary
  def variant(%{tone: :danger}), do: :danger
  def variant(_part), do: :secondary
end
