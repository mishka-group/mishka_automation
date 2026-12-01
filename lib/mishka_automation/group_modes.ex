# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupModes.InOrder do
  @moduledoc "The core group mode `in_order` (the default): the members one after the other."
  @behaviour MishkaAutomation.GroupMode
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "in_order"
  @impl true
  def label, do: gettext("In order")
  @impl true
  def summary, do: gettext("Runs its steps one after the other.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(group, members), do: Parts.in_order(group, members)
end

defmodule MishkaAutomation.GroupModes.Together do
  @moduledoc "The core group mode `together`: every member at once; a join waits for them."
  @behaviour MishkaAutomation.GroupMode
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "together"
  @impl true
  def label, do: gettext("Together")
  @impl true
  def summary, do: gettext("Runs its steps at the same time and waits for them.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(group, members),
    do: Parts.together(group, members, Map.get(group, :join_settings, %{}))
end

defmodule MishkaAutomation.GroupModes.ForEach do
  @moduledoc "The core group mode `for_each`: the members as a chain, once per item of the list at `rules.items`."
  @behaviour MishkaAutomation.GroupMode
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "for_each"
  @impl true
  def label, do: gettext("For each item")
  @impl true
  def summary, do: gettext("Runs its steps once for each item of a list.")
  @impl true
  def settings, do: nil

  @impl true
  def compile(group, members),
    do: Parts.for_each(group, members, items(group), Map.get(group, :join_settings, %{}))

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
