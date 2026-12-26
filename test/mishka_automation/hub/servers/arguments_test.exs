# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.ArgumentsTest do
  @moduledoc """
  Whether a call's arguments are ones an outside server's tool takes, by the schema the server gave:
  each that is missing, not taken or of the wrong kind is named, and a schema that is none still
  holds the call to its names.
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{Error, Tool}
  alias MishkaAutomation.Hub.Servers.Arguments

  @order %{
    "type" => "object",
    "required" => ["sku"],
    "additionalProperties" => false,
    "properties" => %{
      "sku" => %{"type" => "string"},
      "count" => %{"type" => "integer", "minimum" => 1, "maximum" => 9},
      "gift" => %{"type" => "boolean"},
      "size" => %{"enum" => ["small", "large"]},
      "to" => %{"$ref" => "#/$defs/address"},
      "lines" => %{"type" => "array", "items" => %{"type" => "string"}}
    },
    "$defs" => %{
      "address" => %{
        "type" => "object",
        "required" => ["city"],
        "additionalProperties" => false,
        "properties" => %{"city" => %{"type" => "string"}}
      }
    }
  }

  defp refusal(args, schema \\ @order, opts \\ []),
    do:
      Arguments.refusal(
        struct(Tool, name: "outside:shop:order", server_id: "one", input_schema: schema),
        args,
        opts
      )

  defp said(args, schema \\ @order, opts \\ []) do
    {:invalid, _kind, table} = refusal(args, schema, opts)
    unmarked(Error.sentence_of(table))
  end

  test "names what is missing and what is not taken, and says once what the tool takes" do
    assert {:invalid, :unknown, %{"class" => "invalid", "errors" => errors}} =
             refusal(%{"body" => %{"sku" => "a-1"}})

    assert [
             %{"code" => "required", "fields" => ["sku"], "message" => missing},
             %{"code" => "unknown_key", "fields" => ["body"], "message" => unknown}
           ] = errors

    assert unmarked(missing) ==
             "sku is required. This tool takes: sku, count, gift, lines, size, to."

    assert unmarked(unknown) == "body is not taken here."
  end

  test "names a value of the wrong kind, out of its bounds or inside another one" do
    for {more, sentence} <- [
          {%{"count" => "two"}, "count must be a whole number."},
          {%{"count" => 0}, "count is at least 1."},
          {%{"count" => 10}, "count is at most 9."},
          {%{"size" => "huge"}, "size is not a value this tool takes."},
          {%{"lines" => ["a", 2]}, "lines.1 must be text."},
          {%{"to" => %{}}, "to.city is required."},
          {%{"to" => %{"city" => "Rome", "zip" => 1}}, "to.zip is not taken here."}
        ] do
      assert said(Map.put(more, "sku", "a-1")) =~ sentence
    end
  end

  test "takes what the schema takes, and an optional argument sent as null" do
    refute refusal(%{"sku" => "a-1", "count" => 2, "to" => %{"city" => "Rome"}})
    refute refusal(%{"sku" => "a-1", "count" => nil})
    assert said(%{"sku" => nil}) =~ "sku is required."
    refute Arguments.refusal(struct(Tool, name: "blog:post:read"), %{"any" => 1})
  end

  test "leaves a plain value written as a text to the server for a step, never one that is none" do
    given = %{"sku" => 7, "count" => "2", "gift" => "true"}
    refute refusal(given, @order, loose: true)
    assert said(given) =~ "count must be a whole number."

    assert said(%{given | "count" => "two"}, @order, loose: true) ==
             "count must be a whole number."

    assert said(%{"count" => "2"}, @order, loose: true) =~ "sku is required."
  end

  test "a schema that is none holds a call to its names alone" do
    for broken <- [
          %{"count" => %{"enum" => 3}},
          %{"count" => %{"type" => "widget"}},
          %{"count" => %{"minimum" => 1, "exclusiveMinimum" => true}},
          %{"count" => %{"pattern" => "(a"}},
          %{"count" => %{"dependentRequired" => 1}},
          %{"count" => %{"$ref" => "https://api.shop.example/other.json"}}
        ] do
      schema = put_in(@order["properties"], Map.merge(@order["properties"], broken))
      refute refusal(%{"sku" => "a-1", "count" => "any"}, schema)
      assert said(%{"cuont" => 1}, schema) =~ "sku is required."
      assert said(%{"cuont" => 1}, schema) =~ "cuont is not taken here."
    end

    refute refusal(%{"a" => 1}, %{"properties" => 1, "required" => 2, "$schema" => 3})
  end

  test "makes no atom of the server's words and calls nothing they name" do
    word = "never_an_atom_" <> Integer.to_string(System.unique_integer([:positive]))

    for cast <- [["Elixir.JSV.Cast", "string_to_atom"], ["Elixir.System", "pid"]] do
      schema = %{
        "type" => "object",
        "properties" => %{word => %{"type" => "string", "x-jsv-cast" => cast}}
      }

      refute refusal(%{word => word}, schema)
    end

    assert_raise ArgumentError, fn -> String.to_existing_atom(word) end
  end
end
