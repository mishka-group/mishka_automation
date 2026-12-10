# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepFallbackTest do
  @moduledoc """
  A step's own "If it still fails" (`fallback`): once its tries are used up, its failure takes
  the fallback it names instead of its group's rules, in a group that runs in order.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Workflow.Draft

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    Work.reset()
  end

  setup :automation_site

  defp work(id, group, fallback \\ nil) do
    %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => group,
      "retry" => %{"max_attempts" => 1},
      "fallback" => fallback
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp draft(steps, rules \\ %{}, pipes \\ []) do
    oops = if pipes == [], do: [], else: [%{"key" => "oops", "name" => "Oops"}]
    handle = if pipes == [], do: [], else: [work("handle", "oops")]

    %{
      "meta" => %{"name" => "Still fails"},
      "triggers" => [%{"type" => "manual"}],
      "groups" =>
        [
          %{"key" => "main", "name" => "Main", "rules" => rules},
          %{"key" => "after", "name" => "After"}
        ] ++
          oops,
      "steps" => steps ++ [work("last", "after")] ++ handle,
      "pipes" => [%{"from" => "main", "to" => "after"} | pipes]
    }
  end

  defp run!(ctx, draft, input) do
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  @tag :capture_log
  test "carry on goes on to the next step of its group, handing its failure on", ctx do
    steps = [work("one", "main", "carry_on"), work("two", "main")]
    run = run!(ctx, draft(steps), %{"fail_steps" => ["one"]})

    assert run.state == :succeeded
    assert run.data["steps"]["one"]["outcome"] == "error"
    assert run.data["steps"]["two"]["outcome"] == "ok"
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end

  @tag :capture_log
  test "carry on on the last step goes where its group's pipes go", ctx do
    steps = [work("one", "main"), work("two", "main", "carry_on")]
    run = run!(ctx, draft(steps), %{"fail_steps" => ["two"]})

    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end

  @tag :capture_log
  test "without its own choice a failure follows its group: the run fails", ctx do
    steps = [work("one", "main"), work("two", "main")]
    run = run!(ctx, draft(steps), %{"fail_steps" => ["one"]})

    assert run.state == :failed
    refute get_in(run.data, ["steps", "two"])
  end

  @tag :capture_log
  test "its own choice comes before its group's retry, which still serves the other steps",
       ctx do
    steps = [work("one", "main", "fail"), work("two", "main")]
    run = run!(ctx, draft(steps, %{"retry" => %{"times" => 1}}), %{"fail_steps" => ["one"]})

    assert run.state == :failed
    assert Work.effects()["#{run.id}:one:1"] == 1
    refute Map.has_key?(Work.effects(), "#{run.id}:one:2")

    run = run!(ctx, draft(steps, %{"retry" => %{"times" => 1}}), %{"fail_once" => ["two"]})
    assert run.state == :succeeded
  end

  @tag :capture_log
  test "pipe takes its group's If-it-fails pipe from a step before the last", ctx do
    steps = [work("one", "main", "pipe"), work("two", "main")]
    oops = [%{"from" => "main", "to" => "oops", "on" => "error"}]
    run = run!(ctx, draft(steps, %{}, oops), %{"fail_steps" => ["one"]})

    assert run.state == :succeeded
    assert run.data["steps"]["handle"]["outcome"] == "ok"
    refute get_in(run.data, ["steps", "two"])
  end

  test "ask a person makes a card step for it, and an unknown key is refused on its step" do
    {:ok, attrs} = Draft.compile(draft([work("one", "main", "ask"), work("two", "main")]))
    recover = Enum.find(attrs["steps"], &(&1["type"] == "recover"))

    assert recover["group"] == "main"
    assert Enum.any?(attrs["edges"], &(&1["from"] == "one" and &1["to"] == recover["id"]))

    assert {:error, [%{step: "one"}]} =
             Draft.compile(draft([work("one", "main", "nobody.knows"), work("two", "main")]))
  end
end
