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

  @doc """
  Builds every item with `build`, in order, and goes on past one that fails, so a person reads
  every bad item at once: the built items, or each failed item's place in the list from 1 with
  its errors, in order.
  """
  @spec build_all(list(), (term() -> {:ok, item} | {:error, [map()]})) ::
          {:ok, [item]} | {:error, [{pos_integer(), [map()]}]}
        when item: term()
  def build_all(items, build) do
    {built, failed} =
      items
      |> Enum.with_index(1)
      |> Enum.map(fn {item, n} -> {n, build.(item)} end)
      |> Enum.split_with(&match?({_n, {:ok, _one}}, &1))

    case failed do
      [] -> {:ok, Enum.map(built, fn {_n, {:ok, one}} -> one end)}
      failed -> {:error, Enum.map(failed, fn {n, {:error, errors}} -> {n, errors} end)}
    end
  end

  @doc """
  A value as plain data for a JSON column: structs become maps, keys become strings, at every
  depth; everything else is kept.
  """
  @spec to_data(term()) :: term()
  def to_data(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  def to_data(%_{} = struct), do: struct |> Map.from_struct() |> to_data()

  def to_data(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), to_data(value)} end)

  def to_data(list) when is_list(list), do: Enum.map(list, &to_data/1)
  def to_data(value), do: value
end
