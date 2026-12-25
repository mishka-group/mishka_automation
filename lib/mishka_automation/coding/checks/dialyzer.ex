# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Dialyzer do
  @moduledoc "Dialyzer finds no wrong type, for a repository that has it."
  use MishkaAutomation.Coding.Check,
    key: "dialyzer",
    label: "Dialyzer",
    summary: "Dialyzer finds no wrong type.",
    order: 50,
    run: "mix dialyzer --format short",
    needs: "mix help dialyzer",
    seconds: 1800,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup(),
    pack: "elixir",
    picked?: true,
    profiles: [:strict],
    kind: :verifier,
    settings: MishkaAutomation.Coding.Checks.Folder

  alias MishkaAutomation.Coding.Checks.Found

  @impl true
  def found(lines),
    do: Found.read(lines, ~r/^(?<file>[^\s:]+):(?<line>\d+)(?::\d+)?:\w+ (?<said>.+)$/)

  @impl true
  def skip?(file, line) do
    (Path.basename(file) == ".dialyzer_ignore.exs" and line =~ ~r/\w/) or
      (MishkaAutomation.Coding.Checks.Elixir.code?(file) and line =~ ~r/@dialyzer\b/)
  end
end
