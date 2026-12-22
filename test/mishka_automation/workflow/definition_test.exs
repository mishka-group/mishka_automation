# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.DefinitionTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text

  doctest MishkaAutomation.Workflow.Definition

  alias MishkaAutomation.StepType.{Approval, Condition, Http}
  alias MishkaAutomation.Workflow.{Definition, Edge, Step, Trigger}

  @url "https://example.com/hook"

  defp fetch,
    do: %{"id" => "fetch", "type" => "http", "name" => "Fetch", "settings" => %{"url" => @url}}

  defp check do
    %{
      "id" => "check",
      "type" => "condition",
      "name" => "Is it there?",
      "settings" => %{
        "rules" => [%{"path" => "steps.fetch.output.status", "op" => "eq", "value" => "200"}]
      }
    }
  end

  defp ask do
    %{
      "id" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }
  end

  defp definition(overrides \\ %{}) do
    Map.merge(
      %{
        "meta" => %{"name" => "  Daily   digest ", "tags" => [" News ", "news", ""]},
        "triggers" => [%{"type" => "schedule", "settings" => %{"cron" => "0 9 * * 1"}}],
        "steps" => [fetch(), check(), ask()],
        "edges" => [
          %{"from" => "fetch", "to" => "check"},
          %{"from" => "check", "to" => "ask", "on" => "true"}
        ]
      },
      overrides
    )
  end

  defp messages({:error, errors}), do: Enum.map_join(errors, " | ", & &1.message)

  test "builds a whole workflow, each part with its own shape" do
    assert {:ok, %Definition{} = built} = Definition.builder(definition())

    assert built.meta.name == "Daily digest"
    assert built.meta.tags == ["news"]

    assert [%Trigger{type: "schedule", settings: %Trigger.Schedule{cron: "0 9 * * 1"}}] =
             built.triggers

    assert [
             %Step{settings: %Http.Settings{}},
             %Step{settings: %Condition.Settings{}},
             %Step{} = ask
           ] = built.steps

    assert %MishkaAutomation.StepType.Human{} = ask.settings
    assert [%Edge{on: "ok"}, %Edge{on: "true"}] = built.edges
    assert built.limits.level == 2
    assert Definition.start(built).id == "fetch"
    assert Approval.check_settings(ask.settings) == :ok
  end

  test "a round trip through storage gives the same definition" do
    {:ok, built} =
      Definition.builder(
        definition(%{
          "inputs" => %{
            "fields" => [%{"name" => "topic", "type" => "string", "label" => "Topic"}]
          }
        })
      )

    stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()
    assert {:ok, ^built} = Definition.builder(stored)
  end

  test "refuses an unknown step type and bad settings, naming the step" do
    unknown = Map.put(fetch(), "type", "teleport")

    assert {:error, [%{step: "fetch"}]} =
             Definition.builder(definition(%{"steps" => [unknown], "edges" => []}))

    bad = put_in(fetch(), ["settings", "url"], "nope")

    assert {:error, [%{step: "fetch"} | _]} =
             Definition.builder(definition(%{"steps" => [bad], "edges" => []}))
  end

  test "runs a step type's own settings check" do
    with_form =
      put_in(ask(), ["settings", "form"], %{
        "fields" => [%{"name" => "why", "type" => "string", "label" => "Why"}]
      })

    result = Definition.builder(definition(%{"steps" => [with_form], "edges" => []}))
    assert {:error, [%{step: "ask"}]} = result
    assert messages(result) =~ "question"

    empty_form = put_in(ask(), ["settings", "form"], %{"fields" => []})
    assert {:ok, _} = Definition.builder(definition(%{"steps" => [empty_form], "edges" => []}))
  end

  test "refuses no steps and two steps with one id" do
    assert {:error, _} = Definition.builder(definition(%{"steps" => [], "edges" => []}))

    result = Definition.builder(definition(%{"steps" => [fetch(), fetch()], "edges" => []}))
    assert {:error, [%{step: "fetch"}]} = result
  end

  test "refuses an edge to a missing step, on a missing outcome, or a second path for one outcome" do
    to_nowhere = definition(%{"edges" => [%{"from" => "fetch", "to" => "ghost"}]})
    assert {:error, [%{edge: 1}]} = Definition.builder(to_nowhere)

    wrong_outcome =
      definition(%{
        "edges" => [
          %{"from" => "fetch", "to" => "check", "on" => "maybe"},
          %{"from" => "check", "to" => "ask", "on" => "true"}
        ]
      })

    assert {:error, [%{edge: 1}]} = Definition.builder(wrong_outcome)

    twice =
      definition(%{
        "edges" => [
          %{"from" => "fetch", "to" => "check"},
          %{"from" => "fetch", "to" => "ask"},
          %{"from" => "check", "to" => "ask", "on" => "true"}
        ]
      })

    assert {:error, [%{edge: 2}]} = Definition.builder(twice)
  end

  test "an error edge is always allowed" do
    edges = [
      %{"from" => "fetch", "to" => "check"},
      %{"from" => "fetch", "to" => "ask", "on" => "error"},
      %{"from" => "check", "to" => "ask", "on" => "true"}
    ]

    assert {:ok, _} = Definition.builder(definition(%{"edges" => edges}))
  end

  test "refuses a step nothing leads to" do
    result = Definition.builder(definition(%{"edges" => [%{"from" => "fetch", "to" => "check"}]}))
    assert {:error, [%{step: "ask"}]} = result
  end

  test "a loop needs a capped edge" do
    loop = [
      %{"from" => "fetch", "to" => "check"},
      %{"from" => "check", "to" => "ask", "on" => "true"},
      %{"from" => "check", "to" => "fetch", "on" => "false"}
    ]

    assert {:error, [%{field: :edges}]} = Definition.builder(definition(%{"edges" => loop}))

    capped = List.update_at(loop, 2, &Map.put(&1, "max_visits", 5))
    assert {:ok, _} = Definition.builder(definition(%{"edges" => capped}))
  end

  test "a condition rule must read a step that exists" do
    wrong =
      put_in(check(), ["settings", "rules"], [%{"path" => "steps.ghost.output", "op" => "empty"}])

    steps = [fetch(), wrong, ask()]
    assert {:error, [%{step: "check"}]} = Definition.builder(definition(%{"steps" => steps}))

    outside = put_in(check(), ["settings", "rules"], [%{"path" => "env.secret", "op" => "empty"}])

    assert {:error, [%{step: "check"}]} =
             Definition.builder(definition(%{"steps" => [fetch(), outside, ask()]}))
  end

  test "a condition rule reads the trigger's data as input, the only root a run holds for it" do
    by_input =
      put_in(check(), ["settings", "rules"], [%{"path" => "input.title", "op" => "empty"}])

    assert {:ok, _} = Definition.builder(definition(%{"steps" => [fetch(), by_input, ask()]}))

    by_trigger =
      put_in(check(), ["settings", "rules"], [%{"path" => "trigger.title", "op" => "empty"}])

    assert {:error, [%{step: "check", message: message}]} =
             Definition.builder(definition(%{"steps" => [fetch(), by_trigger, ask()]}))

    assert message =~ "input"
  end

  test "a rule's bad path is said while another step does not build" do
    by_trigger =
      put_in(check(), ["settings", "rules"], [%{"path" => "trigger.title", "op" => "empty"}])

    unset = put_in(ask(), ["settings", "prompt"], "")

    {:error, errors} = Definition.builder(definition(%{"steps" => [fetch(), by_trigger, unset]}))

    assert [%{step: "check", rule: "rule_path", rule_at: 1}] =
             Enum.filter(errors, &(&1[:rule] == "rule_path"))

    assert Enum.any?(errors, &(&1[:step] == "ask"))
  end

  test "checks the trigger by its type" do
    for {trigger, ok?} <- [
          {%{"type" => "manual"}, true},
          {%{"type" => "manual", "settings" => %{"x" => 1}}, false},
          {%{"type" => "schedule", "settings" => %{"cron" => "every day"}}, false},
          {%{
             "type" => "schedule",
             "settings" => %{"cron" => "0 9 * * *", "timezone" => "Mars/Base"}
           }, false},
          {%{"type" => "webhook"}, true},
          {%{"type" => "event", "settings" => %{"event" => "blog:post:published"}}, true},
          {%{"type" => "event", "settings" => %{"event" => "published"}}, false},
          {%{"type" => "chat", "settings" => %{"channel" => "#ops"}}, true},
          {%{"type" => "signal", "settings" => %{"name" => "billing.paid"}}, true},
          {%{"type" => "email"}, false}
        ] do
      result = Definition.builder(definition(%{"triggers" => [trigger]}))
      assert match?({:ok, _}, result) == ok?, inspect(trigger)
    end
  end

  test "keeps a list of triggers, the first the main start, and round-trips through storage" do
    triggers = [
      %{"type" => "schedule", "settings" => %{"cron" => "0 9 * * 1"}},
      %{"type" => "webhook", "key" => "trigger_2", "group" => "later", "entry" => "ask"}
    ]

    assert {:ok, built} = Definition.builder(definition(%{"triggers" => triggers}))

    assert [
             %Trigger{type: "schedule", key: "trigger", entry: "fetch"},
             %Trigger{
               type: "webhook",
               key: "trigger_2",
               entry: "ask",
               settings: %Trigger.Webhook{}
             }
           ] = built.triggers

    stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()

    assert [%{"key" => "trigger"}, %{"key" => "trigger_2", "group" => "later"}] =
             stored["triggers"]

    assert {:ok, ^built} = Definition.builder(stored)
  end

  test "refuses no triggers, too many, and a trigger error keeps its place" do
    for none <- [[], nil] do
      result = Definition.builder(definition(%{"triggers" => none}))
      assert {:error, _} = result
      assert unmarked(messages(result)) =~ "A workflow needs at least one trigger."
    end

    assert {:error, _} = Definition.builder(Map.delete(definition(), "triggers"))

    many = for n <- 1..21, do: %{"type" => "webhook", "group" => "g#{n}"}

    assert unmarked(messages(Definition.builder(definition(%{"triggers" => many})))) =~
             "at most 20"

    bad = [%{"type" => "manual"}, %{"type" => "schedule", "group" => "b", "settings" => %{}}]
    assert {:error, errors} = Definition.builder(definition(%{"triggers" => bad}))
    assert Enum.all?(errors, &(&1[:trigger] == 2))
  end

  test "every trigger after the main one has its own key, and the main one's is trigger" do
    unnamed = [%{"type" => "manual"}, %{"type" => "webhook", "entry" => "ask"}]
    assert {:error, [%{trigger: 2}]} = Definition.builder(definition(%{"triggers" => unnamed}))

    twice = [%{"type" => "manual"}, %{"type" => "webhook", "key" => "trigger", "entry" => "ask"}]

    assert {:error, [%{field: :triggers}]} =
             Definition.builder(definition(%{"triggers" => twice}))

    renamed = [%{"type" => "manual", "key" => "first"}]
    assert {:error, [%{trigger: 1}]} = Definition.builder(definition(%{"triggers" => renamed}))

    bad_key = [
      %{"type" => "manual"},
      %{"type" => "webhook", "key" => "Two words", "entry" => "ask"}
    ]

    assert {:error, [%{trigger: 2} | _]} =
             Definition.builder(definition(%{"triggers" => bad_key}))
  end

  test "every start has an entry step, said on that start" do
    none = [%{"type" => "manual"}, %{"type" => "webhook", "key" => "hook"}]
    assert {:error, [%{trigger: 2}]} = Definition.builder(definition(%{"triggers" => none}))

    missing = [%{"type" => "manual"}, %{"type" => "webhook", "key" => "hook", "entry" => "gone"}]
    assert {:error, [%{trigger: 2}]} = Definition.builder(definition(%{"triggers" => missing}))
  end

  defp two_lines do
    definition(%{
      "triggers" => [
        %{"type" => "manual"},
        %{"type" => "webhook", "key" => "hook", "entry" => "ask"}
      ],
      "edges" => [%{"from" => "fetch", "to" => "check"}]
    })
  end

  test "a step is reached from some start's entry, and each start has its own line" do
    assert {:error, [%{step: "ask", rule: "unreached"}]} =
             two_lines() |> Map.put("triggers", [%{"type" => "manual"}]) |> Definition.builder()

    assert {:ok, built} = Definition.builder(two_lines())

    assert Definition.start(built).id == "fetch"
    assert Definition.start(built, nil).id == "fetch"
    assert Definition.start(built, "hook").id == "ask"
    assert Definition.start(built, "nope") == nil
    assert %Trigger{type: "webhook"} = Definition.trigger(built, "hook")

    assert Definition.line(built, "trigger") == MapSet.new(["fetch", "check"])
    assert Definition.line(built, "hook") == MapSet.new(["ask"])
    assert Definition.line(built, "nope") == MapSet.new()
  end

  test "a step reads no step its start's line never passes, named by the start" do
    meeting =
      Map.put(two_lines(), "edges", [
        %{"from" => "fetch", "to" => "check"},
        %{"from" => "ask", "to" => "check", "on" => "approved"}
      ])

    assert {:error, [%{step: "check", rule: "line_read", message: message}]} =
             Definition.builder(meeting)

    assert unmarked(message) ==
             "Is it there? reads Fetch, but runs from trigger 2 never pass Fetch."

    assert {:ok, _built} =
             meeting
             |> Map.put("triggers", [%{"type" => "manual"}])
             |> Map.put("edges", [
               %{"from" => "fetch", "to" => "check"},
               %{"from" => "check", "to" => "ask", "on" => "true"}
             ])
             |> Definition.builder()
  end

  test "a rule reads the start and the type of the trigger a run began at, and the run's number" do
    rule = fn path ->
      put_in(check(), ["settings", "rules"], [%{"path" => path, "op" => "eq", "value" => "x"}])
    end

    assert [] = Definition.path_errors([rule.("trigger.start")])
    assert [] = Definition.path_errors([rule.("trigger.type")])
    assert [%{rule: "rule_path"}] = Definition.path_errors([rule.("trigger.secret")])

    assert [] = Definition.path_errors([rule.("run.number")])
    assert [%{rule: "rule_path"}] = Definition.path_errors([rule.("run.state")])
  end

  test "needs a name" do
    assert {:error, _} = Definition.builder(Map.delete(definition(), "meta"))
    assert {:error, _} = Definition.builder(definition(%{"meta" => %{"name" => "  "}}))
  end

  test "refuses unknown keys and out-of-range limits" do
    assert {:error, _} = Definition.builder(Map.put(definition(), "secret", "x"))
    assert {:error, _} = Definition.builder(definition(%{"limits" => %{"level" => 5}}))

    assert {:error, _} =
             Definition.builder(definition(%{"limits" => %{"max_run_seconds" => 3_000_000}}))
  end

  test "keeps metadata keys as given" do
    {:ok, built} = Definition.builder(definition(%{"metadata" => %{"made_by" => "import"}}))
    assert built.metadata == %{"made_by" => "import"}
  end

  test "what a step reads is found inside nested settings, as its run fills them" do
    args = %{
      "input" => %{"title" => "On {{input.id}}", "of" => [%{"n" => "{{steps.a.output.n}}"}]}
    }

    step = %{"type" => "cms.tool_call", "settings" => %{"tool" => "x.y", "args" => args}}

    assert step |> MishkaAutomation.Workflow.Definition.uses() |> Enum.sort() == [
             {"input.id", nil},
             {"steps.a.output.n", nil}
           ]
  end
end
