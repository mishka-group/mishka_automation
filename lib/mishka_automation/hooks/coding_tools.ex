# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingTools do
  @moduledoc """
  The tools of the MCP hub a coding agent works with (#40, #71), on `"hub:tools"`, in the group
  `dev`:

    * `machines.pair`: ties the machine the agent runs on to it, with the code of the page Coding
      agents (`MishkaAutomation.CodingMachine :pair_agent`). It gives the agent nothing it could not
      do before, so it runs alone.
  """

  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 12}

  alias MishkaAutomation.CodingMachine

  @impl true
  def call(data), do: {:reply, Map.update(data, :tools, tools(), &(&1 ++ tools()))}

  @doc "The tools this plugin adds."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "machines.pair",
        resource: CodingMachine,
        action: :pair_agent,
        group: "dev",
        default: :alone,
        needs: CodingMachine.readers(),
        summary:
          "Pairs the machine you run on with the code a person made on the page Coding agents. Do it once."
      }
    ]
end
