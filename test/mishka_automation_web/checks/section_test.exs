# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.SectionTest do
  @moduledoc "What a section of Checks and learning hears, on one site and on every site (#420)."
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Checks.Section

  doctest Section

  test "on one site it hears that one alone, on every site any, and never another topic" do
    topics = &["automation:finding:" <> &1 <> ":changed"]
    [one, two] = [Ash.UUID.generate(), Ash.UUID.generate()]
    heard = MapSet.new(topics.(one))

    assert Section.moved?(heard, topics, one)
    refute Section.moved?(heard, topics, two)
    assert Section.moved?(heard, topics, nil)

    other = MapSet.new(["automation:check_pack:" <> one <> ":changed"])
    refute Section.moved?(other, topics, nil)
    assert Section.moved?(:all, topics, nil)
  end
end
