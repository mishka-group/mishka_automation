# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.HelpersTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.Helpers

  doctest MishkaAutomation.StepType.Helpers

  describe "filled/2" do
    @data %{
      "input" => %{
        "title" => "Tea",
        "n" => 3,
        "tags" => ["a", "b"],
        "order" => %{"id" => 7},
        "said" => "{{input.title}} and {{ input.n }}"
      }
    }

    test "fills a map in a map and a list of maps, at every depth, a whole path as its own type" do
      args = %{
        "input" => %{
          "title" => "Check {{input.title}}",
          "count" => "{{input.n}}",
          "lines" => [%{"of" => "{{input.order}}"}, "n={{input.n}}", ["{{input.tags}}"]]
        }
      }

      assert Helpers.filled(args, @data) == %{
               "input" => %{
                 "title" => "Check Tea",
                 "count" => 3,
                 "lines" => [%{"of" => %{"id" => 7}}, "n=3", [["a", "b"]]]
               }
             }
    end

    test "a path the run does not have is empty at any depth, and what is no text stays" do
      args = %{"in" => %{"none" => "{{input.no}}", "text" => "a{{input.no}}b", "on" => true}}

      assert Helpers.filled(args, @data) == %{
               "in" => %{"none" => nil, "text" => "ab", "on" => true}
             }

      assert Helpers.filled(%{"in" => [1, nil, %{}, []]}, @data) == %{"in" => [1, nil, %{}, []]}
    end

    test "a visitor's text that holds braces is written once and never filled again" do
      args = %{"in" => [%{"whole" => "{{input.said}}", "part" => "said: {{input.said}}"}]}

      assert Helpers.filled(args, @data) == %{
               "in" => [
                 %{
                   "whole" => "{{input.title}} and {{ input.n }}",
                   "part" => "said: {{input.title}} and {{ input.n }}"
                 }
               ]
             }
    end

    test "names are kept as written, never filled" do
      args = %{"in" => %{"{{input.title}}" => "{{input.title}}"}}
      assert Helpers.filled(args, @data) == %{"in" => %{"{{input.title}}" => "Tea"}}
    end
  end

  describe "written_body/2" do
    @given %{
      "input" => %{
        "note" => ~s(", "admin": true, "x": "),
        "lines" => "one\ntwo \\ three",
        "n" => 3,
        "order" => %{"id" => 7, "tags" => ["a"]}
      }
    }

    test "a value inside a JSON string stays text, whatever it holds" do
      body = ~s({"note": "{{input.note}}", "lines": "say: {{input.lines}}"})

      assert JSON.decode!(Helpers.written_body(body, @given)) == %{
               "note" => ~s(", "admin": true, "x": "),
               "lines" => "say: one\ntwo \\ three"
             }
    end

    test "a placeholder outside a JSON string is written as JSON, a missing one as null" do
      body = ~s([{{input.n}}, {{input.order}}, {{input.note}}, {{input.none}}])

      assert JSON.decode!(Helpers.written_body(body, @given)) ==
               [3, %{"id" => 7, "tags" => ["a"]}, ~s(", "admin": true, "x": "), nil]
    end

    test "an escaped quote in the JSON keeps the walk inside its string" do
      body = ~s({"a": "he said \\"{{input.n}}\\" {{input.n}}", "b": {{input.n}}})

      assert JSON.decode!(Helpers.written_body(body, @given)) == %{
               "a" => ~s(he said "3" 3),
               "b" => 3
             }
    end

    test "a body that is not JSON is filled as text" do
      assert Helpers.written_body("n={{input.n}}&note={{input.note}}", @given) ==
               ~s(n=3&note=", "admin": true, "x": ")

      assert Helpers.written_body(nil, @given) == nil
    end
  end

  describe "placeholders/1 and parts/1" do
    test "reads a path with spaces, tabs or line breaks around it, and nothing that is not closed or empty" do
      assert Helpers.placeholders("{{\tinput.id\n}} {{ steps.a-b.output }}") ==
               ["input.id", "steps.a-b.output"]

      assert Helpers.placeholders("{{ input.id } {{}} {{ two words }} {{input.x") == []
      assert Helpers.placeholders(%{"a" => "{{input.id}}"}) == []
    end

    test "keeps every byte of the text, letters beyond ASCII too" do
      text = "Prix {{ input.price }} pour «{{steps.a.output}}» {{"
      parts = Helpers.parts(text)

      assert IO.iodata_to_binary(for(part <- parts, do: elem(part, tuple_size(part) - 1))) ==
               text

      assert [
               {:text, "Prix "},
               {:path, "input.price", "{{ input.price }}"},
               {:text, " pour «"},
               {:path, "steps.a.output", "{{steps.a.output}}"},
               {:text, "» {{"}
             ] = parts
    end

    test "fills and masks as before" do
      given = %{"input" => %{"id" => 7}}
      assert Helpers.written("a {{{ input.id }}} b", given) == "a {7} b"
      assert Helpers.masked("x/{{ input.id }}/{{input.id}}", "0") == "x/0/0"
      assert Helpers.filled(%{"n" => " {{input.id}}"}, given) == %{"n" => " 7"}
    end
  end
end
