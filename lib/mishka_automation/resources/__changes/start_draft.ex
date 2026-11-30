# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartDraft do
  @moduledoc """
  The first draft of a new workflow: the one given (a template or an import), or a workflow
  started by hand with no steps yet. The name given wins over the draft's own, and a draft with a
  name needs no other. Only the top two levels, the ones a caller names in code, may have atom
  keys; the rest is kept as given.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context) do
    draft =
      changeset
      |> Changeset.get_argument(:draft)
      |> first_draft()
      |> named(Changeset.get_attribute(changeset, :name))

    Draft.put(changeset, draft)
  end

  defp first_draft(%{} = draft) when map_size(draft) > 0, do: stringify(draft)
  defp first_draft(_draft), do: %{"trigger" => %{"type" => "manual"}, "steps" => []}

  defp named(draft, name) when is_binary(name),
    do: Map.update(draft, "meta", %{"name" => name}, &Map.put(stringify(&1), "name", name))

  defp named(draft, _name), do: draft

  defp stringify(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)
end
