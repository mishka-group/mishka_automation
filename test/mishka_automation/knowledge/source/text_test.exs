# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.TextTest do
  @moduledoc "The capturing sources `text` and `chat_message` (#237): what each takes, and its sentence."
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Source.Text

  alias MishkaAutomation.Knowledge.Source.{ChatMessage, Text}

  test "a text with words in it is taken; a blank one or one too long is told why" do
    assert :ok = Text.check(%{text: "Refunds take 14 days."})
    assert {:error, "There is nothing to save yet."} = Text.check(%{text: " \n "})
    assert {:error, "There is nothing to save yet."} = Text.check(%{})

    assert {:error, "A text can be at most 200,000 characters."} =
             Text.check(%{text: String.duplicate("a", 200_001)})
  end

  test "its title is its first line with words, unless the caller names one" do
    assert {:ok, %{title: "Refunds", format: :markdown, source: "pasted text"}} =
             Text.fetch(%{text: "\n## Refunds\nThey take 14 days."}, %{})

    assert {:ok, %{title: "Mine"}} = Text.fetch(%{text: "Refunds", title: "Mine"}, %{})
  end

  test "a chat message keeps where it was said as its source, or says it was pasted" do
    assert {:ok, %{source: "Telegram · Newsroom", format: :text}} =
             ChatMessage.fetch(%{text: "Ship on Fridays.", from: "Telegram · Newsroom"}, %{})

    assert {:ok, %{source: "a chat message · pasted"}} =
             ChatMessage.fetch(%{text: "Ship on Fridays."}, %{})

    assert {:error, "There is nothing to save yet."} = ChatMessage.check(%{text: ""})
  end
end
