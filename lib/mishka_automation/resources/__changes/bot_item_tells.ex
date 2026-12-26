# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemTells do
  @moduledoc """
  `MishkaAutomation.BotItem :tell_step`: tells the waiting step that the item it gave ended
  (`MishkaAutomation.Engine.Outside.done/3`). A run that has not written down yet that it waits is told by the next
  minute's sweep.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Engine.Outside

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, item ->
      Outside.done(item.site_id, item.id)
      {:ok, item}
    end)
  end
end
