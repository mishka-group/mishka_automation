# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartDraft do
  @moduledoc """
  The first draft of a new workflow: the one given (a template or an import), or a workflow
  started by hand with no steps yet. The name given wins over the draft's own, and a draft with a
  name needs no other.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

  @impl true
  def change(changeset, _opts, _context) do
    draft =
      case Changeset.get_argument(changeset, :draft) do
        %{} = draft when map_size(draft) > 0 -> stringify(draft)
        _ -> %{"trigger" => %{"type" => "manual"}, "steps" => []}
      end

    draft =
      case Changeset.get_attribute(changeset, :name) do
        name when is_binary(name) ->
          Map.update(draft, "meta", %{"name" => name}, &Map.put(stringify(&1), "name", name))

        _ ->
          draft
      end

    Draft.put(changeset, draft)
  end

  # Only the top two levels a caller names in code may be atoms; the rest is kept as given.
  defp stringify(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)
end
