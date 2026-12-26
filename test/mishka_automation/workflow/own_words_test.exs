# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.OwnWordsTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.OwnWords

  doctest OwnWords

  @strict %{"effect" => "outside", "publishes" => true, "risk_class" => "payments"}

  test "looser/2 names what is said less strictly, and nothing that is as strict or stricter" do
    assert OwnWords.looser(@strict, %{}) == OwnWords.keys()
    assert OwnWords.looser(@strict, %{@strict | "effect" => "undoable"}) == ["effect"]
    assert OwnWords.looser(@strict, %{@strict | "effect" => "permanent"}) == []
    assert OwnWords.looser(@strict, %{@strict | "risk_class" => "delete"}) == ["risk_class"]
    assert OwnWords.looser(%{}, @strict) == []
    assert OwnWords.looser(nil, %{}) == []
    assert OwnWords.looser(@strict, nil) == []
  end

  test "take/1 leaves out what says nothing" do
    assert OwnWords.take(Map.merge(@strict, %{"id" => "pay", "risk_class" => nil})) ==
             Map.delete(@strict, "risk_class")
  end
end
