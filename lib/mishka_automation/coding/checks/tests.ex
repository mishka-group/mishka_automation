# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Tests do
  @moduledoc """
  The tests pass. On the agent's first commit alone they must fail, which is the evidence that the
  failing test came before the fix.
  """
  use MishkaAutomation.Coding.Check,
    key: "test",
    label: "Tests",
    summary: "Every test passes.",
    order: 30,
    run: "mix test",
    needs: "test -f mix.exs",
    seconds: 1200,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup(),
    pack: "elixir",
    profiles: [:light, :standard, :strict],
    kind: :verifier,
    settings: MishkaAutomation.Coding.Checks.Folder,
    proves?: true

  alias MishkaAutomation.Coding.Checks.{Found, Skipped}

  @impl true
  def found(lines) do
    Found.read(
      lines,
      ~r/^\s+\d+\) (?:test|doctest) (?<said>.+)$/,
      ~r/^\s+(?<file>\S+\.exs):(?<line>\d+)$/
    )
  end

  @impl true
  def skip?(file, line),
    do: MishkaAutomation.Coding.Checks.Elixir.code?(file) and Skipped.elixir?(line)
end
