# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Csv do
  @moduledoc """
  The core parser `csv`, through `NimbleCSV` (RFC 4180): one table, its first row the header, which
  the chunker keeps with every group of rows. A field in double quotes may hold commas, line breaks
  and doubled quotes. A semicolon or a tab is the separator when the first line has more of them
  outside its quotes than commas, as a spreadsheet saved in many languages writes it.

  A quote that stands inside a field (`5" pipe`), which the library refuses, is read as it is typed.
  The spaces around a field are left out.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "csv",
    label: "CSV",
    summary: "Reads a CSV file as one table, its first row the header.",
    media_types: ["text/csv", "text/tab-separated-values"]

  @newlines ["\r\n", "\n", "\r"]
  @readers %{"," => __MODULE__.Commas, ";" => __MODULE__.Semicolons, "\t" => __MODULE__.Tabs}

  for {separator, reader} <- @readers,
      do: NimbleCSV.define(reader, separator: separator, newlines: @newlines, moduledoc: false)

  # Stands for a loose quote while the library reads; no text holds it (a Unicode noncharacter).
  @kept_quote "\uFFFF"

  @impl true
  def parse(binary, _options) when is_binary(binary) do
    with true <- String.valid?(binary),
         {:ok, [header | rows]} <- rows(String.trim_leading(binary, "\uFEFF")) do
      {:ok, %{title: nil, language: nil, blocks: [%{type: :table, header: header, rows: rows}]}}
    else
      false -> {:error, "The file is not UTF-8, so it cannot be read."}
      {:ok, []} -> {:ok, %{title: nil, language: nil, blocks: []}}
      {:error, sentence} -> {:error, sentence}
    end
  end

  @doc """
  The rows of a CSV `text`, each a list of its fields; blank lines are left out.

      iex> MishkaAutomation.Knowledge.Parser.Csv.rows(~s(a,b\\n"1,5","say ""hi\"""\\n))
      {:ok, [["a", "b"], ["1,5", ~s(say "hi")]]}
  """
  @spec rows(String.t()) :: {:ok, [[String.t()]]} | {:error, String.t()}
  def rows(text) do
    separator = separator(text)
    reader = Map.fetch!(@readers, separator)

    with :loose_quote <- read(reader, text, &String.trim/1) do
      read(reader, String.replace(text, loose_quote(separator), @kept_quote), fn field ->
        field |> String.replace(@kept_quote, "\"") |> String.trim()
      end)
    end
  end

  defp read(reader, text, field) do
    rows = reader.parse_string(text, skip_headers: false)
    {:ok, for(row <- rows, row != [""], do: Enum.map(row, field))}
  rescue
    error in NimbleCSV.ParseError ->
      case error.message do
        "expected escape character" <> _ -> {:error, "A quoted field is never closed."}
        _unexpected -> :loose_quote
      end
  end

  # A quote inside a field: a whole field in quotes is stepped over, and any quote left is one.
  defp loose_quote(separator) do
    ~r/(?:\A|[#{separator}\r\n])"[^"]*+(?:""[^"]*+)*+"(?=[#{separator}\r\n]|\z)(*SKIP)(*F)|"/
  end

  defp separator(text) do
    first = text |> String.split(@newlines, parts: 2) |> hd() |> String.replace(~r/"[^"]*"/, "")
    Enum.max_by([",", ";", "\t"], &(first |> String.split(&1) |> length()))
  end
end
