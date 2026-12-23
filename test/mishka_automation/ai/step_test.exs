# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepTest do
  @moduledoc """
  What a note keeps of an AI step's answer (#314): the text of one that writes, and the values of one
  that reads out or sorts, a line each, without the usage and the card beside them.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.StepType.{Classify, Extract, Generate}
  alias MishkaAutomation.StepType

  doctest MishkaAutomation.AI.Step

  @beside %{"model" => "stand-in", "fell_back" => nil, "usage" => %{"cost" => "0"}, "card" => %{}}

  test "a text is kept as it is, and one with nothing in it is not kept" do
    assert StepType.note_text(Generate, Map.put(@beside, "text", "Ten days.")) == "Ten days."
    assert StepType.note_text(Generate, Map.put(@beside, "text", " ")) == nil
  end

  test "values are kept a line each, by their names" do
    read = Map.merge(@beside, %{"total" => 12, "shop" => "Kiln"})
    assert StepType.note_text(Extract, read) == "shop: Kiln\ntotal: 12"

    sorted =
      Map.merge(@beside, %{"label" => "refund", "why" => "Money back.", "confidence" => 90})

    text = StepType.note_text(Classify, sorted)
    assert text =~ "refund"
    assert text =~ "Money back."
    refute text =~ "stand-in"
  end
end
