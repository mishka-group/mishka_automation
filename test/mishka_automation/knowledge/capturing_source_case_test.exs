# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.CapturingSourceCaseTest do
  @moduledoc """
  `MishkaAutomation.Test.KnowledgeSourceCase` with a capturing source (#237): the one `use` line
  writes the contract test, and every built-in capturing source meets it.
  """
  use MishkaAutomation.Test.KnowledgeSourceCase, source: MishkaAutomation.Knowledge.Source.Text

  alias MishkaAutomation.Knowledge.Source

  test "every built-in capturing source meets the contract" do
    for module <- [Source.Text, Source.Link, Source.File, Source.ChatMessage] do
      assert %{source: %{mode: :capture}} = assert_source(module)
    end
  end

  test "a pasted text and a chat message are captured into a title and a text" do
    assert %{title: "Refunds", format: :markdown} =
             assert_captured(Source.Text, %{text: "Refunds\nThey take 14 days."}, %{})

    assert %{source: "a chat message · pasted"} =
             assert_captured(Source.ChatMessage, %{text: "Ship on Fridays."}, %{})
  end

  test "a source with no fetch/2 does not meet it" do
    assert_raise ExUnit.AssertionError, ~r/capture source does not meet its contract/, fn ->
      assert_source(%{key: "my.feed", label: "A feed", summary: "x", mode: :capture})
    end
  end
end
