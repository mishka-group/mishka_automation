# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.WordsTest do
  @moduledoc "The words the Knowledge pages say about a note, a memory and a scope (#233, #234)."

  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Knowledge.Words

  doctest Words

  test "a person's own fresh note reads as private; the other states as the board says" do
    assert Words.state(%{state: :fresh, scope: :personal}).label =~ "Private"
    assert Words.state(%{state: :fresh, scope: :site}).label == "Fresh"
    assert Words.state(%{state: :old, scope: :site}).label == "Marked old"
  end

  test "a memory's note count reads in words" do
    assert Words.notes(0) == "no notes yet"
    assert Words.notes(nil) == "no notes yet"
    assert Words.notes(1) == "1 note"
  end

  test "a personal note's scope is the person's alone" do
    assert Words.scope_line(%{scope: :personal}) == "Yours alone"
    assert Words.scope_name(:workflow) == "Workflow"
  end
end
