# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.JudgeTest do
  @moduledoc """
  The judge's pure parts (`MishkaAutomation.AI.Judge`): the stable shuffle, what it is sent and
  its typed verdict. Keeping it apart from the compared models reads the site's rows and is
  tested in `compare_test.exs`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Judge

  doctest MishkaAutomation.AI.Judge

  test "the shuffle is the same for one step run, and each place once" do
    assert Judge.order(3, "step-run-1") == Judge.order(3, "step-run-1")
    assert Enum.sort(Judge.order(3, "step-run-1")) == [0, 1, 2]

    orders = MapSet.new(1..20, &Judge.order(3, "step-run-#{&1}"))
    assert MapSet.size(orders) > 1
  end

  test "the verdict is typed: a letter shown, every letter once, the winner first" do
    letters = ["A", "B", "C"]
    ok = %{"winner" => "b", "ranking" => ["B", "C", "A"], "why" => "Clearer."}

    assert {:ok, %{"winner" => "B", "ranking" => ["B", "C", "A"], "why" => "Clearer."}} =
             Judge.checked(ok, letters)

    assert {:error, _} = Judge.checked(%{ok | "winner" => "D"}, letters)
    assert {:error, _} = Judge.checked(%{ok | "ranking" => ["B", "A"]}, letters)
    assert {:error, _} = Judge.checked(%{ok | "ranking" => ["A", "B", "C"]}, letters)
    assert {:error, _} = Judge.checked(Map.delete(ok, "why"), letters)

    assert %{"properties" => %{"winner" => %{"enum" => ["A", "B"]}}} = Judge.schema(["A", "B"])
  end

  test "the judge reads letters, models only when asked, and a system prompt of no run value" do
    shown = [%{"letter" => "A", "text" => "One", "model" => "m-1"}]

    [%{content: hidden}] = Judge.messages("Q?", shown, false)
    [%{content: named}] = Judge.messages("Q?", shown, true)

    assert hidden =~ "Answer A\n\nOne"
    refute hidden =~ "m-1"
    assert named =~ "Answer A (m-1)"
    assert Judge.system("Short wins.") == Judge.system("Short wins.")
    assert Judge.system("") =~ "correctly, completely and clearly"
  end
end
