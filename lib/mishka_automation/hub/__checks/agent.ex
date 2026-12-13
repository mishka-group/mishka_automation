# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Checks.Agent do
  @moduledoc """
  The check of a rule of `MishkaAutomation.Hub.AgentRules` (#193, ADR 0023), used as
  `forbid_if {MishkaAutomation.Hub.Checks.Agent, cap: cap}`: true (forbid) for a call through the
  MCP hub when `cap` is `:person` or `:never`, and for `:ask` unless a person approved this very
  call. A call without the hub's context (a person on a page, a workflow, a job) is never
  forbidden by it.

  The hub's context is `context.shared.hub`, which only `MishkaAutomation.Hub.Call` sets; an
  agent's arguments cannot reach it. Ash hands shared context on to a nested action only when the
  outer action passes its context on, as the door's actions do.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(opts), do: "a call through the MCP hub, where agents #{words(opts[:cap])}"

  @impl true
  def match?(_actor, %{subject: %{context: context}}, opts),
    do: forbidden?(hub(context), opts[:cap])

  def match?(_actor, _context, _opts), do: false

  defp hub(%{shared: %{hub: %{} = hub}}), do: hub
  defp hub(_context), do: nil

  defp forbidden?(nil, _cap), do: false
  defp forbidden?(_hub, cap) when cap in [:person, :never], do: true
  defp forbidden?(hub, :ask), do: Map.get(hub, :approved) != true
  defp forbidden?(_hub, _cap), do: false

  defp words(:ask), do: "ask a person first"
  defp words(:person), do: "leave it to a person"
  defp words(_never), do: "never do it"
end
