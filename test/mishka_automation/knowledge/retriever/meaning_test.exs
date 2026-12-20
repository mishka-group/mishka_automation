# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Retriever.MeaningTest do
  @moduledoc """
  How close the meaning arm counts a piece (`MishkaAutomation.Knowledge.Retriever.Meaning`):
  its strength against the question's background, and the background as the similarity to the
  space's centre.
  """
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Retriever.Meaning

  alias MishkaAutomation.Knowledge.Retriever.Meaning

  test "a piece no closer than an average one has no strength; one far closer has all of it" do
    assert Meaning.strength(0.55, 0.55) == 0.0
    assert Meaning.strength(0.95, 0.55) == 1.0
    assert Meaning.strength(0.4, 0.0) == 1.0
    assert Meaning.strength(0.1, 0.0) == 0.25
  end

  test "the background is the question's cosine to the centre, 0 with no centre" do
    assert Meaning.background([3.0, 4.0], nil) == 0.0
    assert_in_delta Meaning.background([3.0, 4.0], [0.6, 0.8]), 1.0, 1.0e-9
    assert_in_delta Meaning.background([1.0, 0.0], [0.0, 0.5]), 0.0, 1.0e-9
  end
end
