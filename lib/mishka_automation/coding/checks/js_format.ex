# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.JsFormat do
  @moduledoc "The code is formatted, as the project's Biome or Prettier writes it."
  alias MishkaAutomation.Coding.Checks.{Folder, Js}

  use MishkaAutomation.Coding.Check,
    key: "js.format",
    label: "Format",
    summary: "The code is formatted.",
    order: 110,
    run: Js.either({"biome", "format ."}, {"prettier", "--check ."}),
    shown: "Biome or Prettier",
    needs: Js.has(["biome", "prettier"]),
    seconds: 180,
    setup: Js.setup(),
    pack: "js",
    profiles: [:light, :standard, :strict],
    kind: :rule,
    picked?: true,
    settings: Folder

  alias MishkaAutomation.Coding.Checks.Found

  @impl true
  def hint(_lines),
    do: "Run the project's formatter (Biome or Prettier) and commit what it changes."

  @impl true
  def found(lines) do
    for one <- Found.read(lines, ~r/^\[warn\] (?<file>\S+\.\w+)$/),
        do: %{one | said: "It is not formatted."}
  end

  @impl true
  def skip?(file, line),
    do: Js.code?(file) and line =~ ~r/biome-ignore(?:-\w+)?\s+format|prettier-ignore/
end
