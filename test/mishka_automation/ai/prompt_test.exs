# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.PromptTest do
  @moduledoc "The stable prefix and the filled prompt of an AI step (`MishkaAutomation.AI.Prompt`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Prompt

  doctest Prompt

  test "two runs of one step send the same system prompt; only the message changes" do
    settings = %{instructions: "Be kind.", skills: ["tone"], prompt: "Order {{input.id}}"}

    assert Prompt.system(settings, "Sort it.") == Prompt.system(settings, "Sort it.")
    assert Prompt.system(settings, "Sort it.") == "Sort it.\n\nBe kind."

    assert [%{role: "user", content: "Order 1"}] =
             Prompt.messages(settings, %{"input" => %{"id" => 1}})

    assert [%{content: "Order 2"}] = Prompt.messages(settings, %{"input" => %{"id" => 2}})
  end

  test "an empty task and empty instructions are left out" do
    assert Prompt.system(%{instructions: "", skills: []}, nil) == ""
  end
end
