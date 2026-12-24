# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.ProposalsTest do
  @moduledoc """
  The rules a kind of problem is offered (#331): a bound that tells every run with it from every good
  one, a field left empty, and nothing where the two overlap or there is no good run to compare with.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Proposals

  doctest Proposals

  defp out(title, points \\ ["One"]),
    do: %{
      "steps" => %{
        "write" => %{"type" => "ai.extract", "output" => %{"title" => title, "points" => points}},
        "post" => %{"type" => "tool.call", "output" => %{"slug" => String.duplicate("a", 99)}}
      }
    }

  test "a title every bad run has too long gets the longest good one as its bound" do
    long = [out(String.duplicate("a", 80)), out(String.duplicate("b", 95))]

    assert Proposals.checks(long, [out("Mugs are back"), out("Blue mugs are back")]) == [
             %{
               "check" => "rule.length",
               "options" => %{
                 "path" => "steps.write.output.title",
                 "unit" => "letters",
                 "most" => 18
               },
               "must" => true
             }
           ]
  end

  test "a field every bad run left empty must have a value" do
    assert [%{"check" => "rule.value", "options" => options}] =
             Proposals.checks([out("Blue", [])], [out("Mugs"), out("Blue mugs")])

    assert options == %{"path" => "steps.write.output.points", "op" => "not_empty"}
  end

  test "a run refused before its step wrote anything shows no rule, so none is offered" do
    refused = %{"steps" => %{"write" => %{"type" => "ai.extract", "output" => %{}}}}
    assert Proposals.checks([refused], [out("Mugs"), out("Blue mugs")]) == []
    assert Proposals.checks([refused, out("Blue", [])], [out("Mugs")]) == []
  end

  test "runs that differ in nothing a rule reads are offered none" do
    assert Proposals.checks([out("Free!!")], [out("Mugs"), out("Blue mugs")]) == []
  end
end
