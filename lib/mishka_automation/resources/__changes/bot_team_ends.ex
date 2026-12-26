# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotTeamEnds do
  @moduledoc """
  What ends with an archived `MishkaAutomation.BotTeam`, in its own transaction, as the person chose: the open
  items of its mailbox are told, go to another team's lead or close; then its bots go on alone or are archived; and its
  budget goes (`MishkaAutomation.Bots.Teams.ended/3`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Teams

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.before_action(&picked/1)
    |> Changeset.after_action(&ended(&1, &2, context.actor))
  end

  # A team to move the mail to takes work: it is of this site, goes on, and has a lead.
  defp picked(%{data: team, arguments: %{mail: :move} = given} = changeset) do
    case Teams.lead_of(given[:to_team_id], team.site_id) do
      lead_id when is_binary(lead_id) and lead_id != team.lead_id ->
        changeset

      _none ->
        Changeset.add_error(changeset,
          field: :to_team_id,
          message: gettext("Pick another team that has a lead.")
        )
    end
  end

  defp picked(changeset), do: changeset

  defp ended(%{arguments: given}, team, person) do
    with :ok <- Teams.ended(team, given, person), do: {:ok, team}
  end
end
