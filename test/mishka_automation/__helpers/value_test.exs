# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.ValueTest do
  @moduledoc """
  The shared value helpers give every module of the project one answer: an empty field is no
  value, keys become text one level deep, and a role name is never trusted as it is.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.Value

  doctest MishkaAutomation.Helpers.Value

  describe "blank/1" do
    test "an empty text and nil read as no value" do
      assert Value.blank("") == nil
      assert Value.blank(nil) == nil
    end

    test "any other value stays as it is, a space and false included" do
      assert Value.blank(" ") == " "
      assert Value.blank(false) == false
      assert Value.blank("site") == "site"
      assert Value.blank(0) == 0
    end
  end

  describe "string_keys/1" do
    test "atom, text and number keys all become text; values stay" do
      assert Value.string_keys(%{"b" => %{c: 2}, 3 => :x, a: 1}) ==
               %{"a" => 1, "b" => %{c: 2}, "3" => :x}
    end

    test "an empty map stays empty" do
      assert Value.string_keys(%{}) == %{}
    end
  end

  describe "first_non_nil/1" do
    test "false and 0 count as a value, nil does not" do
      assert Value.first_non_nil([nil, false, 3]) == false
      assert Value.first_non_nil([nil, 0]) == 0
    end

    test "no value gives nil" do
      assert Value.first_non_nil([nil, nil]) == nil
      assert Value.first_non_nil([]) == nil
    end
  end

  describe "downcased/1" do
    test "trims and lowercases a name" do
      assert Value.downcased("  Daily Digest ") == "daily digest"
    end

    test "takes an atom or a number through to_string" do
      assert Value.downcased(:Digest) == "digest"
      assert Value.downcased(12) == "12"
      assert Value.downcased(nil) == ""
    end
  end

  describe "escape_like/1" do
    test "a backslash, a percent and an underscore get a backslash before them" do
      assert Value.escape_like("100%_done\\") == "100\\%\\_done\\\\"
    end

    test "other characters stay" do
      assert Value.escape_like("digest-1") == "digest-1"
    end
  end

  describe "known_role/1" do
    test "each role name gives its atom" do
      for role <- ~w(viewer runner editor publisher) do
        assert Value.known_role(role) == String.to_existing_atom(role)
      end
    end

    test "anything else gives the widest role" do
      assert Value.known_role("owner") == :publisher
      assert Value.known_role(nil) == :publisher
      assert Value.known_role(:viewer) == :publisher
    end
  end
end
