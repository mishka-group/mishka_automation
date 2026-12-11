# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TodoLinesTest do
  @moduledoc """
  Every `# TODO` line under `lib/` has an open line in `TODO.md`, as `TODO.md` asks: a
  placeholder or a known gap carries a `# TODO:` in the code and a line there, and the line is
  ticked in the same commit that deletes the `# TODO:`.

  A TODO.md line names the files it is about in backticks, by their path under
  `lib/mishka_automation/` or `lib/mishka_automation_web/` (`workflow/sample.ex`,
  `resources/alert.ex`). So a `# TODO` line is covered when an open (`- [ ]`) line of TODO.md
  names its file that way. A `# TODO` whose file only a ticked line names is a placeholder
  that line said was gone.

  Credo's `TagTODO` lists the markers and no longer fails the commit hook (`.credo.exs`); this
  test is what keeps them tracked. Read with `File` and `String` only, no regex.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  test "every # TODO line under lib/ names a file an open TODO.md line names" do
    open = open_lines()

    missing =
      for {file, number, text} <- todo_lines(),
          not Enum.any?(open, &String.contains?(&1, "`#{short(file)}`")) do
        "#{file}:#{number}: #{text}"
      end

    assert missing == [],
           "These # TODO lines have no open TODO.md line naming their file (`<path under lib/<app>/>`):\n\n" <>
             Enum.join(missing, "\n")
  end

  defp open_lines do
    @root
    |> Path.join("TODO.md")
    |> File.read!()
    |> String.split("\n")
    |> Enum.map(&String.trim_leading/1)
    |> Enum.filter(&String.starts_with?(&1, "- [ ]"))
  end

  defp todo_lines do
    for file <- Path.wildcard(Path.join(@root, "lib/**/*.{ex,exs}")),
        {line, number} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
        text = String.trim_leading(line),
        String.starts_with?(text, "# TODO") do
      {Path.relative_to(file, @root), number, text}
    end
  end

  defp short(file) do
    [_lib, _app | rest] = Path.split(file)
    Path.join(rest)
  end
end
