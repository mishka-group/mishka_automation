# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupMode.ForEach do
  @moduledoc "The core group mode `for_each`: the members as a chain, once per item of the list at `rules.items`."
  use MishkaAutomation.GroupMode,
    key: "for_each",
    label: "For each item",
    summary: "Runs its steps once for each item of a list."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, %{rules: rules}),
    do: Parts.for_each(group, members, items(group), rules)

  @impl true
  def check(group, _members) do
    case items(group) do
      nil -> {:error, gettext("Say which list a group that runs for each item goes through.")}
      _items -> :ok
    end
  end

  defp items(%{rules: %{items: items}}), do: items
  defp items(_group), do: nil
end
