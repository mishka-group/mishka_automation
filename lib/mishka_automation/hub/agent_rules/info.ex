# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AgentRules.Info do
  @moduledoc """
  Reads the rules of `MishkaAutomation.Hub.AgentRules` from a compiled resource, no query: one
  action's rule (`rule/2`), the hub's rules for a tool of that action (`hub_rules/3`) and every
  rule of a list of resources (`declared/1`). A module that does not use the extension has none.
  """

  alias MishkaAutomation.Hub.AgentRules.Rule
  alias MishkaAutomation.Hub.Rule, as: HubRule

  @doc "The rule on `action` of `resource`, or nil."
  @spec rule(module(), atom()) :: Rule.t() | nil
  def rule(resource, action), do: resource |> by_action() |> Map.get(action)

  @doc """
  The hub's rules for the tool `tool_name` of `action` on `resource`: none, or one
  `MishkaAutomation.Hub.Rule` with `source: :ash` and the rule's cap and line.
  """
  @spec hub_rules(module(), atom(), String.t()) :: [HubRule.t()]
  def hub_rules(resource, action, tool_name) do
    case rule(resource, action) do
      nil ->
        []

      %Rule{cap: cap, line: line} ->
        [struct!(HubRule, tool: tool_name, cap: cap, line: line, risks: [], source: :ash)]
    end
  end

  @doc "Every rule of `resources` with the resource it is on: `[{resource, rule}]`, in order."
  @spec declared([module()]) :: [{module(), Rule.t()}]
  def declared(resources) do
    for resource <- resources,
        rule <- resource |> by_action() |> Map.values() |> Enum.uniq(),
        do: {resource, rule}
  end

  @doc """
  The actions of `resource` a stranger may call through an open MCP (`open [...]`), or nil when
  it names none, so any read the hub allows may be opened.
  """
  @spec open(module()) :: [atom()] | nil
  def open(resource) do
    case Code.ensure_loaded?(resource) and function_exported?(resource, :spark_dsl_config, 0) do
      true -> Spark.Dsl.Extension.get_persisted(resource, :mishka_automation_open_actions, nil)
      false -> nil
    end
  end

  defp by_action(resource) do
    case Code.ensure_loaded?(resource) and function_exported?(resource, :spark_dsl_config, 0) do
      true -> Spark.Dsl.Extension.get_persisted(resource, :mishka_automation_agent_rules, %{})
      false -> %{}
    end
  end
end
