# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.StepMemoriesTest do
  @moduledoc "Which memories a Knowledge step reads and writes (#241): a step narrows, never widens."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.StepMemories

  doctest StepMemories

  test "a step's memories outside the workflow's are dropped, and a blank pick is no pick" do
    assert StepMemories.reads(["a", "z"], ["a", "b"]) == ["a"]
    assert StepMemories.reads(["z"], ["a"]) == []
    assert StepMemories.reads(nil, nil) == nil
    assert StepMemories.writes("", "w") == "w"
    assert StepMemories.writes("", "") == nil
  end
end
