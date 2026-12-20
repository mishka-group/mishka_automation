# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgeScriptApi do
  @moduledoc """
  Gives a workflow's Lua script step `knowledge.search` and `knowledge.save`
  (`MishkaAutomation.Knowledge.ScriptApi`, #240), on `"automation:script_api"` as another
  extension adds its functions. The MCP hub's code mode has none of it: an agent calls the hub's
  `knowledge.search` there.
  """

  use MishkaInstaller.Event.Hook, event: "automation:script_api", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Knowledge.ScriptApi]}}

  def call(data), do: {:reply, data}
end
