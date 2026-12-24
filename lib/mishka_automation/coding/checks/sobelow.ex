# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Sobelow do
  @moduledoc """
  Sobelow finds no weak spot, for a repository that has it. Its rules come from the repository's own
  `.sobelow-conf`; how sure a finding must be to fail does not.
  """
  use MishkaAutomation.Coding.Check,
    key: "sobelow",
    label: "Sobelow",
    summary: "Sobelow finds no weak spot in the code.",
    order: 45,
    run: "mix sobelow --skip --exit low --format flycheck",
    needs: "mix help sobelow",
    seconds: 600,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup(),
    pack: "elixir",
    profiles: [:standard, :strict],
    kind: :rule,
    security: true,
    picked?: true,
    settings: MishkaAutomation.Coding.Checks.Folder

  alias MishkaAutomation.Coding.Checks.Found

  @impl true
  def found(lines), do: Found.read(lines, ~r/^(?<file>[^\s:]+):(?<line>\d+): (?<said>.+)$/)
end
