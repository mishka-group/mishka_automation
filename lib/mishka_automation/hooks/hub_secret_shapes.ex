# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubSecretShapes do
  @moduledoc """
  Tells the core what an MCP hub access key starts with, on `"agent:secret_shapes"`
  (`MishkaCmsCore.Agent.SecretShapes`): `mhub_` (`MishkaAutomation.Hub.Key.lead/0`), and `mtask_`
  the token of a coding task (`MishkaAutomation.Coding.Dispatch.Token.lead/0`). A value that
  starts with one is then never kept in a receipt or the hub's call log (`MishkaAutomation.HubCall`,
  `MishkaAutomation.Hub.OpenLog`), whatever the argument is called, so an agent that pastes a key
  into a `title` stores no live key.
  """

  use MishkaInstaller.Event.Hook, event: "agent:secret_shapes", initial: %{priority: 50}

  alias MishkaAutomation.Coding.Dispatch.Token
  alias MishkaAutomation.Hub.Key

  @impl true
  def call(%{leads: leads} = data) when is_list(leads),
    do: {:reply, %{data | leads: leads ++ [Key.lead(), Token.lead()]}}

  def call(data), do: {:reply, data}
end
