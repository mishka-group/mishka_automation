# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.SkippedTest do
  @moduledoc "Which line skips a test, and that no line of an agent can harm the node that reads it."

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Checks.Skipped

  doctest Skipped

  test "a line too long or too deep for a parser is not read, and none makes an atom" do
    deep = String.duplicate("(", 200_000)
    refute Skipped.js?("a.test.ts", deep <> "it.skip('a')")
    refute Skipped.elixir?("@tag " <> deep <> ":skip")
    refute Skipped.js?("a.test.ts", String.duplicate("(", 290) <> "xit(1)")

    word = "never_an_atom_#{System.unique_integer([:positive])}"
    assert Skipped.elixir?("@tag skip: true, #{word}: :#{word}")
    assert_raise ArgumentError, fn -> String.to_existing_atom(word) end
  end
end
