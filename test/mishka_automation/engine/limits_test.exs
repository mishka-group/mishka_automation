# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LimitsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Engine.Limits

  doctest MishkaAutomation.Engine.Limits, only: [step_runs: 1]

  test "a run with no limit of its own makes 1,000 step runs on its own line, and its lists come on top" do
    state = %{limits: %{max_steps: nil}, data: Limits.in_groups(%{}, 0)}
    assert Limits.step_runs(state) == 1_000

    two_lists = state.data |> Limits.in_groups(300) |> Limits.in_groups(20)
    assert Limits.step_runs(%{state | data: two_lists}) == 1_320
    assert Limits.step_runs(%{limits: %{max_steps: 1_000}, data: two_lists}) == 1_000
  end
end
