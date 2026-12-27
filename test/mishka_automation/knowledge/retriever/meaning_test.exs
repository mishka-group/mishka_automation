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
  alias MishkaAutomation.Knowledge.Spaces

  test "a piece no closer than an average one has no strength; one far closer has all of it" do
    assert Meaning.strength(0.55, 0.55) == 0.0
    assert Meaning.strength(0.95, 0.55) == 1.0
    assert Meaning.strength(0.4, 0.0) == 1.0
    assert Meaning.strength(0.1, 0.0) == 0.25
  end

  test "a small space keeps everyday sentences to measure against, embedded once" do
    test = self()
    space = %{id: Ash.UUID.generate(), site_id: Ash.UUID.generate(), embedded: 5}

    answering = fn answer ->
      fn sentences ->
        send(test, {:embedded, sentences})
        answer
      end
    end

    assert Spaces.keep_plain(space, answering.({:error, "Not now."})) == :ok
    assert Spaces.plain(space) == nil

    assert Spaces.keep_plain(space, answering.({:ok, [[3.0, 4.0], [0.0, 2.0]]})) == :ok
    assert [first, second] = Spaces.plain(space)
    assert_in_delta first, 0.3, 1.0e-9
    assert_in_delta second, 0.9, 1.0e-9

    sentences = Spaces.sentences()
    assert_received {:embedded, ^sentences}
    assert_received {:embedded, ^sentences}

    again = answering.({:ok, [[1.0, 0.0]]})
    Spaces.keep_plain(space, again)
    Spaces.keep_plain(%{space | id: Ash.UUID.generate(), embedded: 20}, again)
    refute_received {:embedded, _again}
    assert Spaces.plain(%{space | embedded: 20}) == nil, "a larger space has its own centre"
  end

  test "the background is the question's cosine to the centre, 0 with no centre" do
    assert Meaning.background([3.0, 4.0], nil) == 0.0
    assert_in_delta Meaning.background([3.0, 4.0], [0.6, 0.8]), 1.0, 1.0e-9
    assert_in_delta Meaning.background([1.0, 0.0], [0.0, 0.5]), 0.0, 1.0e-9
  end
end
