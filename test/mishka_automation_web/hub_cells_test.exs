# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubCellsTest do
  @moduledoc """
  Whom a hub row acts as reads the same in a site and on All sites: the site's `user_text`, else
  the loaded account named as every page names a person (`MishkaAutomation.People.display/1`),
  never its bare address.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.{HubCall, People}
  alias MishkaAutomationWeb.Hub.Cells

  test "a site's user_text wins" do
    assert Cells.who(%{user_text: "A master", user: %{email: "e2e.master@site.test"}}) ==
             "A master"
  end

  test "an account with no name is named from its address, as People.display names it" do
    person = %{email: %Ash.CiString{string: "e2e.master@site.test"}, name: nil}

    assert Cells.who(%{user: person}) == "E2e Master"
    assert Cells.who(%{user_text: nil, user: person}) == People.display(person)
  end

  test "an account with a name is its name, and no account is someone" do
    assert Cells.who(%{user: %{email: "lena@site.test", name: "Lena F."}}) == "Lena F."
    assert Cells.who(%{user: nil}) == "someone"
  end

  test "a failed call's row says what failed, in the words its agent got" do
    failed = %{outcome: :failed, reason: "failed"}
    said = HubCall.failed("Nothing answers at this address.")

    assert Cells.why_text(Map.put(failed, :answer, said)) == "Nothing answers at this address."
    assert Cells.why_text(Map.put(failed, :answer, %{})) == nil
  end
end
