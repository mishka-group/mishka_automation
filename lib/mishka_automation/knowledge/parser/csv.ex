# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Csv do
  @moduledoc """
  The core parser `csv`: one table, its first row the header, which the chunker keeps with every
  group of rows. Fields follow RFC 4180: a field in double quotes may hold commas, line breaks and
  doubled quotes. A semicolon or a tab is the separator when the first line has more of them than
  commas, as a spreadsheet saved in many languages writes it.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "csv",
    label: "CSV",
    summary: "Reads a CSV file as one table, its first row the header.",
    media_types: ["text/csv", "text/tab-separated-values"]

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
  def rows(text), do: text |> fields(separator(text), [], [], "") |> done()

  defp separator(text) do
    first = text |> String.split(~r/\R/u, parts: 2) |> hd()

    [",", ";", "\t"]
    |> Enum.max_by(&(first |> String.split(&1) |> length()))
  end

  # A field at a time: `row` the fields of the row so far, `rows` the rows, `field` the field.
  defp fields("", _sep, row, rows, field), do: {:ok, Enum.reverse(row([field | row], rows))}

  defp fields(<<"\"", rest::binary>>, sep, row, rows, ""), do: quoted(rest, sep, row, rows, "")

  defp fields(<<"\r\n", rest::binary>>, sep, row, rows, field),
    do: fields(rest, sep, [], row([field | row], rows), "")

  defp fields(<<"\n", rest::binary>>, sep, row, rows, field),
    do: fields(rest, sep, [], row([field | row], rows), "")

  defp fields(<<char::utf8, rest::binary>>, sep, row, rows, field) do
    case <<char::utf8>> == sep do
      true -> fields(rest, sep, [field | row], rows, "")
      false -> fields(rest, sep, row, rows, field <> <<char::utf8>>)
    end
  end

  defp quoted("", _sep, _row, _rows, _field), do: {:error, "A quoted field is never closed."}

  defp quoted(<<"\"\"", rest::binary>>, sep, row, rows, field),
    do: quoted(rest, sep, row, rows, field <> "\"")

  defp quoted(<<"\"", rest::binary>>, sep, row, rows, field),
    do: after_quote(rest, sep, row, rows, field)

  defp quoted(<<char::utf8, rest::binary>>, sep, row, rows, field),
    do: quoted(rest, sep, row, rows, field <> <<char::utf8>>)

  defp after_quote("", sep, row, rows, field), do: fields("", sep, row, rows, field)

  defp after_quote(<<"\r\n", rest::binary>>, sep, row, rows, field),
    do: fields(<<"\n", rest::binary>>, sep, row, rows, field)

  defp after_quote(<<char::utf8, rest::binary>> = all, sep, row, rows, field) do
    cond do
      <<char::utf8>> == sep -> fields(rest, sep, [field | row], rows, "")
      char == ?\n -> fields(all, sep, row, rows, field)
      true -> {:error, "A quoted field has text after its closing quote."}
    end
  end

  defp row(fields, rows) do
    case Enum.reverse(fields) do
      [""] -> rows
      row -> [Enum.map(row, &String.trim/1) | rows]
    end
  end

  defp done({:ok, rows}), do: {:ok, rows}
  defp done(error), do: error
end
