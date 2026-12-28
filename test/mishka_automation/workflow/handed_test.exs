# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.HandedTest do
  @moduledoc "What a start hands its run, and the steps that read what it does not."
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Builder.TryInput
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Workflow.{Definition, Draft, Handed}

  @nightly %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}
  @webhook %{"type" => "webhook", "settings" => %{"verify" => "none"}}

  defp draft(trigger, message, more \\ %{}) do
    Map.merge(
      %{
        "meta" => %{"name" => "Desk"},
        "triggers" => [trigger],
        "groups" => [%{"key" => "g", "name" => "Desk"}],
        "steps" => [
          %{
            "id" => "say",
            "group" => "g",
            "type" => "flow.log",
            "name" => "Say",
            "settings" => %{"message" => message}
          }
        ]
      },
      more
    )
  end

  defp found(trigger, message, more \\ %{}) do
    assert {:ok, definition} = trigger |> draft(message, more) |> Draft.definition()
    Handed.findings(definition)
  end

  defp declared(field),
    do: %{
      "inputs" => %{
        "fields" => [Map.merge(%{"name" => "post", "label" => "Post", "type" => "string"}, field)]
      }
    }

  test "a schedule hands two times, and a read of anything else holds the publish" do
    assert found(@nightly, "{{input.since}} {{input.scheduled_for}}") == []

    assert [%{id: "say", trigger: 1, holds?: true, reads: ["post.title"]} = one] =
             found(@nightly, "{{input.since}} {{input.post.title}}")

    assert unmarked(one.message) ==
             ~s(It reads input.post.title, which the start "On a schedule" does not hand)

    assert unmarked(one.suggestion) =~ "This start hands input.since, input.scheduled_for."
  end

  test "a value of the workflow's own inputs is there for every start" do
    for trigger <- [@nightly, @webhook],
        field <- [%{"default" => "Hi"}, %{"required" => false}] do
      assert found(trigger, "{{input.post}}", declared(field)) == []
    end
  end

  test "a step behind a rule that asks whether the value is there is fine" do
    ask = fn op ->
      %{
        "id" => "ask",
        "group" => "g",
        "type" => "condition",
        "name" => "Ask",
        "settings" => %{"rules" => [%{"path" => "input.post", "op" => op, "value" => "x"}]}
      }
    end

    with_rule = fn trigger, op ->
      %{"steps" => [say]} = draft(trigger, "{{input.post.title}} {{input.who}}")
      found(trigger, "", %{"steps" => [ask.(op), say]})
    end

    assert [%{id: "say", reads: ["who"]}] = with_rule.(@nightly, "not_empty")
    assert ["ask", "say"] = @nightly |> with_rule.("eq") |> Enum.map(& &1.id)

    # A webhook that sorts its calls by a rule knows what comes.
    assert with_rule.(@webhook, "eq") == []
  end

  test "a start nobody knows the values of before they come is one warning on the start" do
    assert [%{id: nil, trigger: 1, holds?: false, reads: ["post", "who"]} = one] =
             found(@webhook, "{{input.post}} {{input.who}}")

    assert unmarked(one.message) =~ "whether this start hands input.post, input.who"
    assert found(@webhook, "{{trigger.source}}") == []
    assert found(%{"type" => "manual"}, "{{input.post}}") == []
  end

  test "each start is told of its own line, whatever another one hands" do
    %{"steps" => [say]} = draft(@nightly, "{{input.post}}")

    two = %{
      "triggers" => [@nightly, Map.merge(@webhook, %{"key" => "trigger_2", "group" => "h"})],
      "groups" => [%{"key" => "g", "name" => "Desk"}, %{"key" => "h", "name" => "Hook"}],
      "steps" => [say, Map.merge(say, %{"id" => "also", "group" => "h"})]
    }

    told = fn more ->
      @nightly |> found("", Map.merge(two, more)) |> Enum.map(&{&1.trigger, &1.id, &1.reads})
    end

    # Only a call of the webhook gets to "also", which was written for what it brings.
    assert told.(%{}) == [{1, "say", ["post"]}]

    # Once its line joins the other's, a step both reach has to do with what either hands.
    meet = %{"pipes" => [%{"from" => "h", "to" => "g", "kind" => "meet"}]}
    assert told.(meet) == [{1, "say", ["post"]}, {2, nil, ["post"]}]
  end

  test "every kind of start says what it hands" do
    for module <- Plugins.all(:trigger_types), %{type: type} <- [%{type: Plugins.key(module)}] do
      assert function_exported?(module, :gives, 0), "#{type} says nothing of what it hands"
    end
  end

  test "a version that is live is not held to it: it builds as it did" do
    assert {:ok, definition} = @nightly |> draft("{{input.post}}") |> Draft.definition()
    assert {:ok, _again} = definition |> Definition.dump() |> Definition.builder()
  end

  test "the try says which of its values no run of the start has" do
    who = %{site_id: nil}
    filled = @nightly |> draft("{{input.post.title}}") |> TryInput.fill(nil, who)
    assert filled.not_handed == [{"On a schedule", ["post.title"]}]

    assert unmarked(TryInput.said(%{defaults: filled})) =~
             ~s(A run started by "On a schedule" never has input.post.title, so it fails there)

    assert %{not_handed: []} = @webhook |> draft("{{input.post}}") |> TryInput.fill(nil, who)
  end
end
