# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.FollowLevel do
  @moduledoc """
  `MishkaAutomation.Bot`'s `:follow_level` (`:level_changed`, inside the change it hears of): the bot that runs as that
  workflow works at its level (`MishkaAutomation.Bots.Levels.follow/2`).
  """

  use Ash.Resource.Actions.Implementation

  alias MishkaAutomation.Bots.Levels

  @impl true
  def run(%{arguments: %{signal: moved}, tenant: site_id}, _opts, _context)
      when is_binary(site_id),
      do: Levels.follow(moved, site_id)

  def run(_input, _opts, _context), do: :ok
end
