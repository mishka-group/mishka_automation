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
    run: "mix dialyzer",
    needs: "mix help dialyzer",
    seconds: 1800,
    setup: MishkaAutomation.Coding.Checks.Elixir.setup()
end
