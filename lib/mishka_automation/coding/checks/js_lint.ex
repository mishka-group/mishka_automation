# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.JsLint do
  @moduledoc "The project's Biome or ESLint finds no mistake."
  alias MishkaAutomation.Coding.Checks.{Folder, Js}

  use MishkaAutomation.Coding.Check,
    key: "js.lint",
    label: "Lint",
    summary: "The linter finds no mistake.",
    order: 140,
    run: Js.either({"biome", "lint ."}, {"eslint", "."}),
    shown: "Biome or ESLint",
    needs: Js.has(["biome", "eslint"]),
    seconds: 600,
    setup: Js.setup(),
    pack: "js",
    profiles: [:standard, :strict],
    kind: :rule,
    picked?: true,
    settings: Folder

  @file_line ~r/^\S+\.\w+$/
  @problem ~r/^\s+(\d+):\d+\s+error\s+(.+?)(?:\s{2,}\S+)?$/

  # ESLint writes the name of a file, and its problems under it.
  @impl true
  def found(lines) do
    {_file, found} = Enum.reduce(lines, {nil, []}, &line/2)
    Enum.reverse(found)
  end

  defp line(line, {file, found}) do
    case {Regex.run(@problem, line), line =~ @file_line} do
      {[_all, at, said], _file?} when is_binary(file) ->
        {file, [%{file: file, line: String.to_integer(at), said: said} | found]}

      {_none, true} ->
        {line, found}

      _other ->
        {file, found}
    end
  end

  @impl true
  def skip?(file, line),
    do: Js.code?(file) and line =~ ~r/biome-ignore(?:-\w+)?\s+lint|eslint-disable/
end
