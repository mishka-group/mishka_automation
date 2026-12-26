# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotItemSwept do
  @moduledoc """
  Before a `MishkaAutomation.BotItem` whose writer asked to be forgotten is deleted, what its wake held is emptied
  once more (`MishkaAutomation.Bots.Forget.swept/1`).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Bots.Forget

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      :ok = Forget.swept(changeset.data)
      changeset
    end)
  end
end
