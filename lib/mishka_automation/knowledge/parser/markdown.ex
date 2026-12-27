# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Parser.Markdown do
  @moduledoc """
  The core parser `markdown`, the one a note's text is read with: its blocks, not its look. It
  reads `#` headings (a first level-one heading is the title), fenced code (three backticks or
  tildes, with its language), pipe tables (the row before the `---` line is the header), lists
  (`-`, `*`, `+`, `1.`; a line indented under an item is part of it) and paragraphs. A line's
  marks of emphasis, code and links are kept as they are typed; a link's words and address are
  both searched.

  A pipe of a cell is written `\\|`, also inside code, and is read as `|`; any other pipe ends the
  cell. A backslash before such a pipe is written twice.
  """
  use MishkaAutomation.Knowledge.Parser,
    key: "markdown",
    label: "Markdown",
    summary: "Reads Markdown's headings, paragraphs, lists, tables and code.",
    media_types: ["text/markdown", "text/x-markdown"]

  # A pipe after an even number of backslashes ends a cell, after an odd number it is part of it.
  @pipe ~r/(?<!\\)(?:\\\\)*\K\|/
  @closing_pipe ~r/(?<!\\)(?:\\\\)*\K\|\z/
  @escaped_pipe ~r/(?<!\\)(\\\\)*\\\|/

  @impl true
  def parse(binary, _options) when is_binary(binary) do
    case String.valid?(binary) do
      true ->
        blocks = binary |> String.split(~r/\R/u) |> lines([])
        {:ok, %{title: title(blocks), language: nil, blocks: blocks}}

      false ->
        {:error, "The text is not UTF-8, so it cannot be read."}
    end
  end

  defp title([%{type: :heading, level: 1, text: text} | _blocks]), do: text
  defp title(_blocks), do: nil

  # One block at a time from the lines left, kept in reverse.
  defp lines([], blocks), do: Enum.reverse(blocks)

  defp lines([line | rest] = all, blocks) do
    trimmed = String.trim(line)

    cond do
      trimmed == "" -> lines(rest, blocks)
      fence(trimmed) -> code(rest, fence(trimmed), language(trimmed), [], blocks)
      heading(trimmed) -> lines(rest, [heading(trimmed) | blocks])
      table?(all) -> table(all, blocks)
      item(trimmed) -> list(all, [], blocks)
      true -> paragraph(all, [], blocks)
    end
  end

  defp fence(line) do
    case Regex.run(~r/\A(`{3,}|~{3,})/, line) do
      [_all, fence] -> fence
      nil -> nil
    end
  end

  defp language(line) do
    case line |> String.trim_leading("`") |> String.trim_leading("~") |> String.trim() do
      "" -> nil
      language -> language |> String.split() |> hd()
    end
  end

  defp code([], _fence, language, kept, blocks),
    do: lines([], [code_block(kept, language) | blocks])

  defp code([line | rest], fence, language, kept, blocks) do
    case String.starts_with?(String.trim(line), fence) do
      true -> lines(rest, [code_block(kept, language) | blocks])
      false -> code(rest, fence, language, [line | kept], blocks)
    end
  end

  defp code_block(kept, language),
    do: %{type: :code, text: kept |> Enum.reverse() |> Enum.join("\n"), language: language}

  defp heading(line) do
    case Regex.run(~r/\A(\#{1,6})\s+(.+?)\s*#*\s*\z/u, line) do
      [_all, marks, text] -> %{type: :heading, level: String.length(marks), text: text}
      nil -> nil
    end
  end

  defp table?([header, separator | _rest]),
    do:
      row?(header) and
        Regex.match?(~r/\A\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\z/, String.trim(separator))

  defp table?(_lines), do: false

  defp row?(line), do: String.contains?(line, "|")

  defp table([header, _separator | rest], blocks) do
    {rows, rest} = Enum.split_while(rest, &(String.trim(&1) != "" and row?(&1)))
    table = %{type: :table, header: cells(header), rows: Enum.map(rows, &cells/1)}
    lines(rest, [table | blocks])
  end

  defp cells(line) do
    line
    |> String.trim()
    |> String.replace_prefix("|", "")
    |> String.replace(@closing_pipe, "")
    |> String.split(@pipe)
    |> Enum.map(&(&1 |> unescaped() |> String.trim()))
  end

  # The backslashes right before an escaped pipe are escaped too: two of them are one.
  defp unescaped(cell) do
    Regex.replace(@escaped_pipe, cell, fn escaped, _pairs ->
      String.duplicate("\\", div(byte_size(escaped) - 2, 2)) <> "|"
    end)
  end

  defp item(line) do
    case Regex.run(~r/\A(?:[-*+]|\d{1,9}[.)])\s+(.*)\z/u, line) do
      [_all, text] -> text
      nil -> nil
    end
  end

  defp list([], items, blocks), do: lines([], [list_block(items) | blocks])

  defp list([line | rest] = all, items, blocks) do
    trimmed = String.trim(line)

    cond do
      item(trimmed) ->
        list(rest, [item(trimmed) | items], blocks)

      trimmed != "" and items != [] and String.starts_with?(line, [" ", "\t"]) ->
        [last | items] = items
        list(rest, [last <> " " <> trimmed | items], blocks)

      true ->
        lines(all, [list_block(items) | blocks])
    end
  end

  defp list_block(items), do: %{type: :list, items: Enum.reverse(items)}

  defp paragraph([], kept, blocks), do: lines([], [paragraph_block(kept) | blocks])

  defp paragraph([line | rest] = all, kept, blocks) do
    trimmed = String.trim(line)

    case trimmed == "" or fence(trimmed) != nil or heading(trimmed) != nil or table?(all) or
           (item(trimmed) != nil and kept != []) do
      true -> lines(all, [paragraph_block(kept) | blocks])
      false -> paragraph(rest, [trimmed | kept], blocks)
    end
  end

  defp paragraph_block(kept),
    do: %{type: :paragraph, text: kept |> Enum.reverse() |> Enum.join(" ")}
end
