# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.TablesTest do
  @moduledoc """
  Data through a script and back: an empty list stays a list and an empty map a map, at any depth
  and wherever the script puts it.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Script.Tables

  defp back(value, code) do
    {ref, lua} = Tables.encode(Lua.new(), value)
    {[answer], lua} = lua |> Lua.set!([:given], ref) |> Lua.eval!(code, decode: false)
    Tables.decode(lua, answer)
  end

  test "an empty list is told from an empty map, at any depth" do
    value = %{
      "media" => [],
      "facts" => %{},
      "parts" => %{"pages" => [%{"tags" => [], "attrs" => %{}}, [], [[]]]}
    }

    assert back(value, "return given") == value

    assert back(value, "return { input = { bundle = given, more = {} } }") ==
             %{"input" => %{"bundle" => value, "more" => %{}}}
  end

  test "a list the script filled or emptied is what it holds now" do
    assert back(%{"list" => []}, "given.list[1] = 'a' return given") == %{"list" => ["a"]}
    assert back(%{"list" => []}, "given.list.a = 1 return given") == %{"list" => %{"a" => 1}}

    assert back(
             %{"list" => []},
             "pcall(function() given.list[1] = 1 error('x') end) given.list[1] = nil return given"
           ) ==
             %{"list" => []}
  end

  test "two values of one VM keep their own lists" do
    lua = Lua.new()
    {first, lua} = Tables.encode(lua, %{"a" => []})
    {second, lua} = Tables.encode(lua, %{"b" => %{}, "c" => []})
    assert Tables.decode(lua, first) == %{"a" => []}
    assert Tables.decode(lua, second) == %{"b" => %{}, "c" => []}
  end

  property "any plain data comes back as it went in" do
    scalar = one_of([integer(), boolean(), string(:alphanumeric)])

    data =
      tree(scalar, fn inner ->
        one_of([
          list_of(inner, max_length: 4),
          map_of(string(?a..?z, min_length: 1), inner, max_length: 4)
        ])
      end)

    check all(value <- data, max_runs: 200) do
      assert back(%{"value" => value}, "return given") == %{"value" => value}
    end
  end
end
