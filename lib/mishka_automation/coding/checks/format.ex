# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Format do
  @moduledoc "The code is formatted, as `mix format` writes it."
  use MishkaAutomation.Coding.Check,
    key: "format",
    label: "Format",
    summary: "The code is formatted.",
    order: 10,
    run: "mix format --check-formatted",
    needs: "test -f mix.exs",
    seconds: 180,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup(),
    pack: "elixir",
    profiles: [:light, :standard, :strict],
    kind: :rule,
    settings: MishkaAutomation.Coding.Checks.Folder

  alias MishkaAutomation.Coding.Checks.Found

  @impl true
  def hint(_lines), do: "Run mix format and commit what it changes."

  # Mix writes the whole path of a file over its changes.
  @impl true
  def found(lines) do
    for one <- Found.read(lines, ~r/^(?<file>\/\S+\.\w+)$/),
        do: %{one | said: "It is not formatted."}
  end
end
