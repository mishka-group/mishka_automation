# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.JsTests do
  @moduledoc """
  The tests pass, as the script `test` of `package.json` runs them. On the agent's first commit alone they
  must fail, which is the evidence that the failing test came before the fix.
  """
  alias MishkaAutomation.Coding.Checks.{Folder, Js}

  use MishkaAutomation.Coding.Check,
    key: "js.test",
    label: "Tests",
    summary: "Every test passes.",
    order: 130,
    run: "CI=true npm test",
    shown: "npm test",
    needs: Js.script("test"),
    seconds: 1200,
    setup: Js.setup(),
    pack: "js",
    profiles: [:light, :standard, :strict],
    kind: :verifier,
    picked?: true,
    proves?: true,
    settings: Folder

  alias MishkaAutomation.Coding.Checks.{Found, Skipped}

  # Node's own runner names the line of a test, Vitest and Jest its file.
  @impl true
  def found(lines) do
    places =
      Found.read(lines, ~r/^test at (?<file>[^:]+):(?<line>\d+)/) ++
        Found.read(lines, ~r/^\s*FAIL\s+(?<file>\S+)/)

    for one <- Enum.uniq(places), do: %{one | said: "A test fails."}
  end

  @impl true
  def skip?(file, line), do: Js.code?(file) and Skipped.js?(file, line)
end
