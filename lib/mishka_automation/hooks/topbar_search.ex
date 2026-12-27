# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TopbarSearch do
  @moduledoc """
  What the admin top bar's search finds in Automation (#75), answered on the core's
  `"topbar:search"` event (`MishkaCmsCore.Layouts.TopbarSearch`): the pages of Automation by their
  name, workflows by their name, the decision cards waiting for the person by their words or their
  workflow's name, a run by its number (`48214`, `#48,214`), and people by their name, address or
  role. A row opens its page.

  Each group is read only when the person may open its page (the gate `MishkaAutomationWeb.SidebarMenu`
  declares for it), as that page reads it: a site's person their own site only, a master every
  site, the cards only those the person may answer. One query a group, at most eight rows; the run
  group asks nothing unless the words are a number, and the pages group asks nothing at all.

  On an Automation page the box says what it searches: "Search workflows, people, cards and runs…".
  """

  use MishkaInstaller.Event.Hook, event: "topbar:search", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.People
  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.{Run, Scope, Wait, Workflow}
  alias MishkaAutomation.Run.Helpers, as: RunHelpers
  alias MishkaAutomationWeb.{Routes, SidebarMenu}

  @root "/admin/dashboard/automation"
  @rows 8

  @impl true
  def call(%{query: "", placeholder: nil, current_path: @root <> _rest} = data),
    do: {:reply, %{data | placeholder: gettext("Search workflows, people, cards and runs…")}}

  def call(%{query: query, groups: groups, current_user: user} = data)
      when is_binary(query) and query != "" and is_map(user),
      do: {:reply, %{data | groups: groups ++ groups(query, user)}}

  def call(data), do: {:reply, data}

  @doc """
  The groups that answer `query` for `user`, each one only when `user` may open its page; a group
  with no row is left for the core to drop.
  """
  @spec groups(String.t(), map()) :: [map()]
  def groups(query, user) do
    [
      {"automation.overview", "automation-pages", gettext("Automation pages"), &pages/2},
      {"automation.workflows", "automation-workflows", gettext("Workflows"), &workflows/2},
      {"automation.decisions", "automation-cards", gettext("Decision cards"), &cards/2},
      {"automation.runs", "automation-runs", gettext("Runs"), &runs/2},
      {"automation.people", "automation-people", gettext("People"), &people/2}
    ]
    |> Enum.filter(fn {page, _id, _label, _read} -> SidebarMenu.opens?(user, page) end)
    |> Enum.with_index()
    |> Enum.map(fn {{_page, id, label, read}, index} ->
      %{id: id, label: label, rows: read.(query, user), priority: 40 + index}
    end)
  end

  defp pages(query, user) do
    text = String.downcase(query)

    for %{nav: nav, key: key, label: label, path: path} <- SidebarMenu.items(),
        nav != false and key != "automation",
        name = Gettext.gettext(MishkaCmsCore.Gettext, label),
        String.contains?(String.downcase(name), text),
        SidebarMenu.opens?(user, key) do
      %{title: name, detail: gettext("Automation"), link: path, icon: "hero-bolt"}
    end
  end

  defp workflows(query, user) do
    Workflow
    |> Ash.Query.filter(listed and contains(string_downcase(name), ^lower(query)))
    |> Ash.Query.sort(updated_at: :desc, id: :asc)
    |> Ash.Query.limit(@rows)
    |> read(Scope.master?(user), user)
    |> Enum.map(
      &%{
        title: &1.name,
        link: Routes.workflow_path(&1.id),
        icon: "hero-arrow-path-rounded-square"
      }
    )
  end

  defp cards(query, user) do
    like = lower(query)

    args = Audience.args(user)

    # The prompt of a card that asks to share a note says the note's title, so only who reads the
    # card finds it by that. An agent's says its tool, which every reader of the card is told.
    Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, actor: user, tenant: user.site_id)
    |> Ash.Query.filter(
      contains(string_downcase(workflow.name), ^like) or
        (contains(fragment("lower(coalesce(?->>'prompt', ''))", decision), ^like) and
           (purpose != :share or
              hub_lock(person_id: ^args.person_id, person_site_id: ^args.person_site_id) == :none))
    )
    |> Ash.Query.load(workflow: [:name])
    |> Ash.Query.limit(@rows)
    |> Ash.read()
    |> rows()
    |> Enum.map(&card_row/1)
  end

  defp card_row(card) do
    workflow = card.workflow && card.workflow.name

    %{
      title: (card.decision || %{})["prompt"] || workflow || gettext("A decision card"),
      detail: workflow,
      link: Routes.decisions_path(card.id),
      icon: "hero-hand-raised"
    }
  end

  defp runs(query, user) do
    case RunHelpers.run_number(String.trim(query)) do
      nil ->
        []

      number ->
        Run
        |> Ash.Query.filter(number == ^number)
        |> Ash.Query.load(workflow: [:name])
        |> Ash.Query.limit(@rows)
        |> read(Scope.master?(user), user)
        |> Enum.map(
          &%{
            title: gettext("Run \#{$number}", number: &1.number),
            detail: &1.workflow.name,
            link: Routes.run_path(&1.id),
            icon: "hero-play"
          }
        )
    end
  end

  defp people(query, user) do
    user.site_id
    |> Roster.page(%{q: query, reader: user}, 0, @rows)
    |> Map.fetch!(:people)
    |> Enum.map(
      &%{
        title: People.shown(&1, user),
        detail: address(&1, user),
        link: Routes.person_path(&1.id),
        icon: "hero-user"
      }
    )
  end

  # A master's address is said to who may read it alone, as their name is.
  defp address(%{site_id: nil, id: id} = master, %{id: reader} = user) do
    if id == reader or People.may_read_masters?(user), do: People.address(master)
  end

  defp address(person, _user), do: People.address(person)

  defp read(query, true, user), do: query |> Ash.read(action: :read_any, actor: user) |> rows()

  defp read(query, false, user),
    do: query |> Ash.read(actor: user, tenant: user.site_id) |> rows()

  defp rows({:ok, rows}), do: rows
  defp rows({:error, _refused}), do: []

  defp lower(query), do: query |> String.trim() |> String.downcase()
end
