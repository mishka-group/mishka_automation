# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.KeptTest do
  @moduledoc """
  What a suite's rows keep (#328): plain data with its secrets hidden and its size held, and a
  verdict in one shape whatever a check answers.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.{Kept, Verdict}

  doctest Kept

  @stamp %{check: "a.check", check_version: "2", source: :code, must: false, try: 1, ms: 3}

  test "an outcome over the limit is cut from its largest value, and says so" do
    {kept, cut?} = Kept.data(%{answer: String.duplicate("long ", 20_000), title: "Refunds"})

    assert cut?
    assert kept["title"] == "Refunds"
    assert String.ends_with?(kept["answer"], "[cut]")
    assert byte_size(JSON.encode!(kept)) <= Kept.limit()

    {kept, true} = Kept.data(Map.new(1..5_000, &{"key#{&1}", "value #{&1}"}))
    assert byte_size(JSON.encode!(kept)) <= Kept.limit()
    assert {%{"title" => "Refunds"}, false} = Kept.data(%{title: "Refunds"})
  end

  test "a key a model wrote into its text is hidden, at any depth, and the words around it stay" do
    key = "sk_" <> "live_" <> String.duplicate("4eC39HqLyj", 2)

    assert {%{
              "steps" => %{"work" => %{"calls" => [%{"text" => "Use [key] here."}]}},
              "title" => "Oil"
            }, false} =
             Kept.data(%{title: "Oil", steps: %{work: %{calls: [%{text: "Use #{key} here."}]}}})
  end

  test "a check reads the whole outcome as plain data" do
    long = String.duplicate("a", 40_000)

    assert %{"answer" => ^long, "at" => "2026-12-23"} =
             Kept.plain(%{answer: long, at: ~D[2026-12-23]})
  end

  test "a verdict hides a secret in its sentence and evidence, and cuts a long sentence" do
    answer =
      Verdict.fail("It sent Authorization: Bearer abcdefghijklmnop.",
        evidence: %{api_key: "abcdef", found: 3}
      )

    assert {:ok, verdict} = Verdict.stamped(answer, @stamp)
    refute verdict.reason =~ "abcdefghijklmnop"
    assert %{"api_key" => "[hidden]", "found" => 3} = verdict.evidence

    assert {:ok, %{reason: reason}} =
             Verdict.stamped(Verdict.pass(String.duplicate("a ", 600)), @stamp)

    assert String.length(reason) <= 500
  end

  test "a verdict is kept and read again as it was, and another answer is none" do
    answer = Verdict.pass("Good.", measure: 1, cost: Decimal.new("0.0012"), evidence: %{rank: 1})
    assert {:ok, verdict} = Verdict.stamped(answer, @stamp)

    assert verdict ==
             verdict |> Verdict.dump() |> JSON.encode!() |> JSON.decode!() |> Verdict.load()

    # A model answer's cost is a plain number.
    assert Verdict.stamped(%{answer | cost: 0.0012}, @stamp) == {:ok, verdict}

    for odd <- [
          true,
          nil,
          %{status: :great, reason: "Yes"},
          %{status: :pass},
          %{status: :pass, reason: ""}
        ],
        do: assert(Verdict.stamped(odd, @stamp) == :error)
  end

  test "the verdict that decides is the first that failed, then the first with no result" do
    kept =
      for {status, reason} <- [pass: "a", no_result: "b", fail: "c"],
          do: %{"check" => "x", "status" => to_string(status), "reason" => reason}

    assert %{reason: "c"} = Verdict.deciding(kept)
    assert %{reason: "b"} = Verdict.deciding(Enum.take(kept, 2))
    assert %{reason: "a"} = Verdict.deciding(Enum.take(kept, 1))
    assert Verdict.deciding(nil) == nil
  end
end
