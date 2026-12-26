# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemArrives do
  @moduledoc """
  What a new `MishkaAutomation.BotItem` is filed under: the team its bot is in, and its talk, which is the
  writer's own with that bot when none is named. In a talk a person took over
  (`MishkaAutomation.BotTalk`) it waits for that person, who is told, and the talk's hours begin again.
  A team that is held and says so tells the writer that it takes longer.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Mail

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.before_action(&filed/1)
    |> Changeset.after_action(fn _changeset, item ->
      Mail.arrived(item)
      {:ok, item}
    end)
  end

  defp filed(changeset) do
    changeset =
      Changeset.force_change_attributes(changeset, %{
        team_id: Mail.team_of(Changeset.get_attribute(changeset, :bot_id), changeset.tenant),
        talk: Changeset.get_attribute(changeset, :talk) || own(changeset)
      })

    case Mail.taken_over(
           Changeset.get_attribute(changeset, :bot_id),
           Changeset.get_attribute(changeset, :talk),
           changeset.tenant
         ) do
      nil -> changeset
      _talk -> Changeset.force_change_attribute(changeset, :state, :person)
    end
  end

  defp own(changeset) do
    case Changeset.get_attribute(changeset, :from_id) do
      nil -> nil
      id -> "person:" <> id
    end
  end
end
