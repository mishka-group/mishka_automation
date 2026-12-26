# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Duty do
  @moduledoc """
  The bots on duty, as other pages of Automation show them: "Bots on duty" on the Overview (#27) and the teams'
  boxes on the Control room's live map (#49).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.Bots.Words
  alias MishkaAutomationWeb.Control.Box
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaAutomationWeb.{Routes, SidebarMenu}

  @type t :: %{teams: [map()], numbers: %{atom() => non_neg_integer()}} | nil

  @doc "The first four teams `person` sees, those that work first, and the numbers of their bots; nil for whoever may not open Bots."
  @spec read(map()) :: t()
  def read(person) do
    if SidebarMenu.opens?(person, "automation.bots") and Page.may_read?(person) do
      {teams, all} = Page.duty(person)
      %{teams: teams, numbers: person |> Page.of_bots() |> Map.put(:teams, all)}
    end
  end

  @doc "The line under \"Bots on duty\"."
  @spec line(t()) :: String.t()
  def line(%{numbers: numbers}),
    do:
      gettext("{$teams} teams · {$bots} bots · {$awake} awake now",
        teams: numbers.teams,
        bots: numbers.bots,
        awake: numbers.awake
      )

  ## The live map

  @doc "The boxes of the teams on the live map."
  @spec boxes(t()) :: [Box.t()]
  def boxes(nil), do: [none("-", gettext("Not shown for your role"))]
  def boxes(%{teams: []}), do: [none("0", gettext("no team yet"))]

  def boxes(%{teams: teams, numbers: %{teams: all}}) do
    shown = Enum.map(teams, &box/1)

    case all - length(teams) do
      more when more > 0 ->
        shown ++ [%{none("", gettext("{$count} more", count: more)) | more: true}]

      _all_shown ->
        shown
    end
  end

  defp none(number, words),
    do: %Box{
      id: "teams",
      col: 2,
      grp: gettext("Teams"),
      kind: gettext("Team"),
      name: gettext("Teams"),
      n: number,
      sub: words,
      state: :idle,
      note: gettext("Bots that work together under one lead."),
      href: Routes.bots_path(),
      opens: gettext("the bots")
    }

  defp box(%{numbers: numbers} = team) do
    stands = Page.team_state(team)

    %Box{
      id: "team:" <> team.id,
      col: 2,
      grp: gettext("Teams"),
      kind: gettext("Team"),
      name: team.name,
      n: OverviewParts.number(numbers.mail),
      sub: Words.team(stands).label,
      state: state(stands, numbers),
      held?: stands == :held,
      live: stands == :on_duty and numbers.working > 0,
      note: team.job,
      minis: Enum.map(team.bots, &mini/1),
      rows: [
        {gettext("Open mail"), OverviewParts.number(numbers.mail)},
        {gettext("Working on"), OverviewParts.number(numbers.working)},
        {gettext("Waiting for a person"), OverviewParts.number(numbers.person)},
        {gettext("Answered today"), OverviewParts.number(numbers.done_today)}
      ],
      href: Routes.team_path(team.id),
      opens: gettext("its page")
    }
  end

  defp state(:held, _numbers), do: :pause
  defp state(_stands, %{person: person}) when person > 0, do: :wait
  defp state(_stands, %{working: working}) when working > 0, do: :run
  defp state(:on_duty, _numbers), do: :ok
  defp state(_new, _numbers), do: :idle

  defp mini(%{state: :awake}), do: :awake
  defp mini(%{state: state}) when state in [:held, :paused], do: :held
  defp mini(_asleep), do: :asleep

  @doc "The lines from the teams on the live map: to the budget they spend from."
  @spec links(t()) :: [map()]
  def links(%{teams: teams}) do
    for team <- teams do
      held? = Enum.any?(team.numbers.budgets, &(&1.state == :held))
      %{a: "team:" <> team.id, b: "budget", tone: if(held?, do: :warn, else: :idle)}
    end
  end

  def links(nil), do: []
end
