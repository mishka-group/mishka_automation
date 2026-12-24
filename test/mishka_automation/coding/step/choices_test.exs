# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.ChoicesTest do
  @moduledoc "What the start of a run may choose for its Coding agent step."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Step.Choices

  doctest Choices

  test "refuses a name it does not know, and a value no task takes" do
    for given <- [
          %{"outside" => false},
          %{"level" => 4},
          %{"rounds" => 6},
          %{"rounds" => "many"},
          %{"budget" => "lots"},
          %{"machine_id" => "the desk"},
          ["codex"]
        ] do
      assert {:error, _sentence} = Choices.read(given), inspect(given)
    end
  end
end
