# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.Heard do
  @moduledoc """
  What the changes People heard move, gathered (`add/2`) until the page reads again
  (`MishkaAutomationWeb.Live.Refresh`), so it reads only that (`read/2`):

  | A change of | Moves |
  |---|---|
  | a run started | its person's row, and the scale of the run bars |
  | a decision card | the row of whoever it waits or waited for, and of who answered it |
  | a workflow | the rows of its owner, of the owner before, and of who changed it |
  | a role | its person's row, and whether the reader may give a role |
  | an account of the site, its CMS permissions included | as a role |
  | a project | the rows of its people, and the choices of the project select |
  | a removal, a budget, a call's cost | its person's row |
  | an agent key or sign-in, a person put on an MCP | the row of whom it acts as or names |
  | a bot | the rows of its owner and of the owner before |
  | a note of Knowledge | the row of whoever added it |

  Who may come to the list by it, by a role, a permission, a workflow that is theirs now or, for a
  master, their act on the site, slides in first when the list as it is narrowed holds them
  (`come`); of anyone else only a row the table shows is read again.

  ## Queries of a read

  At most one each: whom the cards and projects move (`MishkaAutomation.People.Roster.moved_by/3`),
  the projects, the scale and the reader's right to give a role. A run started, the most common
  change, is one; the rows themselves are the table's read.
  """

  alias MishkaAutomation.{
    Bot,
    Budget,
    HubClient,
    HubMcpPerson,
    KnowledgeNote,
    Project,
    ProjectMember,
    Removal,
    Run,
    Usage,
    Wait,
    Workflow
  }

  alias MishkaAutomation.People.Roster
  alias MishkaAutomationWeb.People.Page
  alias MishkaCmsCore.Accounts.AdminSite

  @parts [:people, :come, :cards, :projects, :read]

  @typedoc "The ids of what changed, and which parts of the page to read again."
  @type t :: %{
          people: MapSet.t(String.t()),
          come: MapSet.t(String.t()),
          cards: MapSet.t(String.t()),
          projects: MapSet.t(String.t()),
          read: MapSet.t(:projects | :max_runs | :manager?)
        }

  @doc "Nothing heard."
  @spec none() :: t()
  def none, do: Map.new(@parts, &{&1, MapSet.new()})

  @doc "`heard` with what the broadcast `message` moves."
  @spec add(t(), Phoenix.Socket.Broadcast.t()) :: t()
  def add(heard, %{payload: %Ash.Notifier.Notification{} = notification}),
    do: heard |> gather(moves(notification)) |> gather(master(notification.actor))

  def add(heard, %{payload: %{user_id: id}}), do: gather(heard, come: [id], read: [:manager?])
  def add(heard, _message), do: heard

  defp gather(heard, moves),
    do: Enum.reduce(moves, heard, fn {key, ids}, all -> Map.update!(all, key, &put(&1, ids)) end)

  defp put(set, ids), do: ids |> Enum.reject(&is_nil/1) |> Enum.into(set)

  defp moves(%{resource: Run, action: %{type: :update}}), do: []

  defp moves(%{resource: Run, data: run}), do: [people: [run.started_by_id], read: [:max_runs]]

  defp moves(%{resource: Wait, data: %{kind: :decision} = card}),
    do: [cards: [card.id], people: [card.answered_by_id]]

  defp moves(%{resource: Workflow, data: %{owner_id: owner_id}} = notification) do
    people = [owner_id, before(notification, :owner_id), id(notification.actor)]

    case before(notification, :owner_id) do
      ^owner_id -> [people: people]
      _other -> [people: people, come: [owner_id]]
    end
  end

  defp moves(%{resource: ProjectMember, action: %{type: :destroy}, data: member}),
    do: [people: [member.user_id], read: [:manager?]]

  defp moves(%{resource: ProjectMember, data: member}),
    do: [come: [member.user_id], read: [:manager?]]

  defp moves(%{resource: Project, data: project}),
    do: [projects: [project.id], read: [:projects]]

  defp moves(%{resource: Removal, data: removal}), do: [people: [removal.user_id]]
  defp moves(%{resource: Usage, data: usage}), do: [people: [usage.person_id]]

  defp moves(%{resource: Budget, data: %{scope: :person} = budget}),
    do: [people: [budget.scope_id]]

  defp moves(%{resource: resource, data: %{user_id: id}})
       when resource in [HubClient, HubMcpPerson],
       do: [come: [id]]

  defp moves(%{resource: Bot, data: bot} = notification),
    do: [people: [bot.owner_id, before(notification, :owner_id)]]

  defp moves(%{resource: KnowledgeNote, data: note}), do: [people: [note.added_by_id]]
  defp moves(_other), do: []

  defp master(actor), do: if(AdminSite.master?(actor), do: [come: [actor.id]], else: [])

  defp before(%{changeset: %{data: %{} = data}}, field), do: Map.get(data, field)
  defp before(_notification, _field), do: nil

  defp id(%{id: id}), do: id
  defp id(_nobody), do: nil

  @doc """
  Reads, as `user`, what `heard` moves: the parts of the page (`projects`, `max_runs` and
  `manager?`, each only when it moved) as a map of its assigns, with the ids of the rows to read
  again (`people`) and of those to add when they are not shown (`come`).
  """
  @spec read(t(), map()) :: %{assigns: map(), people: [String.t()], come: [String.t()]}
  def read(heard, user) do
    site_id = Page.site_id(user)
    moved = Roster.moved_by(site_id, Enum.to_list(heard.cards), Enum.to_list(heard.projects))

    %{
      assigns: Map.new(heard.read, &{&1, part(&1, user, site_id)}),
      people: moved |> Enum.into(heard.people) |> Enum.to_list(),
      come: Enum.to_list(heard.come)
    }
  end

  defp part(:projects, user, _site_id), do: Page.projects(user)
  defp part(:max_runs, _user, site_id), do: Roster.max_runs(site_id)
  defp part(:manager?, user, _site_id), do: Page.manager?(user)
end
