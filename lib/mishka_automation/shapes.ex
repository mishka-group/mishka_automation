# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Shapes do
  @moduledoc """
  Building a list of items one by one with their own guarded_struct `builder/1`, the way the
  main validators of `MishkaAutomation.Schema.Field` and `MishkaAutomation.Workflow.Definition`
  do. guarded_struct hands a main validator only the plain keys it was given, so a list whose
  items must be compared once built (unique names, edges that point at steps) is built there.
  """

  @doc """
  Builds each item with `build`, in order, and stops at the first that fails, answering its place
  in the list from 1 with its errors.
  """
  @spec build_each(list(), (term() -> {:ok, item} | {:error, [map()]})) ::
          {:ok, [item]} | {:error, pos_integer(), [map()]}
        when item: term()
  def build_each(items, build) do
    items
    |> Stream.with_index(1)
    |> Enum.reduce_while({:ok, []}, &build_one(&1, &2, build))
    |> in_order()
  end

  defp build_one({item, n}, {:ok, built}, build) do
    case build.(item) do
      {:ok, one} -> {:cont, {:ok, [one | built]}}
      {:error, errors} -> {:halt, {:error, n, errors}}
    end
  end

  defp in_order({:ok, built}) do
    items = Enum.reverse(built)
    {:ok, items}
  end

  defp in_order(error), do: error
end
