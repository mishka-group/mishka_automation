# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Skipped do
  @moduledoc """
  Whether a line of a change skips tests, read by the parser of its language, so a comment or a string that
  only names a skip is none.

  A patch holds lines, not whole files, and the line that skips a test often opens what a later line closes.
  So a line that does not parse by itself is tried again with each end that such a line may have.

  The line is an agent's text. It never makes an atom, and one longer than 300 bytes is not read:
  the JavaScript parser goes down one call for each open bracket, and some thousand of them would stop the node.
  """

  alias IgniterJs.Helpers
  alias IgniterJs.Parsers.Javascript.Parser

  @most_bytes 300

  @tags ~w(tag moduletag describetag)
  @elixir_ends ["", " true", " a: true", "]", ~s(\n""")]

  @doc ~S"""
  Whether `line` is a tag that ExUnit skips tests for.

      iex> alias MishkaAutomation.Coding.Checks.Skipped
      iex> for line <- ["@tag :skip", ~s(@moduletag skip: "later"), "@tag skip: false", "# @tag :skip"], do: Skipped.elixir?(line)
      [true, true, false, false]
  """
  @spec elixir?(String.t()) :: boolean()
  def elixir?(line),
    do: names?(line, ["skip"]) and line |> read(@elixir_ends, &quoted/1) |> tag?()

  @roots ~w(it test describe suite context)
  @crossed ~w(xit xtest xdescribe)
  @js_ends ["", "\n})", "\n)", "\n])", "\n`"]

  @doc ~S"""
  Whether `line` of the JavaScript or TypeScript `file` calls a skipped test, as Vitest, Jest, Mocha and
  Node write it.

      iex> alias MishkaAutomation.Coding.Checks.Skipped
      iex> for line <- ["it.skip('adds', () => {", "xit('adds', done => {", "rows.skip(5)", "// it.skip('adds')"], do: Skipped.js?("a.test.js", line)
      [true, true, false, false]
  """
  @spec js?(String.t(), String.t()) :: boolean()
  def js?(file, line) do
    dialect = Helpers.dialect_of_path(file)

    names?(line, ["skip" | @crossed]) and
      line |> read(@js_ends, &tree(&1, dialect)) |> skips?()
  end

  defp names?(line, words),
    do: byte_size(line) <= @most_bytes and String.contains?(line, words)

  defp read(line, ends, parse), do: Enum.find_value(ends, &parse.(line <> &1))

  defp quoted(code) do
    encoder = fn text, _meta -> {:ok, text} end

    case Code.string_to_quoted(code, static_atoms_encoder: encoder, emit_warnings: false) do
      {:ok, quoted} -> quoted
      {:error, _reason} -> nil
    end
  end

  defp tag?({:@, _at, [{tag, _meta, [value]}]}) when tag in @tags, do: set?(value)
  defp tag?(_other), do: false

  defp set?("skip"), do: true
  defp set?([_one | _more] = tags), do: Enum.any?(tags, &set?/1)
  defp set?({"skip", value}), do: value not in [false, nil]
  defp set?(_other), do: false

  defp tree(code, dialect) do
    case Parser.ast_to_estree(code, :content, dialect: dialect) do
      {:ok, _made, %{"program" => %{"body" => [_one | _more] = body}}} -> body
      _nothing_read -> nil
    end
  end

  defp skips?(%{} = node) do
    [node["callee"], node["tag"]] |> Enum.any?(&skip?(chain(&1))) or
      node |> Map.values() |> skips?()
  end

  defp skips?(nodes) when is_list(nodes), do: Enum.any?(nodes, &skips?/1)
  defp skips?(_value), do: false

  defp skip?([root | names]), do: root in @crossed or (root in @roots and "skip" in names)
  defp skip?([]), do: false

  # The names of `test.concurrent.skip`, in order.
  defp chain(%{"type" => "Identifier", "name" => name}), do: [name]

  defp chain(%{"type" => "MemberExpression", "object" => object, "property" => property}),
    do: chain(object) ++ [property["name"] || property["value"]]

  defp chain(_other), do: []
end
