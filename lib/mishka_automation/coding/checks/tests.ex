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
    proves?: true
end
