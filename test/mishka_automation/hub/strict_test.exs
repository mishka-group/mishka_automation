# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.StrictTest do
  @moduledoc """
  The sentence of a refusal (`MishkaAutomation.Hub.Strict.sentence/3`) fits the field's own
  rule, read from its `derives`: a number says its range, a text how many letters, a list how
  many items, a choice of types which ones; a field the shape does not declare falls back to a
  plain sentence. Each is the hub's own words through gettext, safe to answer and to log.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.{DoorInput, Error, Message, Open, Strict, Tool}
  alias MishkaAutomation.Hub.OAuth.Request

  defp said(shape, input, where \\ "") do
    {:error, errors} = shape.builder(input)
    Strict.sentence(shape, errors, where)
  end

  describe "a number says its range" do
    test "over, under or not a whole number, the sentence is the same range" do
      for value <- [10_001, 0, -1, "5", 1.5] do
        assert said(Tool.Options, %{"limit" => value}) ==
                 "limit must be a whole number from 1 to 10000."
      end

      assert said(Open.Paging, %{"offset" => 501}) ==
               "offset must be a whole number from 0 to 500."
    end
  end

  describe "a text says its letters, a list its items" do
    test "a text over its length, under it, and a list over its count" do
      assert said(DoorInput.Describe, %{"name" => String.duplicate("n", 201)}, "input") ==
               "input.name is at most 200 letters."

      assert said(DoorInput.LuaEval, %{"script" => String.duplicate("x", 20_001)}) ==
               "script is at most 20000 letters."

      assert said(Request.Token, %{"code_verifier" => "short"}) ==
               "code_verifier is at least 43 letters."

      assert said(Tool.Options, %{"sort" => Enum.to_list(1..21)}) ==
               "sort holds at most 20 items."
    end

    test "a list checked item by item has two bounds, so it is said without one" do
      assert said(Request.Register, %{"redirect_uris" => List.duplicate("x", 11)}) ==
               "redirect_uris is too long."
    end

    test "a nested shape is read with its own derives" do
      long = String.duplicate("v", 257)

      assert {:refused, 1, _code, sentence} =
               Message.check(%{
                 "jsonrpc" => "2.0",
                 "id" => 1,
                 "method" => "tools/call",
                 "params" => %{"name" => String.duplicate("t", 257)}
               })

      assert sentence == "params.name is at most 256 letters."

      assert {:refused, 1, _code, client} =
               Message.check(%{
                 "jsonrpc" => "2.0",
                 "id" => 1,
                 "method" => "initialize",
                 "params" => %{
                   "protocolVersion" => "2025-06-18",
                   "capabilities" => %{},
                   "clientInfo" => %{"name" => "a", "version" => long}
                 }
               })

      assert client == "params.clientInfo.version is at most 256 letters."
    end
  end

  describe "the other rules" do
    test "a choice of types names them, and an unknown shape falls back" do
      assert said(Tool.Options, %{"filter" => "x"}) == "filter is a JSON object or a list."
      assert Strict.sentence(nil, [%{field: :limit, action: :max_len}]) == "limit is too long."
      assert Strict.sentence(nil, [%{field: :limit, action: :min_len}]) == "limit is too short."

      assert Strict.sentence(nil, [%{field: :limit, action: :integer}]) ==
               "limit is a whole number."
    end

    test "an unknown key and a missing one are each said by name" do
      assert said(DoorInput.Describe, %{"zz" => 1}, "input") == "input.zz is not taken here."
      assert said(DoorInput.Describe, %{}, "input") == "input.name is missing."
    end
  end

  describe "the kind of a refusal" do
    defp kind(shape, input) do
      {:error, errors} = shape.builder(input)
      Strict.kind(shape, errors)
    end

    test "an unknown key comes first, then a missing value, then the first wrong one" do
      assert kind(DoorInput.Describe, %{"zz" => 1}) == :unknown

      assert kind(DoorInput.Describe, %{"zz" => 1, "name" => String.duplicate("n", 201)}) ==
               :unknown

      assert kind(DoorInput.Describe, %{}) == :value
    end

    test "a number out of range is a value, a text or list over its bound is too long" do
      for value <- [10_001, -1, "5"],
          do: assert(kind(Tool.Options, %{"limit" => value}) == :value)

      assert kind(Tool.Options, %{"filter" => "x"}) == :value
      assert kind(DoorInput.Status, %{"call" => "not-an-id"}) == :value
      assert kind(DoorInput.LuaDocs, %{"name" => 5}) == :value
      assert kind(DoorInput.Describe, %{"name" => String.duplicate("n", 201)}) == :long
      assert kind(Tool.Options, %{"sort" => Enum.to_list(1..21)}) == :long
      assert kind(Request.Token, %{"code_verifier" => "short"}) == :value
    end

    test "an open object over its size or depth is too long" do
      deep = Enum.reduce(1..33, true, fn _level, inner -> %{"a" => inner} end)
      assert kind(DoorInput.CallTool, %{"name" => "x", "arguments" => deep}) == :long
    end

    test "Error.refusal/2 answers the kind and the error table together" do
      {:error, errors} = Tool.Options.builder(%{"limit" => 10_001})

      assert Error.refusal(Tool.Options, errors) ==
               {:invalid, :value,
                %{
                  "class" => "invalid",
                  "errors" => [
                    %{
                      "code" => "out_of_range",
                      "fields" => ["limit"],
                      "message" => "limit must be a whole number from 1 to 10000."
                    }
                  ]
                }}
    end
  end
end
