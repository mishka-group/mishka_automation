# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HelpersTest do
  @moduledoc """
  A table template reads a filter as text, or as nothing when it is empty.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Templates.Helpers

  doctest MishkaAutomationWeb.Templates.Helpers

  describe "filter_value/2" do
    test "gives the text a filter holds" do
      assert Helpers.filter_value(%{filter_values: %{q: "digest", look: "all"}}, :look) == "all"
    end

    test "an empty text, a missing filter and a value that is no text give nil" do
      assert Helpers.filter_value(%{filter_values: %{q: ""}}, :q) == nil
      assert Helpers.filter_value(%{filter_values: %{}}, :q) == nil
      assert Helpers.filter_value(%{filter_values: %{q: nil}}, :q) == nil
      assert Helpers.filter_value(%{filter_values: %{q: 3}}, :q) == nil
    end
  end
end
