# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.HelpersTest do
  @moduledoc "A sentence about a step calls it by its name, and by its key only when it has none."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Engine.Helpers

  doctest MishkaAutomation.Engine.Helpers

  test "a step with no name, or a name that is not text, is called by its key" do
    assert Helpers.step_name(%{"id" => "a"}) == "a"
    assert Helpers.step_name(%{"id" => "a", "name" => nil}) == "a"
  end
end
