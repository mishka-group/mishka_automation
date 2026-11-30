# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Draft do
  @moduledoc """
  Puts a draft on a workflow changeset: the draft itself, what
  `MishkaAutomation.Workflow.Definition.builder/1` says about it (`draft_problems`), and the name
  and level read from it, so the list shows what the Builder shows.
  """

  alias Ash.Changeset
  alias MishkaAutomation.Workflow.Definition

  @doc "Sets the draft and everything read from it."
  @spec put(Changeset.t(), map()) :: Changeset.t()
  def put(changeset, draft) when is_map(draft) do
    changeset
    |> Changeset.force_change_attributes(%{draft: draft, draft_problems: problems(draft)})
    |> put_name(draft)
    |> put_level(draft)
  end

  @doc """
  What is wrong with a draft, one plain map per problem (`"message"`, and `"field"`, `"step"` or
  `"edge"` when the problem has one), or `[]` when it builds.
  """
  @spec problems(map()) :: [map()]
  def problems(draft) do
    case Definition.builder(draft) do
      {:ok, _definition} -> []
      {:error, errors} -> Enum.flat_map(errors, &flatten(&1, nil))
    end
  end

  defp flatten(%{errors: [_ | _] = inner} = error, parent) do
    Enum.flat_map(
      inner,
      &flatten(Map.merge(Map.take(error, [:step, :edge]), &1), path(parent, error))
    )
  end

  defp flatten(error, parent) do
    [
      %{"field" => path(parent, error), "message" => Map.get(error, :message, "")}
      |> maybe("step", Map.get(error, :step))
      |> maybe("edge", Map.get(error, :edge))
    ]
  end

  defp path(nil, %{field: field}), do: to_string(field)
  defp path(parent, %{field: field}), do: parent <> "." <> to_string(field)
  defp path(parent, _error), do: parent

  defp maybe(map, _key, nil), do: map
  defp maybe(map, key, value), do: Map.put(map, key, value)

  defp put_name(changeset, draft), do: name(changeset, get(draft, ["meta", "name"]))

  defp name(changeset, name) when is_binary(name),
    do: clean_name(changeset, name |> String.split() |> Enum.join(" "))

  defp name(changeset, _name), do: changeset

  defp clean_name(changeset, ""), do: changeset

  defp clean_name(changeset, name),
    do: Changeset.force_change_attribute(changeset, :name, String.slice(name, 0, 120))

  defp put_level(changeset, draft), do: level(changeset, get(draft, ["limits", "level"]))

  defp level(changeset, level) when level in 1..4,
    do: Changeset.force_change_attribute(changeset, :level, level)

  defp level(changeset, _level), do: changeset

  @doc "Reads a value of a draft by its string keys, or the same keys as atoms a caller used."
  @spec get(map(), [String.t()]) :: term()
  def get(draft, keys), do: Enum.reduce_while(keys, draft, &read/2)

  defp read(key, %{} = current) when is_map_key(current, key),
    do: {:cont, Map.fetch!(current, key)}

  defp read(key, %{} = current), do: {:cont, atom_key(current, key)}
  defp read(_key, _current), do: {:halt, nil}

  defp atom_key(map, key) do
    Map.get(map, String.to_existing_atom(key))
  rescue
    ArgumentError -> nil
  end
end
