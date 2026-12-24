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
    setup: MishkaAutomation.Coding.Checks.Elixir.setup()
end
