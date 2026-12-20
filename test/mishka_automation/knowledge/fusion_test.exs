# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.FusionTest do
  @moduledoc """
  Reciprocal rank fusion of the arms (`MishkaAutomation.Knowledge.Search.fuse/1`, #236), on fixed
  lists: a piece both arms found leads, each arm's share adds up to one, a tie goes to the id, and
  the scope's bonus breaks an even score toward the narrower scope.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.Search

  defp piece(id, scope \\ :site), do: %{id: id, scope: scope}

  test "a piece both arms found leads, with each arm's share of its score" do
    words = %{pieces: [piece("a"), piece("b")]}
    meaning = %{pieces: [piece("c"), piece("a")]}

    assert [{%{id: "a"}, score, share}, {%{id: "c"}, _c, c_share}, {%{id: "b"}, _b, b_share}] =
             Search.fuse([{"words", words}, {"meaning", meaning}])

    assert_in_delta score, 1 / 61 + 1 / 62, 1.0e-9
    total = 1 / 61 + 1 / 62

    assert share == %{
             words: Float.round(1 / 61 / total, 3),
             meaning: Float.round(1 / 62 / total, 3)
           }

    assert c_share == %{words: +0.0, meaning: 1.0}
    assert b_share == %{words: 1.0, meaning: +0.0}
  end

  test "one arm alone answers its own order, all of the score its own" do
    assert [{%{id: "x"}, _x, %{words: 1.0}}, {%{id: "y"}, _y, %{words: 1.0}}] =
             Search.fuse([{"words", %{pieces: [piece("x"), piece("y")]}}])

    assert Search.fuse([{"words", %{pieces: []}}, {"meaning", %{pieces: []}}]) == []
  end

  test "an even score goes to the narrower scope, then to the id" do
    assert [{%{id: "a"}, _a, _sa}, {%{id: "b"}, _b, _sb}] =
             Search.fuse([
               {"words", %{pieces: [piece("b")]}},
               {"meaning", %{pieces: [piece("a")]}}
             ])

    assert [{%{id: "z"}, _z, _sz}, {%{id: "a"}, _a, _sa}] =
             Search.fuse([
               {"words", %{pieces: [piece("z", :step)]}},
               {"meaning", %{pieces: [piece("a")]}}
             ])
  end
end
