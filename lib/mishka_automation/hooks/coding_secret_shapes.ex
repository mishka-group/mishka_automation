# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingSecretShapes do
  @moduledoc """
  Tells the core what a runner's key starts with (`MishkaAutomation.Coding.Machines.Code.lead/0`),
  on `"agent:secret_shapes"`, so an agent that pastes one into an argument of the hub leaves no live
  key in a receipt or the call log.
  """

  use MishkaInstaller.Event.Hook, event: "agent:secret_shapes", initial: %{priority: 51}

  alias MishkaAutomation.Coding.Machines.Code

  @impl true
  def call(%{leads: leads} = data) when is_list(leads),
    do: {:reply, %{data | leads: leads ++ [Code.lead()]}}

  def call(data), do: {:reply, data}
end
