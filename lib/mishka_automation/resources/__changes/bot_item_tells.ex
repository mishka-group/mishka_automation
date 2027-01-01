# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemTells do
  @moduledoc """
  `MishkaAutomation.BotItem :tell_step`: tells the waiting step that the item it gave ended
  (`MishkaAutomation.Engine.Outside.done/3`). A run that has not written down yet that it waits is told by the next
  minute's sweep. What the team read from outside the site meanwhile goes with it as a mark
  (`MishkaAutomation.Guard.Words`), so the step's answer has it.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Outside
  alias MishkaAutomation.Guard.Words

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, item ->
      Outside.done(item.site_id, item.id, Words.beside(%{}, touched(item)))
      {:ok, item}
    end)
  end

  defp touched(%{read_outside: true}), do: [Words.mark("team.give")]
  defp touched(_as_given), do: []
end
