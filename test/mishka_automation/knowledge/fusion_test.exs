# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.FusionTest do
  @moduledoc """
  Weighted reciprocal rank fusion of the arms (`MishkaAutomation.Knowledge.Search.fuse/2`, #236),
  on fixed lists: a piece both arms found leads, each arm's share adds up to one and a piece one
  arm found is all its own, a weak piece (one word of the question, or barely closer than an
  average piece) adds little however high its arm placed it, the weights move the order, the
  score is how well a piece answers and not its place, a tie goes to the id, and the scope's
  bonus breaks an even score toward the narrower scope.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.Search

  defp piece(id, opts \\ []),
    do: %{id: id, scope: Keyword.get(opts, :scope, :site), strength: opts[:strength]}

  test "a piece both arms found leads, with each arm's share of its score" do
    words = %{pieces: [piece("a"), piece("b")]}
    meaning = %{pieces: [piece("c"), piece("a")]}

    assert [
             {%{id: "a"}, fused, share, 1.0},
             {%{id: "c"}, _c, c_share, _},
             {%{id: "b"}, _b, b_share, _}
           ] =
             Search.fuse([{"words", words}, {"meaning", meaning}])

    total = 1 / 61 + 1 / 62
    assert_in_delta fused, total, 1.0e-9

    assert share == %{
             words: Float.round(1 / 61 / total, 3),
             meaning: Float.round(1 / 62 / total, 3)
           }

    assert c_share == %{words: +0.0, meaning: 1.0}
    assert b_share == %{words: 1.0, meaning: +0.0}
  end

  test "a title that holds the question's words outweighs the narrowest scope's bonus" do
    titled = Map.put(piece("title", strength: 1.0), :__metadata__, %{strength: 1.0, titled: 1.0})
    said = Map.put(piece("text", scope: :step), :__metadata__, %{strength: 1.0, titled: 0.0})

    assert [{%{id: "title"}, _t, _ts, 1.0}, {%{id: "text"}, _s, _ss, 1.0}] =
             Search.fuse([{"words", %{pieces: [said, titled]}}])
  end

  test "a hit only meaning found is 100/0 meaning, whatever the weights" do
    assert [{%{id: "m"}, _fused, %{meaning: 1.0, words: +0.0}, 0.9}] =
             Search.fuse(
               [{"words", %{pieces: []}}, {"meaning", %{pieces: [piece("m", strength: 0.9)]}}],
               %{"words" => 0.5, "meaning" => 1.0}
             )
  end

  test "a piece that holds one common word of the question is not ranked above a close one" do
    # The words arm places the long article first for "get", one word of four; meaning finds
    # the refund note close and the article barely closer than an average piece.
    words = %{pieces: [piece("article", strength: 0.25), piece("refund", strength: 0.25)]}
    meaning = %{pieces: [piece("refund", strength: 0.95), piece("article", strength: 0.1)]}

    assert [
             {%{id: "refund"}, _f, refund_share, refund_score},
             {%{id: "article"}, _a, _s, article_score}
           ] =
             Search.fuse([{"words", words}, {"meaning", meaning}], %{
               "words" => 0.5,
               "meaning" => 1.0
             })

    assert refund_share.meaning > 0.85
    assert refund_score > 0.9
    assert article_score < 0.3
  end

  test "the score is how well a piece answers, not its place: one arm's first weak piece is low" do
    assert [{%{id: "x"}, _x, _s, 0.4}, {%{id: "y"}, _y, _t, 0.2}] =
             Search.fuse([
               {"words", %{pieces: [piece("x", strength: 0.4), piece("y", strength: 0.2)]}}
             ])
  end

  test "a heavier words arm puts its exact match first; a lighter one lets meaning lead" do
    arms = [
      {"words", %{pieces: [piece("code")]}},
      {"meaning", %{pieces: [piece("near", strength: 0.9)]}}
    ]

    assert [{%{id: "near"}, _, _, _}, {%{id: "code"}, _, _, _}] =
             Search.fuse(arms, %{"words" => 0.5, "meaning" => 1.0})

    assert [{%{id: "code"}, _, _, _}, {%{id: "near"}, _, _, _}] =
             Search.fuse(arms, %{"words" => 1.5, "meaning" => 1.0})
  end

  test "one arm alone answers its own order, all of the score its own, its weight left aside" do
    assert [{%{id: "x"}, _x, %{words: 1.0}, 1.0}, {%{id: "y"}, _y, %{words: 1.0}, 1.0}] =
             Search.fuse([{"words", %{pieces: [piece("x"), piece("y")]}}], %{"words" => 0.0})

    assert Search.fuse([{"words", %{pieces: []}}, {"meaning", %{pieces: []}}]) == []
  end

  test "a store a plugin added that ranks by words counts as words" do
    assert [{%{id: "s"}, _f, %{words: 1.0}, _score}] =
             Search.fuse([{"my.store", %{pieces: [piece("s")], share: :words}}])
  end

  test "an even score goes to the narrower scope, then to the id" do
    assert [{%{id: "a"}, _a, _sa, _}, {%{id: "b"}, _b, _sb, _}] =
             Search.fuse([
               {"words", %{pieces: [piece("b")]}},
               {"meaning", %{pieces: [piece("a")]}}
             ])

    assert [{%{id: "z"}, _z, _sz, _}, {%{id: "a"}, _a, _sa, _}] =
             Search.fuse([
               {"words", %{pieces: [piece("z", scope: :step)]}},
               {"meaning", %{pieces: [piece("a")]}}
             ])
  end
end
