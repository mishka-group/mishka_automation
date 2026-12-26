# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotTeamMade do
  @moduledoc """
  What a new `MishkaAutomation.BotTeam` is made with, in its own transaction, so all of it is there or none:
  its lead, a bot made here (`lead_name`) or one that works on its own now (`lead_id`), its budget of the
  month, and the person who answers for it, its maker when none is given. Its first members and rules come from
  templates (`members`, `from`, `MishkaAutomation.Bots.Templates`); so does what its new lead is told.

  The budget is set with the team, whoever makes it: a bot on its own has none, so a team never spends
  more freely than its maker could let a bot. A change of it asks the budget's own rules.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Teams, Templates}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> owned(context.actor)
    |> Changeset.after_action(&made(&1, &2, context.actor))
  end

  defp owned(changeset, actor) do
    case Changeset.get_attribute(changeset, :owner_id) do
      nil -> Changeset.force_change_attribute(changeset, :owner_id, actor && actor.id)
      _given -> changeset
    end
  end

  defp made(%{arguments: given}, team, person) do
    with {:ok, _budget} <- Teams.budget(team, given, person),
         {:ok, lead} <- Teams.lead(team, given, person),
         :ok <- Templates.join(team, given[:members] || [], given[:from], person),
         do: Teams.led(team, lead)
  end
end
