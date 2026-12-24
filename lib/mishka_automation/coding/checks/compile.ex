# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Compile do
  @moduledoc "The code compiles without a warning."
  use MishkaAutomation.Coding.Check,
    key: "compile",
    label: "Compile, warnings as errors",
    summary: "The code compiles without a warning.",
    order: 20,
    run: "mix compile --warnings-as-errors",
    needs: "test -f mix.exs",
    seconds: 900,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup(),
    pack: "elixir",
    profiles: [:light, :standard, :strict],
    kind: :verifier,
    settings: MishkaAutomation.Coding.Checks.Folder

  alias MishkaAutomation.Coding.Checks.Found

  # The place stands behind an arrow, which a box with no UTF-8 prints as "\\x{2514}\\x{2500}".
  @impl true
  def found(lines),
    do:
      Found.read(
        lines,
        ~r/(?:warning|error): (?<said>.+)$/,
        ~r/^\s+\S+ (?<file>[^\s:]+\.\w+):(?<line>\d+)/
      )
end
