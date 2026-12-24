# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.JsTypes do
  @moduledoc "TypeScript finds no wrong type, for a project with a `tsconfig.json`."
  alias MishkaAutomation.Coding.Checks.{Folder, Js}

  use MishkaAutomation.Coding.Check,
    key: "js.types",
    label: "Types",
    summary: "TypeScript finds no wrong type.",
    order: 120,
    run: "node_modules/.bin/tsc --noEmit --pretty false",
    shown: "tsc --noEmit",
    needs: "test -f tsconfig.json && test -x node_modules/.bin/tsc",
    seconds: 600,
    setup: Js.setup(),
    pack: "js",
    profiles: [:light, :standard, :strict],
    kind: :verifier,
    picked?: true,
    settings: Folder

  alias MishkaAutomation.Coding.Checks.Found

  @impl true
  def found(lines),
    do: Found.read(lines, ~r/^(?<file>.+)\((?<line>\d+),\d+\): error (?<said>.+)$/)

  @impl true
  def skip?(file, line),
    do: Js.code?(file) and line =~ ~r/@ts-(?:ignore|expect-error|nocheck)\b/
end
