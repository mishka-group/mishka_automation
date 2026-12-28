# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RiskClass.Delete do
  @moduledoc """
  The core risk class `delete`: removing something for good. It claims every tool that removes
  with no undo (`MishkaAutomation.Tools`: a destroy is `:permanent` unless it is itself an archive
  with an `unarchive`, and `permanent_destroy` is `:person`, ADR 0030), so a tool no plugin names
  is still safe. A removal that archives is a change with its undo and is not claimed.
  """
  use MishkaAutomation.RiskClass,
    key: "delete",
    label: "Delete",
    summary: "Removing a site, a user, a page or a file for good."

  @impl true
  def claims?(%{tool: %{risk: :person}}), do: true
  def claims?(%{tool: %{risk: :permanent} = tool}), do: removes?(tool)
  def claims?(_facts), do: false

  defp removes?(%{resource: resource, action: action})
       when is_atom(resource) and not is_nil(resource) and is_atom(action) and not is_nil(action) do
    case Ash.Resource.Info.action(resource, action) do
      %{type: :destroy} -> true
      _other -> named_so?(action)
    end
  end

  defp removes?(%{action: action}) when is_atom(action) and not is_nil(action),
    do: named_so?(action)

  defp removes?(%{name: name}) when is_binary(name),
    do: name |> String.split(":") |> List.last() |> named_so?()

  defp removes?(_tool), do: false

  defp named_so?(name), do: name |> to_string() |> String.contains?(["destroy", "delete"])
end
