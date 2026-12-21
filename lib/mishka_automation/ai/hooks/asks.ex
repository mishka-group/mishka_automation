# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Asks do
  @moduledoc """
  Names `MishkaAutomation.AI.Ask` as the module that answers `MishkaAutomation.ask/1`, on the
  event `"automation:ask"` (#269). A plugin before it may answer for a site itself.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:ask",
    initial: %{depends: [], priority: 50}

  @impl true
  def call(%{asks: nil} = data), do: {:reply, %{data | asks: MishkaAutomation.AI.Ask}}
  def call(data), do: {:reply, data}
end
