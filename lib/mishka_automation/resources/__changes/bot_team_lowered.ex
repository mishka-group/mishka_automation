# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotTeamLowered do
  @moduledoc """
  Lowers a `MishkaAutomation.BotTeam` to `level` at once, and every bot of it that works above that
  (`MishkaAutomation.Bots.Levels.lower/3`), in one transaction. Never raises it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Levels

  @impl true
  def change(%{data: %{level: now}} = changeset, _opts, %{actor: person}) do
    case Changeset.get_argument(changeset, :level) do
      level when is_integer(level) and level < now ->
        changeset
        |> Changeset.force_change_attribute(:level, level)
        |> Changeset.after_action(&bots_too(&1, &2, person))

      _not_lower ->
        Changeset.add_error(changeset,
          field: :level,
          message:
            plain("default", gettext_noop("Pick a level below {$level}, where it stands now."),
              level: now
            )
        )
    end
  end

  defp bots_too(%{arguments: %{why: why}}, team, person) do
    with :ok <- Levels.lower(team, why, person), do: {:ok, team}
  end
end
