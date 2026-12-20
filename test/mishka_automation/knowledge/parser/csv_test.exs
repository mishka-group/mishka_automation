# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.CsvTest do
  @moduledoc "The core parser `csv` (#231): one table, RFC 4180 quoting, the separator a spreadsheet saved."
  use ExUnit.Case, async: true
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

  test "a quote never closed is a sentence, and an empty file has no blocks" do
    assert {:error, "A quoted field is never closed."} = Parser.parse(Parser.Csv, "a\n\"open")
    assert blocks(Parser.Csv, "").blocks == []
  end
end
