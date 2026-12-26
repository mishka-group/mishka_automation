# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotTeamStands do
  @moduledoc """
  After a hold on a team of bots was put on or lifted (`MishkaAutomation.BotHold`), in the same transaction: the
  workflow of each of its bots is paused or goes on, as the bot now stands
  (`MishkaAutomation.Bots.Body.stand/2`), and once no hold is left its bots take what waited
  (`MishkaAutomation.Bots.Teams.stand/2`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Bots.Teams

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, hold ->
      with :ok <- Teams.stand(hold, context.actor), do: {:ok, hold}
    end)
  end
end
