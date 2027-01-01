# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.HelpersTest do
  @moduledoc """
  The admin pages read their URL parameters through three helpers: a choice from a list, an id and
  a search text. Whatever is typed into the address bar, a page gets a state it has a view for.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers

  doctest MishkaAutomationWeb.Live.Admin.Dashboard.Helpers

  describe "pick/3" do
    test "an allowed value stays, any other gives the default" do
      assert Helpers.pick("week", ["day", "week"], "day") == "week"
      assert Helpers.pick("year", ["day", "week"], "day") == "day"
      assert Helpers.pick(nil, ["day", "week"], "day") == "day"
    end

    test "the default may be nil" do
      assert Helpers.pick("x", ["a"], nil) == nil
    end
  end

  describe "uuid/1" do
    test "an id gives its lowercase form" do
      assert Helpers.uuid("3F2504E0-4F89-11D3-9A0C-0305E82C3301") ==
               "3f2504e0-4f89-11d3-9a0c-0305e82c3301"
    end

    test "text that is no id, and anything that is no text, gives nil" do
      assert Helpers.uuid("not an id") == nil
      assert Helpers.uuid("mail-of-the-shop") == nil
      assert Helpers.uuid("") == nil
      assert Helpers.uuid(nil) == nil
      assert Helpers.uuid(12) == nil
    end
  end

  describe "search_text/1" do
    test "trims the text" do
      assert Helpers.search_text("  digest  ") == "digest"
    end

    test "cuts it to 120 characters" do
      assert Helpers.search_text(String.duplicate("a", 200)) == String.duplicate("a", 120)
    end

    test "an empty or blank text and anything that is no text give nil" do
      assert Helpers.search_text("") == nil
      assert Helpers.search_text(" \n ") == nil
      assert Helpers.search_text(nil) == nil
      assert Helpers.search_text(["a"]) == nil
    end
  end
end
