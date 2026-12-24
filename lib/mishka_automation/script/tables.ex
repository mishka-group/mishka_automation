# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.Tables do
  @moduledoc """
  Hands plain data to a Lua script and takes its tables back (`MishkaAutomation.Script`), so what a
  script passes on unread is what it was given.

  Lua has one empty table for an empty list and an empty map. A list handed in empty is remembered by
  its table (in the VM's private storage, where a script does not see it), so it comes back as `[]`:

      {ref, lua} = Tables.encode(lua, %{"media" => [], "facts" => %{}})
      Tables.decode(lua, ref)
      #=> %{"media" => [], "facts" => %{}}

  A table the script made itself and left empty is `%{}`, as `AshLua.Encoder.decode_input/1` reads it,
  and one it filled is what it holds now, wherever it came from.
  """

  alias AshLua.Encoder
  alias Lua.VM.{Display, State, Table}

  @empty_lists {__MODULE__, :empty_lists}

  @doc "Puts `value` (plain data) into the VM: its reference or itself, and the VM."
  @spec encode(Lua.t(), term()) :: {term(), Lua.t()}
  def encode(%Lua{} = lua, value) do
    {encoded, lua} = Lua.encode!(lua, value)

    case empty_lists(value, encoded, lua.state, []) do
      [] -> {encoded, lua}
      found -> {encoded, Lua.put_private(lua, @empty_lists, Enum.into(found, kept(lua)))}
    end
  end

  @doc "Reads the Lua value `encoded` back as plain data; a table is a map with string keys or a list."
  @spec decode(Lua.t(), term()) :: term()
  def decode(%Lua{} = lua, encoded) do
    encoded = Display.unwrap(encoded)
    decoded = Lua.decode!(lua, encoded)
    kept = kept(lua)

    case MapSet.size(kept) do
      0 -> Encoder.decode_input(decoded)
      _some -> read(decoded, encoded, lua.state, kept)
    end
  end

  defp kept(lua) do
    case Lua.get_private(lua, @empty_lists) do
      {:ok, kept} -> kept
      :error -> MapSet.new()
    end
  end

  defp empty_lists([], {:tref, id}, _state, found), do: [id | found]

  defp empty_lists(value, {:tref, _id} = ref, state, found)
       when is_list(value) or (is_map(value) and not is_struct(value)) do
    table = State.get_table(state, ref)

    value
    |> entries()
    |> Enum.reduce(found, fn
      {key, inner}, found when is_list(inner) or is_map(inner) ->
        empty_lists(inner, Table.get(table, key), state, found)

      _plain, found ->
        found
    end)
  end

  defp empty_lists(_plain, _encoded, _state, found), do: found

  # What `Lua.encode!/2` keys each value by.
  defp entries(value) when is_map(value), do: Enum.map(value, &named/1)

  defp entries(value) do
    case Keyword.keyword?(value) do
      true -> Enum.map(value, &named/1)
      false -> Enum.with_index(value, &{&2 + 1, &1})
    end
  end

  defp named({key, value}) when is_atom(key) and not is_boolean(key),
    do: {Atom.to_string(key), value}

  defp named(entry), do: entry

  defp read([], {:tref, id}, _state, kept), do: if(id in kept, do: [], else: %{})

  defp read([{_key, _value} | _more] = pairs, {:tref, _id} = ref, state, kept) do
    table = State.get_table(state, ref)

    read =
      Enum.map(pairs, fn {key, value} ->
        {key, read(value, Table.get(table, key), state, kept)}
      end)

    case Enum.all?(read, fn {key, _value} -> is_integer(key) end) do
      true -> read |> Enum.sort() |> Enum.map(&elem(&1, 1))
      false -> Map.new(read, fn {key, value} -> {to_string(key), value} end)
    end
  end

  defp read(value, _encoded, _state, _kept), do: value
end
