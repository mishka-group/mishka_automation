# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Projects.People do
  @moduledoc """
  The people of one project, the Projects page's own `:panel` part (`people`, area `project`) of
  its drawer: each person with a role in it, what that role allows, whether the project's cards reach
  them and how far they may raise a level, "Change the role", which opens the member's own gervaz
  form under them (`MishkaAutomation.Resources.Fragments.ProjectMemberAdmin`), and Remove, which
  asks first and says when they are the project's only publisher; under
  them "Add people", the gervaz form of `MishkaAutomation.Project.PeopleForm`, which adds many
  people of the site at once, picked in a searchable combobox, each then given its own role.

  A role is given for one project; a person can have a different role in each (#32). What each
  role allows is said beside it. Every change goes through `MishkaAutomation.ProjectMember`'s own
  actions as the person on the page, so its policies decide: managing members takes the project
  area and the publisher role in the project (or all of Automation). A master on All sites
  reads, changes and removes them through the master's actions (`:master_read`,
  `:master_change_role`, `:master_remove`) and adds them through `PeopleForm`'s `:master_add`; a
  site's people through the site's own.

  The page hands the part the project as `record` and `%{actor:, site_id:}` as `context`, and
  `reload: true` after a form saved, which closes a role being changed; `discarded: true` after the
  drawer was closed with Discard, which draws its forms anew; and `members_changed:
  true` when the project's people changed in another tab, which reads them again and keeps a
  form that is open. Removing asks through the page:
  `send(self(), {:projects_ask, confirm, fun})`. So does closing a role form, or opening another, over
  a role that was picked and not saved: `{:projects_leave_form, form_id, lost, fun}`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Project.PeopleForm
  alias MishkaAutomation.ProjectMember
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.People.Page
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaGervaz.Toast

  @doc "The id of the Add people form of `project`, new after each save."
  @spec form_id(map(), non_neg_integer()) :: String.t()
  def form_id(project, round), do: "project-people-form-#{project.id}-#{round}"

  @doc "The id of the Change the role form of `member`."
  @spec role_form_id(map(), non_neg_integer()) :: String.t()
  def role_form_id(member, round), do: "project-role-form-#{member.id}-#{round}"

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0, members: [], editing: nil)}

  @impl true
  def update(%{members_changed: true}, socket), do: {:ok, read(socket)}

  def update(%{editing: member_id}, socket),
    do: {:ok, socket |> forget_role() |> assign(:editing, member_id)}

  def update(%{reload: true}, socket), do: {:ok, socket |> start_over() |> read()}

  def update(%{discarded: true}, socket), do: {:ok, start_over(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, project: assigns.record, actor: assigns.context.actor)
      |> read()

    {:ok, new_socket}
  end

  defp read(%{assigns: %{project: project, actor: actor}} = socket) do
    members =
      ProjectMember
      |> Ash.Query.filter(project_id == ^project.id)
      |> Ash.Query.load([:user_text, user: [:email, :name]])
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(read_opts(actor, project))

    assign(socket, :members, members)
  end

  @impl true
  def handle_event("change_role", %{"member" => id}, %{assigns: %{editing: nil}} = socket),
    do: {:noreply, assign(socket, :editing, id)}

  def handle_event("change_role", %{"member" => id}, %{assigns: assigns} = socket) do
    %{editing: open, round: round, id: part} = assigns
    next = if open == id, do: nil, else: id

    change = fn page ->
      Phoenix.LiveView.send_update(__MODULE__, id: part, editing: next)
      page
    end

    lost = gettext("The role you picked is not saved.")
    send(self(), {:projects_leave_form, role_form_id(%{id: open}, round), lost, change})
    {:noreply, socket}
  end

  def handle_event("remove", %{"member" => id}, socket) do
    case Enum.find(socket.assigns.members, &(&1.id == id)) do
      %ProjectMember{} = member -> {:noreply, ask_remove(socket, member)}
      nil -> {:noreply, socket}
    end
  end

  # Closes a role being changed and draws "Add people" as a new form.
  defp start_over(socket) do
    socket
    |> forget_role()
    |> forget_people()
    |> update(:round, &(&1 + 1))
    |> assign(:editing, nil)
  end

  # A form that is taken off the drawer, not saved, counts no more when the drawer closes.
  defp forget_role(%{assigns: %{editing: nil}} = socket), do: socket

  defp forget_role(%{assigns: %{editing: id, round: round}} = socket),
    do: forget(socket, role_form_id(%{id: id}, round))

  defp forget_people(%{assigns: %{project: project, round: round}} = socket),
    do: forget(socket, form_id(project, round))

  defp forget(socket, form_id) do
    send(self(), {:form_dirty, form_id, false})
    socket
  end

  defp ask_remove(socket, member) do
    project = socket.assigns.project
    person = name(member)
    remove_it = remover(socket.assigns.actor)
    target = {__MODULE__, socket.assigns.id}

    confirm = [
      title: gettext("Take {$person} out of {$project}?", person: person, project: project.name),
      body:
        [
          gettext(
            "They lose what their role gave them in this project at once. What they made stays."
          ),
          Page.last_publisher_text(last_publisher_in(socket.assigns, member))
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" "),
      tone: :danger,
      confirm_label: gettext("Take them out")
    ]

    remove = fn page ->
      case remove_it.(member) do
        :ok -> Toast.send_toast(:ok, gettext("{$person} has no role in it now.", person: person))
        {:error, _error} -> Toast.send_toast(:error, gettext("They could not be taken out."))
      end

      {module, id} = target
      Phoenix.LiveView.send_update(module, id: id, reload: true)
      page
    end

    send(self(), {:projects_ask, confirm, remove})
    socket
  end

  # The project's name when `member` is its only publisher, as `Page.last_publisher_in/2` answers it.
  defp last_publisher_in(%{members: members, project: project}, member) do
    members
    |> Enum.map(
      &%{role: &1.role, user_id: &1.user_id, project_id: project.id, project: project.name}
    )
    |> Page.last_publisher_in(member.user_id)
  end

  defp read_opts(%{site_id: nil} = actor, _project), do: [action: :master_read, actor: actor]
  defp read_opts(actor, project), do: [actor: actor, tenant: project.site_id]

  defp remover(%{site_id: nil} = actor),
    do: &MishkaAutomation.master_remove_member(&1, actor: actor)

  defp remover(actor),
    do: &MishkaAutomation.remove_member(&1, actor: actor, tenant: actor.site_id)

  @doc "The member's name as the reader may see it."
  @spec name(ProjectMember.t()) :: String.t()
  def name(%{user_text: text}) when is_binary(text), do: text
  def name(member), do: WorkflowParts.person_name(member.user)

  @doc "What `role` allows, in one line."
  @spec allows(atom()) :: String.t()
  def allows(role), do: Page.role_name(role) <> " · " <> Page.role_text(role)

  @doc """
  Whether the project's cards reach `member` through their role, and how far a publisher may raise a
  workflow of it, each in one line.
  """
  @spec besides(ProjectMember.t()) :: [String.t()]
  def besides(member), do: Enum.reject([cards(member), raises(member)], &is_nil/1)

  defp cards(member) do
    case Roster.answers?(member) do
      true -> gettext("May answer the project's decision cards")
      false -> gettext("Cards of this project reach them only when a card names them")
    end
  end

  defp raises(%{role: :publisher, raise_to: nil}), do: gettext("Cannot raise a level")

  defp raises(%{role: :publisher, raise_to: level}),
    do: gettext("May raise a workflow up to level {$level}", level: level)

  defp raises(_member), do: nil

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="project-people-part">
      <p class="m-0 text-xs font-medium text-[#6f6d68]">
        {gettext("A role is given for one project. A person can have a different role in each.")}
      </p>

      <ul :if={@members != []} class="m-0 flex list-none flex-col gap-2 p-0">
        <li
          :for={member <- @members}
          class="flex flex-col gap-2.5 rounded-[12px] border border-[#ecebe6] bg-white px-3 py-2.5"
          data-testid="project-member"
          data-member={member.id}
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <Components.glyph name="user" size={15} />
            <span class="flex min-w-0 flex-[1_1_160px] flex-col">
              <span class="truncate text-[12.5px] font-bold text-[#17161a]">
                {name(member)}
              </span>
              <span class="text-[11.5px] font-medium text-[#6f6d68]" data-testid="project-member-role">
                {allows(member.role)}
              </span>
              <span
                class="text-[11.5px] font-medium text-[#6f6d68]"
                data-testid="project-member-besides"
              >
                {Enum.join(besides(member), " · ")}
              </span>
            </span>
            <Components.action_button
              phx-click="change_role"
              phx-value-member={member.id}
              phx-target={@myself}
              data-testid="project-member-change"
            >
              {if @editing == member.id, do: gettext("Close"), else: gettext("Change the role")}
            </Components.action_button>
            <button
              type="button"
              phx-click="remove"
              phx-value-member={member.id}
              phx-target={@myself}
              title={gettext("Take them out")}
              data-testid="project-member-remove"
              class="mk-b2 flex h-[30px] w-[30px] items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] text-[#c0473d]"
            >
              <Components.glyph name="trash" size={14} />
              <span class="sr-only">{gettext("Take them out")}</span>
            </button>
          </div>
          <div
            :if={@editing == member.id}
            class="[&_[data-role=gervaz-form-submit]]:!static [&_[data-role=gervaz-form-submit]]:!mx-0 [&_[data-role=gervaz-form-submit]]:!mt-3 [&_[data-role=gervaz-form-submit]]:!border-0 [&_[data-role=gervaz-form-submit]]:!bg-transparent [&_[data-role=gervaz-form-submit]]:!p-0 [&_[data-role=gervaz-form-submit]]:after:!hidden"
            data-testid="project-member-role-form"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={role_form_id(member, @round)}
              resource={ProjectMember}
              current_user={@actor}
              record_id={member.id}
              notify_dirty
            />
          </div>
        </li>
      </ul>
      <p :if={@members == []} class="m-0 text-xs font-semibold text-[#6f6d68]">
        {gettext("Nobody has a role in it yet.")}
      </p>

      <section class="rounded-[14px] border border-[#ecebe6] bg-[#faf9f6] p-3.5">
        <h3 class="mt-0 mb-2 text-[12.5px] font-bold text-[#17161a]">{gettext("Add people")}</h3>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={form_id(@project, @round)}
          resource={PeopleForm}
          current_user={@actor}
          notify_dirty
          defaults={%{project_id: @project.id, site_id: @project.site_id, role: "runner"}}
        />
      </section>
    </div>
    """
  end
end
