# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AnswerFix.ReadsTest do
  @moduledoc """
  What a fix of a changed answer may change by itself (#358): how the answer of one step is read, and
  nothing of what the workflow sends, asks or starts from.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.AnswerFix.Reads

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "main", "name" => "Main", "x" => 8, "rules" => %{}},
      %{
        "key" => "each",
        "name" => "Each",
        "rules" => %{"items" => "steps.list.output.body.items"}
      },
      %{"key" => "people", "name" => "People", "rules" => %{"items" => "input.people"}}
    ],
    "steps" => [
      %{
        "id" => "list",
        "type" => "http",
        "name" => "Price list",
        "group" => "main",
        "settings" => %{"url" => "https://example.com/prices"},
        "checks" => [%{"check" => "rule.answer_shape"}]
      },
      %{
        "id" => "sum",
        "type" => "data.transform",
        "name" => "Pick",
        "group" => "main",
        "settings" => %{"set" => %{"price" => "{{steps.list.output.body.price}}"}}
      },
      %{
        "id" => "send",
        "type" => "http",
        "name" => "Send",
        "group" => "each",
        "settings" => %{
          "url" => "https://example.com/shop",
          "body" => "{{item.price}} of {{steps.list.output.body.items.0.price}}"
        }
      },
      %{
        "id" => "mail",
        "type" => "cms.send_email",
        "name" => "Mail",
        "group" => "people",
        "settings" => %{"to" => "{{item.email}}", "text" => "Hi"}
      }
    ],
    "pipes" => [
      %{
        "from" => "main",
        "to" => "each",
        "condition" => %{"value" => "steps.list.output.body.price"}
      }
    ],
    "metadata" => %{"pipe_ids" => ["p1"]}
  }

  defp step(id, change) do
    update_in(@draft["steps"], fn steps ->
      Enum.map(steps, &if(&1["id"] == id, do: change.(&1), else: &1))
    end)
  end

  defp set(id, key, value), do: step(id, &put_in(&1["settings"][key], value))
  defp only?(after_it), do: Reads.only?(@draft, after_it, "list")

  test "another field of the answer is reading, wherever it stands" do
    assert only?(@draft)

    assert only?(
             set("send", "body", "{{item.amount}} of {{steps.list.output.body.items.0.amount}}")
           )

    assert only?(
             put_in(
               @draft,
               ["pipes", Access.at(0), "condition", "value"],
               "steps.list.output.body.amount"
             )
           )

    assert only?(
             put_in(
               @draft,
               ["groups", Access.at(1), "rules", "items"],
               "steps.list.output.body.rows"
             )
           )

    assert only?(step("send", &%{&1 | "name" => "Send it"}))
    assert only?(set("send", "method", "GET"))
    refute only?(set("send", "method", "POST"))
  end

  test "a step that only reads may be rewritten, added and taken away" do
    assert only?(set("sum", "set", %{"price" => %{"path" => "steps.list.output.body.amount"}}))
    assert only?(update_in(@draft["steps"], &List.delete_at(&1, 1)))

    script = %{
      "id" => "map",
      "type" => "script.lua",
      "group" => "main",
      "settings" => %{"code" => "return 1"}
    }

    assert only?(update_in(@draft["steps"], &List.insert_at(&1, 1, script)))
  end

  test "what is sent, where to and to whom is not reading" do
    refute only?(set("send", "url", "https://elsewhere.example.com"))
    refute only?(set("send", "body", "{{item.price}} of {{input.secret}}"))
    refute only?(set("send", "body", "9 of {{steps.list.output.body.items.0.price}}"))
    refute only?(set("send", "body", "{{item.price}} of {{steps.list.output.headers.cookie}}"))
    refute only?(set("send", "connection", "another"))
    refute only?(set("list", "url", "https://example.com/v2/prices"))
  end

  test "an item of a list that is no part of the answer stays the item it was" do
    refute only?(set("mail", "to", "{{item.other_email}}"))
  end

  test "a step whose name begins like the step's is another step" do
    before = set("send", "body", "{{steps.list_two.output.price}}")
    after_it = set("send", "body", "{{steps.list_two.output.secret}}")
    refute Reads.only?(before, after_it, "list")
  end

  test "checks, a look by a person, the order and the starts are not reading" do
    refute only?(step("list", &Map.delete(&1, "checks")))
    refute only?(step("sum", &Map.put(&1, "review", %{"before" => "level"})))
    refute only?(Map.update!(@draft, "steps", &Enum.reverse/1))
    refute only?(Map.put(@draft, "triggers", [%{"type" => "schedule"}]))
    refute only?(update_in(@draft["steps"], &List.delete_at(&1, 3)))
    refute only?(update_in(@draft["pipes"], &(&1 ++ [%{"from" => "each", "to" => "people"}])))
  end
end
