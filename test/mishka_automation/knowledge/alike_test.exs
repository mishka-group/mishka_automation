# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.AlikeTest do
  @moduledoc "How much of two texts is the same (`MishkaAutomation.Knowledge.Alike`)."
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Knowledge.Alike

  alias MishkaAutomation.Knowledge.Alike

  test "marks, letter size and a word more at the end make no other text, another subject does" do
    rules =
      Enum.map_join(1..12, "\n\n", &"Rule #{&1} of the returns desk names a shelf and a day.")

    assert Alike.same(
             "# Returns\n\n" <> rules,
             "returns\n\n" <> String.replace(rules, "shelf", "**shelf**")
           ) == 1.0

    assert Alike.same(rules, rules <> "\n\nRefunds take 30 days.") > 0.9
    assert Alike.same(rules, "The returns desk is closed on Sunday.") < 0.1
  end
end
