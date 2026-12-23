# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EvalNumbersTest do
  @moduledoc """
  The numbers of Knowledge's eval suite (#242) on fixed rankings, with no database: recall at 3
  and at 10, the reciprocal rank (and the module's doctests, in `EvalTest`), a case's rank among the hits by each way an expected one is
  named, and a suite's numbers with the cases that got worse.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.Eval

  defp hit(n, extra \\ %{}) do
    Map.merge(
      %{
        "note_id" => "note-#{n}",
        "record_id" => nil,
        "item_id" => "item-#{n}",
        "title" => "Title #{n}",
        "address" => "/docs/page-#{n}"
      },
      extra
    )
  end

  test "recall counts the expected ones within the first k" do
    assert Eval.recall([1, 2, 3], 3) == 1.0
    assert Eval.recall([3, 4], 3) == 0.5
    assert Eval.recall([4, 11], 10) == 0.5
    assert Eval.recall([nil, nil], 10) == 0.0
  end

  test "the reciprocal rank is of the best expected one" do
    assert Eval.reciprocal_rank([1]) == 1.0
    assert Eval.reciprocal_rank([3, nil, 5]) == 1 / 3
    assert Eval.reciprocal_rank([]) == 0.0
  end

  test "an expected one is found by its note, item, title, address or slug" do
    hits = Enum.map(1..5, &hit/1)

    assert Eval.ranks(hits, [%{"note_id" => "note-2"}]) == [2]
    assert Eval.ranks(hits, [%{"item_id" => "item-4"}]) == [4]
    assert Eval.ranks(hits, [%{"title" => "Title 3"}]) == [3]
    assert Eval.ranks(hits, [%{"address" => "/docs/page-5"}]) == [5]
    assert Eval.ranks(hits, [%{"slug" => "page-1"}]) == [1]
    assert Eval.ranks(hits, [%{"note_id" => "note-9"}, %{"slug" => "page-2"}]) == [nil, 2]
    assert Eval.ranks(hits, [%{"unknown" => "x"}, %{"title" => ""}]) == [nil, nil]
  end

  test "a slug matches the last part of an address with a host, a query or a trailing slash" do
    hits = [hit(1, %{"address" => "https://docs.example.com/guides/refund-policy/?v=2"})]
    assert Eval.ranks(hits, [%{"slug" => "refund-policy"}]) == [1]
    assert Eval.ranks([hit(2, %{"address" => nil})], [%{"slug" => "page-2"}]) == [nil]
  end

  test "a suite's numbers count passing and worse cases and average the rest" do
    cases = [
      %{ranks: [1], passed: true, worse: false},
      %{ranks: [2, nil], passed: true, worse: false},
      %{ranks: [5], passed: false, worse: true},
      %{ranks: [nil], passed: false, worse: false}
    ]

    assert Eval.numbers(cases) == %{
             cases: 4,
             passing: 2,
             worse: 1,
             recall_3: 0.375,
             recall_10: 0.625,
             mrr: 0.425
           }

    assert Eval.numbers([]).cases == 0
  end

  test "a case placed at 5 by a new note fails within 3 and got worse" do
    before = [hit(1), hit(2)]
    later = [hit(7), hit(8), hit(9), hit(6), hit(2)]
    expect = [%{"note_id" => "note-2"}]

    assert [2] = Eval.ranks(before, expect)
    assert [5] = ranks = Eval.ranks(later, expect)
    assert Eval.best(ranks) > 3
    assert %{passing: 0, worse: 1} = Eval.numbers([%{ranks: ranks, passed: false, worse: true}])
  end
end
