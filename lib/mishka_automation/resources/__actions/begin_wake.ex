# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.BeginWake do
  @moduledoc "`MishkaAutomation.BotItem`'s `:begin`, a job of its own: `MishkaAutomation.Bots.Wakes.begin/1`."

  use Ash.Resource.ManualUpdate

  alias MishkaAutomation.Bots.Wakes

  @impl true
  def update(changeset, _opts, _context), do: Wakes.begin(changeset.data)
end
