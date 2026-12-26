# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.BotHandoff do
  @moduledoc """
  The two jobs of what a bot handed on (`MishkaAutomation.Bots.Handoffs`), each of one `MishkaAutomation.BotItem`:
  `do: :gather` when its parts came back, `do: :left_over` when the item it is a part of goes on without it.
  """

  use Ash.Resource.ManualUpdate

  alias MishkaAutomation.Bots.Handoffs

  @impl true
  def update(%{data: item}, opts, _context) do
    case opts[:do] do
      :gather -> Handoffs.gather(item)
      :left_over -> Handoffs.left_over(item)
    end
  end
end
