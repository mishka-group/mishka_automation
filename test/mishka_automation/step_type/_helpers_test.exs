# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.HelpersTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.Helpers

  doctest MishkaAutomation.StepType.Helpers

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
end
