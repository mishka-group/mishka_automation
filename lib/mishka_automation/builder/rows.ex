# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Rows do
  @moduledoc """
  The rows a person types in a step's Setup, as the step's settings keep them: any nested list of a
  form, and the fields of an answer.
  """

  @doc """
  A form's nested rows in order, from the map a browser sends or a list. Only the keys of the map
  that are a place hold a row: a form posts `_empty` beside them, so that a list whose last row is
  taken away can be told from one that was not sent.

      iex> MishkaAutomation.Builder.Rows.rows(%{"10" => %{"a" => 3}, "2" => %{"a" => 2}, "_empty" => "1"})
      [%{"a" => 2}, %{"a" => 3}]

      iex> MishkaAutomation.Builder.Rows.rows(%{"_empty" => "1"})
      []
  """
  @spec rows(term()) :: [map()]
  def rows(%{} = rows) do
    placed =
      for {key, row} <- rows, {place, ""} <- [Integer.parse(to_string(key))], do: {place, row}

    placed |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&texts(elem(&1, 1)))
  end

  def rows(rows) when is_list(rows), do: Enum.map(rows, &texts/1)
  def rows(_none), do: []

  defp texts(%{} = row), do: Map.new(row, fn {key, value} -> {to_string(key), value} end)
  defp texts(other), do: other

  @doc "The `rows` of a form as `shape` keeps each, without those it makes nil."
  @spec kept(term(), (map() -> map() | nil)) :: [map()]
  def kept(rows, shape), do: rows |> rows() |> Enum.map(shape) |> Enum.reject(&is_nil/1)

  @doc "A field's row as its settings keep it; nil for a row with nothing typed."
  @spec field(map() | term()) :: map() | nil
  def field(%{} = row) do
    case {trimmed(row["name"]), trimmed(row["help"])} do
      {"", ""} ->
        nil

      {name, help} ->
        %{
          "name" => name,
          "kind" => kind(row["kind"]),
          "needed" => needed?(row),
          "help" => help
        }
        |> most(row["most"])
        |> choices(trimmed(row["choices"]))
    end
  end

  def field(_row), do: nil

  @doc """
  Whether a field's `row` is needed: a row that does not say is, as its step's settings take it
  (`MishkaAutomation.AI.StepType.Extract`), and one whose box a browser sends unchecked is not.
  """
  @spec needed?(map()) :: boolean()
  def needed?(row), do: Map.get(row, "needed") in [nil, true, "true", "on"]

  # The most letters of a text, only when the row names one; what is no number is left for the
  # settings to refuse.
  defp most(field, value) when value in [nil, ""], do: field

  defp most(field, value) do
    case value |> to_string() |> Integer.parse() do
      {number, ""} -> Map.put(field, "most", number)
      _no_number -> Map.put(field, "most", value)
    end
  end

  defp choices(field, ""), do: field
  defp choices(field, choices), do: Map.put(field, "choices", choices)

  defp kind(kind) when is_binary(kind) and kind != "", do: kind
  defp kind(_none), do: "text"

  defp trimmed(value) when is_binary(value), do: String.trim(value)
  defp trimmed(_value), do: ""
end
