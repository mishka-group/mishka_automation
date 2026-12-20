# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.TokensTest do
  @moduledoc "The token estimate (#231): by words, and by characters for long words or no spaces."
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Tokens

  alias MishkaAutomation.Knowledge.Tokens

  test "a text of long words or of no spaces is counted by its characters" do
    assert Tokens.estimate("internationalisation") == 5
    assert Tokens.estimate(String.duplicate("字", 40)) == 10
  end
end
