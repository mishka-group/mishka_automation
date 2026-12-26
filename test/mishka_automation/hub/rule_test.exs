# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RuleTest do
  @moduledoc """
  Which of two caps gives an agent more freedom (`MishkaAutomation.Hub.Rule.looser?/2`): a Read
  only compares by both what reads and what does not.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.Rule

  doctest Rule

  test "a cap is never looser than itself, and only a step down is looser" do
    for {from, to, looser?} <- [
          {:never, :never, false},
          {:never, :read_only, true},
          {:read_only, :never, false},
          {:person, :ask, true},
          {:ask, :read_only, true},
          {:read_only, :ask, true}
        ],
        do: assert(Rule.looser?(from, to) == looser?, "#{from} to #{to}")
  end
end
