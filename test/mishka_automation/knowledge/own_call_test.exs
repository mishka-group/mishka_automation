# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.OwnCallTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.OwnCall

  doctest OwnCall

  test "a card says itself whose it is, and an older one of a Knowledge tool counts as its person's" do
    assert OwnCall.own_card?(%{"own" => true, "tool" => "knowledge.save"})
    refute OwnCall.own_card?(%{"own" => false, "tool" => "knowledge.save"})
    assert OwnCall.own_card?(%{"tool" => "knowledge.save"})
    refute OwnCall.own_card?(%{"tool" => "blog:blog_post:update"})
    refute OwnCall.own_card?(%{})
    refute OwnCall.own_card?(nil)
  end
end
