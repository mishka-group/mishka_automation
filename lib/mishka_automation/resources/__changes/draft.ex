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

  defp put_name(changeset, draft) do
    case get(draft, ["meta", "name"]) do
      name when is_binary(name) ->
        case name |> String.split() |> Enum.join(" ") do
          "" -> changeset
          clean -> Changeset.force_change_attribute(changeset, :name, String.slice(clean, 0, 120))
        end

      _ ->
        changeset
    end
  end

  defp put_level(changeset, draft) do
    case get(draft, ["limits", "level"]) do
      level when level in 1..4 -> Changeset.force_change_attribute(changeset, :level, level)
      _ -> changeset
    end
  end

  @doc "Reads a value of a draft by its string keys, or the same keys as atoms a caller used."
  @spec get(map(), [String.t()]) :: term()
  def get(draft, keys) do
    Enum.reduce_while(keys, draft, fn key, current ->
      case current do
        %{^key => value} -> {:cont, value}
        %{} -> {:cont, atom_key(current, key)}
        _ -> {:halt, nil}
      end
    end)
  end

  defp atom_key(map, key) do
    Map.get(map, String.to_existing_atom(key))
  rescue
    ArgumentError -> nil
  end
end
