# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.CsvTest do
  @moduledoc "The core parser `csv` (#231): one table, RFC 4180 quoting, the separator a spreadsheet saved."
  use ExUnit.Case, async: true
  use ExUnitProperties
  doctest MishkaAutomation.Knowledge.Parser.Csv

  alias MishkaAutomation.Knowledge.Parser

  defp blocks(parser, binary) do
    {:ok, parsed} = Parser.parse(parser, binary)
    parsed
  end

  test "is one table, its first row the header, with quoted commas, quotes and line breaks" do
    assert blocks(
             Parser.Csv,
             "\uFEFFPlan,Note\r\nBasic,\"14 days, no less\"\r\n\r\nPro,\"say \"\"yes\"\"\nthen wait\"\r\n"
           ).blocks ==
             [
               %{
                 type: :table,
                 header: ["Plan", "Note"],
                 rows: [["Basic", "14 days, no less"], ["Pro", "say \"yes\"\nthen wait"]]
               }
             ]
  end

  test "a semicolon or a tab is the separator when the first line has more of them" do
    assert [%{rows: [["1,5", "2"]]}] = blocks(Parser.Csv, "a;b\n1,5;2").blocks
    assert [%{header: ["a", "b"]}] = blocks(Parser.Csv, "a\tb\n1\t2").blocks
  end

  test "a separator inside quotes is no separator, and a line may end in a bare CR" do
    assert [%{header: ["a, b, c", "d"], rows: [["1", "2"]]}] =
             blocks(Parser.Csv, ~s("a, b, c";d\n1;2\n)).blocks

    assert [%{header: ["a", "b"], rows: [["1", "2"], ["3", "4"]]}] =
             blocks(Parser.Csv, "a,b\r1,2\r\r3,4\r").blocks
  end

  # Each line as a person types it, and its fields.
  @lines [
    {~s(5" pipe,2), [~s(5" pipe), "2"]},
    {~s(5",3"), [~s(5"), ~s(3")]},
    {~s(Bob "the desk" Lee,"Ask, then wait"), [~s(Bob "the desk" Lee), "Ask, then wait"]},
    {~s("Hello" he said,"say ""hi"""), [~s("Hello" he said), ~s(say "hi")]},
    {~s(a;"b,"c;d"), [~s(a;"b), "c;d"]}
  ]

  for {line, fields} <- @lines do
    test "a quote inside a field is read as it is typed: #{line}" do
      assert {:ok, [["x", "y"], unquote(fields)]} = Parser.Csv.rows("x,y\n" <> unquote(line))
    end
  end

  property "any text is rows or a sentence, and what a spreadsheet writes comes back whole" do
    pieces = StreamData.member_of(["\"", "\"\"", ",", ";", "\t", "\n", "\r", " ", "a", "é"])

    check all(text <- pieces |> StreamData.list_of() |> StreamData.map(&Enum.join/1)) do
      case Parser.Csv.rows(text) do
        {:ok, rows} -> assert Enum.all?(List.flatten(rows), &is_binary/1)
        {:error, sentence} -> assert sentence == "A quoted field is never closed."
      end
    end

    field = ["\"", ",", ";", "\n", "b", "é"] |> StreamData.member_of() |> StreamData.list_of()
    row = field |> StreamData.map(&("x" <> Enum.join(&1) <> "x")) |> StreamData.list_of(length: 3)

    check all(rows <- StreamData.list_of(row, min_length: 1)) do
      written = [["n", "o", "p"] | rows] |> NimbleCSV.RFC4180.dump_to_iodata() |> to_string()
      assert Parser.Csv.rows(written) == {:ok, [["n", "o", "p"] | rows]}
    end
  end

  test "a quote never closed is a sentence, and an empty file has no blocks" do
    assert {:error, "A quoted field is never closed."} = Parser.parse(Parser.Csv, "a\n\"open")
    assert blocks(Parser.Csv, "").blocks == []
  end
end
