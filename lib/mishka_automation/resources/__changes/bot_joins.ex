# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotJoins do
  @moduledoc """
  A bot that goes to a team, or out of one, in one transaction: it works at the team's level at most, what
  waits for it is in the new team's mailbox, and its workflow stands as the team does
  (`MishkaAutomation.Bots.Teams.joined/2`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Body, Teams}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.before_action(&leveled/1)
    |> Changeset.after_action(fn _changeset, bot ->
      with {:ok, _workflow} <- Body.keep(bot, context.actor),
           :ok <- Teams.joined(bot, context.actor),
           do: {:ok, bot}
    end)
  end

  @doc "The changeset of a bot whose level is not above its team's."
  @spec leveled(Changeset.t()) :: Changeset.t()
  def leveled(changeset) do
    team = Teams.get(Changeset.get_attribute(changeset, :team_id), changeset.tenant)

    case team do
      %{level: most} ->
        level = min(Changeset.get_attribute(changeset, :level), most)
        Changeset.force_change_attribute(changeset, :level, level)

      nil ->
        changeset
    end
  end
end
