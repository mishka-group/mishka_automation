# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BotNotLead do
  @moduledoc "A bot that leads a team stays in it and is not archived until the team has another lead (`MishkaAutomation.BotTeam`)."

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.BotTeam

  require Ash.Query

  @impl true
  def validate(%{data: %{team_id: nil}}, _opts, _context), do: :ok

  def validate(%{data: bot} = changeset, _opts, _context) do
    leads? =
      changeset.context[:team_ends] != true and
        BotTeam
        |> Ash.Query.filter(id == ^bot.team_id and lead_id == ^bot.id and is_nil(archived_at))
        |> Ash.exists?(tenant: bot.site_id, authorize?: false)

    case leads? do
      true ->
        {:error,
         field: :team_id, message: gettext("It leads its team. Give the team another lead first.")}

      false ->
        :ok
    end
  end
end
