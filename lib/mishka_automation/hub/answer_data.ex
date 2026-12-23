# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AnswerData do
  @moduledoc """
  What a tool answered as JSON (`MishkaAutomation.Hub.Call`). Ash AI serializes each field by its
  type, and a field whose type says nothing of what it holds (a calculation of `:map` or `:term`)
  comes as the code made it: a tuple, a struct, a set. No JSON has those, and one such field in a
  read that names no `fields` made the whole read fail. `plain/1` turns each into the nearest JSON
  value:

    * a keyword list to an object, another tuple or a set to a list;
    * a date, a time, a decimal and any struct with a text of its own to that text;
    * a record of a resource to its public fields, without the sensitive ones and those not loaded
      or not allowed; any other struct to its fields;
    * a text that is not valid Unicode to one that is; what JSON has no word for (a function, a
      process) to nothing.

      AnswerData.plain(%{at: {:ok, ~D[2026-01-31]}})
      #=> %{"at" => ["ok", "2026-01-31"]}
  """

  alias Ash.Resource.Info

  @doc "`value` as JSON text, see `plain/1`."
  @spec json(term()) :: String.t()
  def json(value), do: value |> plain() |> JSON.encode!()

  @doc "`value` with only what JSON holds, see the moduledoc."
  @spec plain(term()) :: nil | boolean() | number() | String.t() | [term()] | map()
  def plain(value) when is_nil(value) or is_boolean(value) or is_number(value), do: value
  def plain(value) when is_atom(value), do: Atom.to_string(value)

  def plain(value) when is_binary(value) do
    case String.valid?(value) do
      true -> value
      false -> String.replace_invalid(value)
    end
  end

  def plain([{name, _value} | _more] = values) when is_atom(name) do
    case Keyword.keyword?(values) do
      true -> values |> Map.new() |> plain()
      false -> Enum.map(values, &plain/1)
    end
  end

  def plain(values) when is_list(values), do: values |> proper() |> Enum.map(&plain/1)
  def plain(value) when is_tuple(value), do: value |> Tuple.to_list() |> plain_each()
  def plain(%DateTime{} = at), do: DateTime.to_iso8601(at)
  def plain(%NaiveDateTime{} = at), do: NaiveDateTime.to_iso8601(at)
  def plain(%MapSet{} = set), do: set |> MapSet.to_list() |> plain_each()
  def plain(%Ash.NotLoaded{}), do: nil
  def plain(%Ash.ForbiddenField{}), do: nil
  def plain(%Ash.Union{value: value}), do: plain(value)

  def plain(%module{} = struct) do
    cond do
      Info.resource?(module) -> record(struct, module)
      String.Chars.impl_for(struct) -> struct |> to_string() |> plain()
      true -> struct |> Map.from_struct() |> plain()
    end
  end

  def plain(%{} = value), do: Map.new(value, fn {key, held} -> {name(key), plain(held)} end)
  def plain(_no_json), do: nil

  defp plain_each(values), do: Enum.map(values, &plain/1)

  defp record(record, resource) do
    for %{name: name, sensitive?: false} <- Info.public_attributes(resource),
        into: %{},
        do: {Atom.to_string(name), record |> Map.get(name) |> plain()}
  end

  defp proper(values), do: if(List.improper?(values), do: [], else: values)

  defp name(key) when is_binary(key), do: plain(key)
  defp name(key) when is_atom(key), do: Atom.to_string(key)
  defp name(key) when is_number(key), do: to_string(key)
  defp name(key), do: inspect(key)
end
