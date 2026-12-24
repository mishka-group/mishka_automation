# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.SendEmail.RecipientsTest do
  @moduledoc "Whom a step's `to` names: its parts, their text again, and what it refuses."
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.SendEmail.Recipients

  doctest MishkaAutomation.StepType.SendEmail.Recipients

  test "the parts of a `to` are written back as they were read" do
    person = "user:" <> Ecto.UUID.generate()

    for to <- ["starter, role:editor, ana@example.org", "#{person}, {{input.email}}", ""],
        do: assert(to |> Recipients.parts() |> Recipients.text() == to)
  end

  test "a person with no id, an unknown role and a permission are refused by name" do
    assert Recipients.refused("ana@example.org, user:ana") =~ "user:ana"
    assert Recipients.refused("role:boss") =~ "viewer, runner, editor, publisher"
    assert Recipients.refused("permission:admin") =~ "permission:admin"

    for to <- ["starter, role:editor", "user:" <> Ecto.UUID.generate(), "{{input.email}}"],
        do: assert(Recipients.refused(to) == nil)
  end

  test "a text that is no address is refused by what it says, a value of the run is not" do
    assert Recipients.refused("not an address") =~ "not an address"
    assert Recipients.refused("ana@example.org, bob@") =~ "bob@"

    for to <- ["ana@example.org, bob@example.org", ~s("Doe, Ana" <ana@example.org>), "", nil],
        do: assert(Recipients.refused(to) == nil)
  end

  test "a master is never told by address" do
    assert Recipients.shown(%{address: "boss@example.org", master?: true}) == "a master"
    assert Recipients.shown(%{address: "ana@example.org", master?: false}) == "ana@example.org"
  end
end
