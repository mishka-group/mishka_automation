# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BotTeamLead do
  @moduledoc "The lead of a team of bots is one of its bots that is not archived (`MishkaAutomation.BotTeam`)."

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Bot

  require Ash.Query

  @impl true
  def validate(%{data: team} = changeset, _opts, _context) do
    lead_id = Changeset.get_attribute(changeset, :lead_id)

    case Changeset.changing_attribute?(changeset, :lead_id) and not one_of?(lead_id, team) do
      true -> {:error, field: :lead_id, message: gettext("Pick a bot of this team.")}
      false -> :ok
    end
  end

  # A team takes no work without a lead, so none is chosen only by archiving or moving it.
  defp one_of?(nil, _team), do: false

  defp one_of?(lead_id, team) do
    Bot
    |> Ash.Query.filter(id == ^lead_id and team_id == ^team.id and is_nil(archived_at))
    |> Ash.exists?(tenant: team.site_id, authorize?: false)
  end
end
