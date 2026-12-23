# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.LogSource do
  @moduledoc """
  A test extension adding the source "Shop" to the Control room's log on
  `"automation:event:write"`, for the kinds it writes (`"shop.refund"`), beside two that Automation
  drops: one that takes the runs' own `:run`, and one with no label.
  """

  def call(%{sources: sources} = data) do
    added = [
      %{key: :shop, label: "Shop", icon: "bolt"},
      %{key: :run, label: "Mine"},
      %{key: :nameless}
    ]

    {:reply, %{data | sources: sources ++ added}}
  end
end
