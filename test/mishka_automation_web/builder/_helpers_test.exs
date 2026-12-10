# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.HelpersTest do
  @moduledoc """
  The Builder keeps a part's keys as atoms in one place and as text in another; one read takes both.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Builder.Helpers

  doctest MishkaAutomationWeb.Builder.Helpers

  describe "field/2" do
    test "reads the atom key and the text key" do
      assert Helpers.field(%{id: "a"}, :id) == "a"
      assert Helpers.field(%{"id" => "b"}, :id) == "b"
    end

    test "the atom key wins when both are there" do
      assert Helpers.field(%{:id => "a", "id" => "b"}, :id) == "a"
    end

    test "a false atom value falls to the text key, a missing key gives nil" do
      assert Helpers.field(%{:open => false, "open" => true}, :open) == true
      assert Helpers.field(%{}, :id) == nil
    end
  end
end
