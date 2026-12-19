# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.PeopleTile do
  @moduledoc """
  A test extension adding a number to the top of People on `"automation:people:tiles"`: how many
  cards wait on the site, as its own tile, and a tile with no label, which Automation drops.
  """

  def call(%{numbers: numbers, tiles: tiles} = data),
    do:
      {:reply,
       %{
         data
         | tiles:
             tiles ++
               [
                 %{key: "probe.cards", label: "Probe cards", value: numbers.waiting},
                 %{key: "probe.broken", value: 1}
               ]
       }}
end
