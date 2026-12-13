# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Checks.Anyone do
  @moduledoc """
  True for a call through an MCP open to anyone (#188 stage 7, ADR 0024): the hub's context says
  `open: true` and nobody is signed in. With `except:`, true only for an action not in that list:
  the check behind `open [...]` in `MishkaAutomation.Hub.AgentRules`, which forbids a stranger
  every other action of the resource.

      policy MishkaAutomation.Hub.Checks.Anyone do
        authorize_if expr(published == true)
      end

  The hub's context is `context.shared.hub`, which only the hub's door sets
  (`MishkaAutomation.Hub.Open.shared/1`); an agent's arguments cannot reach it.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(opts) do
    case opts[:except] do
      nil -> "a call through an open MCP, with nobody signed in"
      open -> "a call through an open MCP of an action other than #{inspect(open)}"
    end
  end

  @impl true
  def match?(nil, %{subject: %{context: %{shared: %{hub: %{open: true}}}}} = context, opts),
    do: action_name(context) not in List.wrap(opts[:except])

  def match?(_actor, _context, _opts), do: false

  defp action_name(%{action: %{name: name}}), do: name
  defp action_name(%{subject: %{action: %{name: name}}}), do: name
  defp action_name(_context), do: nil
end
