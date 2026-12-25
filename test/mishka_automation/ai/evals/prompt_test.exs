# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.PromptTest do
  @moduledoc "A step asked alone reads what each case says it read (#43)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.AI.Evals.Prompt

  doctest Prompt

  test "a value of a step never takes the name of an input the step reads already" do
    settings = %{
      "prompt" => "{{input.fetch_text}} and {{steps.fetch.output.text}}",
      "tools" => ["media.list"]
    }

    assert Prompt.fixed(%{"type" => "ai.generate", "settings" => settings})["settings"] == %{
             "prompt" => "{{input.fetch_text}} and {{input.fetch_text_}}",
             "tools" => ["media.list"]
           }
  end
end
