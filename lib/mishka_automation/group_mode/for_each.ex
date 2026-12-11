# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupMode.ForEach do
  @moduledoc """
  The core group mode `for_each`: the members as a chain, once per item of the list at
  `rules.items`, or a fixed number of times (`rules.times`, with no list), each run reading `item`
  (1 to the count) and `index` (0 up) as for a list.
  """
  use MishkaAutomation.GroupMode,
    key: "for_each",
    label: "For each item",
    summary: "Runs its steps once for each item of a list."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, %{rules: rules}),
    do: Parts.for_each(group, members, source(group), rules)

  @impl true
  def check(group, _members) do
    case source(group) do
      nil ->
        {:error,
         gettext(
           "Say which list a group that runs for each item goes through, or how many times it runs."
         )}

      %{"items" => _items, "times" => _times} ->
        {:error,
         gettext("A group that runs for each item goes through a list or runs a count, not both.")}

      _source ->
        :ok
    end
  end

  defp source(%{rules: %{} = rules}) do
    given =
      Map.reject(
        %{"items" => Map.get(rules, :items), "times" => Map.get(rules, :times)},
        fn {_key, value} -> is_nil(value) end
      )

    if given == %{}, do: nil, else: given
  end

  defp source(_group), do: nil
end
