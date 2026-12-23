# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepTest do
  @moduledoc "What a step is handed about the step that sent it back (`MishkaAutomation.Engine.Step.sent_back/2`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Engine.Step

  doctest Step

  test "a step that sent it back but kept nothing says nothing, and never fails" do
    data = %{"back" => %{"write" => %{"from" => "gone", "name" => "Gone"}}}

    assert %{from: "gone", outcome: nil, said: nil, before: nil} = Step.sent_back("write", data)
    assert Step.sent_back(nil, data) == nil
    assert Step.sent_back("write", nil) == nil
  end
end
