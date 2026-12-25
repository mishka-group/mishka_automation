# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Credo do
  @moduledoc "Credo finds nothing, for a repository that has it."
  use MishkaAutomation.Coding.Check,
    key: "credo",
    label: "Credo",
    summary: "Credo finds nothing.",
    order: 40,
    run: "mix credo --strict --format flycheck",
    needs: "mix help credo",
    seconds: 600,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup(),
    pack: "elixir",
    picked?: true,
    profiles: [:standard, :strict],
    kind: :rule,
    settings: MishkaAutomation.Coding.Checks.Folder

  alias MishkaAutomation.Coding.Checks.Found

  @impl true
  def found(lines),
    do: Found.read(lines, ~r/^(?<file>[^\s:]+):(?<line>\d+)(?::\d+)?: \w: (?<said>.+)$/)

  @impl true
  def skip?(file, line),
    do: MishkaAutomation.Coding.Checks.Elixir.code?(file) and line =~ ~r/#\s*credo:disable-for-/
end
