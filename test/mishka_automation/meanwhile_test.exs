# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MeanwhileTest do
  @moduledoc "What a form that was opened earlier may save over what others saved since."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Meanwhile

  doctest MishkaAutomation.Meanwhile

  describe "mine/3" do
    @now %{name: "Digest", days: 90}

    test "says nothing changed for a form of before it was asked, so it saves what it was given" do
      for opened <- [nil, "", "not json", "[1]"],
          do: assert({:ok, %{name: "Mine", days: 30}} = mine(opened, %{name: "Mine", days: 30}))
    end

    test "two people who typed the same are no conflict" do
      opened = Meanwhile.opened(%{name: "Digest", days: 30})
      assert {:ok, @now} = mine(opened, %{name: "Digest", days: 90})
    end

    test "a long text is told apart, and the page keeps no copy of it" do
      long = String.duplicate("word ", 40)
      opened = Meanwhile.opened(%{name: long})
      refute opened =~ "word"

      assert {:ok, %{name: "New"}} = Meanwhile.mine(opened, %{name: "New"}, %{name: long})
      assert {:error, [error]} = Meanwhile.mine(opened, %{name: "New"}, %{name: long <> "more"})
      assert {error.field, Meanwhile.now(error)} == {:name, {:ok, %{name: long <> "more"}}}
    end

    defp mine(opened, typed), do: Meanwhile.mine(opened, typed, @now)
  end
end
