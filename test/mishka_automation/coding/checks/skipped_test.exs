# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.SkippedTest do
  @moduledoc "Which line skips a test, and which lines are not read."

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Checks.Skipped

  doctest Skipped

  test "a line longer than 300 bytes is not read as code, and none makes an atom" do
    space = String.duplicate(" ", 300)
    refute Skipped.js?("a.test.ts", space <> "it.skip('a')")
    refute Skipped.elixir?("@tag " <> space <> ":skip")

    word = "never_an_atom_#{System.unique_integer([:positive])}"
    assert Skipped.elixir?("@tag skip: true, #{word}: :#{word}")
    assert_raise ArgumentError, fn -> String.to_existing_atom(word) end
  end
end
