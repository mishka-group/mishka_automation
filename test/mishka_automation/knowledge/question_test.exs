# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.QuestionTest do
  @moduledoc "A question read for full text (#232): its words by OR, its phrases kept, nothing that breaks the query."
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Question

  alias MishkaAutomation.Knowledge.Question

  test "the words are joined by OR, each once, in any script" do
    assert Question.new("Refund REFUND refunds").tsquery == "refund | refunds"
    assert Question.new("سياسة الاسترداد").tsquery == "سياسة | الاسترداد"
  end

  test "a quoted phrase stays a phrase, a one-word phrase is a word, an empty one is nothing" do
    assert %{phrases: [["fourteen", "days"]], terms: ["refund"]} =
             Question.new(~s(refund "fourteen days"))

    assert Question.new(~s("refund")).tsquery == "refund"
    assert Question.new(~s("" refund)).tsquery == "refund"
  end

  test "the full text operators are spaces, so no question breaks the query" do
    assert Question.new("a & b | !c <-> (d) 'e':*").tsquery == "a | b | c | d | e"
  end

  test "an empty question and one of only marks have no query" do
    assert Question.new("").tsquery == nil
    assert Question.new(nil).tsquery == nil
    assert Question.new("?!").tsquery == nil
  end

  test "a long question keeps its first 32 parts" do
    text = Enum.map_join(1..80, " ", &"w#{&1}")
    assert Question.new(text).tsquery |> String.split(" | ") |> length() == 32
  end
end
