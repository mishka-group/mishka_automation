# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HelpersTest do
  @moduledoc """
  What the pages of every area share: a sentence made to run on, a site's name and a time of day.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Helpers

  doctest MishkaAutomationWeb.Helpers

  describe "lower_first/1" do
    test "only the first letter drops to lower case" do
      assert Helpers.lower_first("Fetch The Page") == "fetch The Page"
    end

    test "a text that begins with a non-ASCII letter is cut on the letter, not the byte" do
      assert Helpers.lower_first("Élan") == "élan"
    end

    test "an empty text and anything that is no text stay" do
      assert Helpers.lower_first("") == ""
      assert Helpers.lower_first(nil) == nil
    end
  end

  describe "site_name/1" do
    test "a record with a loaded site gives the site's name" do
      assert Helpers.site_name(%{site: %{name: "Shop"}}) == "Shop"
    end

    test "no site, a site that is not loaded or one with no name gives nil" do
      assert Helpers.site_name(%{site: nil}) == nil
      assert Helpers.site_name(%{site: %{name: nil}}) == nil
      assert Helpers.site_name(%{site: %Ash.NotLoaded{}}) == nil
      assert Helpers.site_name(%{}) == nil
    end
  end

  describe "hour_minute/1" do
    test "a time reads as hours and minutes with a leading zero" do
      assert Helpers.hour_minute(~U[2026-12-09 09:05:30Z]) == "09:05"
      assert Helpers.hour_minute(~N[2026-12-09 23:59:59]) == "23:59"
    end

    test "no time reads as an empty text" do
      assert Helpers.hour_minute(nil) == ""
    end
  end
end
