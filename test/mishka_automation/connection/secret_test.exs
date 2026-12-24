# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.SecretTest do
  @moduledoc "What a pasted secret may hold (`MishkaAutomation.Connection.Secret`), as its field says it."
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Connection.Secret

  doctest Secret, import: true

  test "a key's sentence names the key" do
    assert unmarked(Secret.broken("sk made\u200Bup", :key, true)) =~ "This key has a space"
    assert Secret.broken("made-up_key.1:2/3+4=", :key, true) == nil
  end

  test "every line break is one, however it is written" do
    for break <- ["\n", "\r\n", "\u0085", "\u2028", "\u2029", "\t"],
        do: assert(Secret.broken("one" <> break <> "two", :secret, false))
  end
end
