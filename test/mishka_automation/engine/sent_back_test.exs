# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.SentBackTest.Write do
  @moduledoc false
  use MishkaAutomation.StepType,
    key: "test.write",
    label: "Write",
    summary: "Answers which draft it wrote and why it was asked for it.",
    kind: :tool,
    effect: :none,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, context) do
    back = context[:sent_back] && Map.new(context.sent_back, fn {k, v} -> {to_string(k), v} end)
    {:ok, %{outcome: "ok", output: %{"text" => "draft #{context.visit}", "back" => back}}}
  end
end

defmodule MishkaAutomation.Test.Hooks.WriteSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Engine.SentBackTest.Write]}}
end

defmodule MishkaAutomation.Engine.SentBackTest do
  @moduledoc """
  A round a loop or a person sends a step back for carries why (#12): the step that sent it back,
  what that one said and what the step itself answered before, in its context; an AI step's prompt
  says it with nothing written for it.
  """
  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Wait

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WriteSteps)
  end

  setup :automation_site

  defp step(id, type, settings),
    do: %{
      "id" => id,
      "group" => id,
      "type" => type,
      "name" => "The #{id}",
      "settings" => settings
    }

  # The check always finds the text too long, so the loop runs its rounds and then goes on.
  defp draft(write, check \\ nil) do
    check = check || step("check", "flow.log", %{"message" => "Too long."})
    condition = %{"value" => "steps.check.outcome", "is" => "not_empty"}

    %{
      "meta" => %{"name" => "Write and check"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(write check after), do: %{"key" => key, "name" => key}),
      "steps" => [write, check, step("after", "test.write", %{})],
      "pipes" => [
        %{"from" => "write", "to" => "check"},
        %{
          "from" => "check",
          "to" => "write",
          "kind" => "loop",
          "max_visits" => 2,
          "at_cap" => "pipe",
          "keep_rounds" => true,
          "condition" => condition
        },
        %{"from" => "check", "to" => "after"}
      ]
    }
  end

  defp run!(ctx, draft) do
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "the step a loop goes back to is handed what the check said and its own answer before",
       ctx do
    run = run!(ctx, draft(step("write", "test.write", %{})))
    assert run.state == :succeeded

    assert [%{"output" => first}, %{"output" => second}] = run.data["steps"]["write"]["rounds"]
    assert first == %{"text" => "draft 1", "back" => nil}

    assert %{
             "from" => "check",
             "name" => "The check",
             "said" => %{"message" => "Too long."},
             "before" => %{"text" => "draft 1"}
           } = second["back"]

    # The way on is no way back.
    assert run.data["steps"]["after"]["output"]["back"] == nil
  end

  test "a person who asks for changes is read by the step they chose, in that round only", ctx do
    ask =
      step("check", "approval", %{
        "prompt" => "Good?",
        "answered_by" => ["user:" <> ctx.admin.id]
      })

    draft =
      "write"
      |> step("test.write", %{})
      |> draft(ask)
      |> Map.put("pipes", [
        %{"from" => "write", "to" => "check"},
        %{"from" => "check", "to" => "after", "on" => "approved"}
      ])

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    answer_card!(run, %{"answer" => "changes", "back_to" => "write", "note" => "Shorter."}, ctx)
    drain()

    run = MishkaAutomation.get_run!(run.id, opts(ctx))

    assert %{"back" => %{"from" => "check", "outcome" => "changes", "said" => said}} =
             run.data["steps"]["write"]["output"]

    assert said["note"] == "Shorter."
  end

  defp answer_card!(run, answer, ctx) do
    [wait] = Wait |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))
    MishkaAutomation.answer_wait!(wait, answer, opts(ctx))
  end

  describe "an AI step" do
    setup do
      %{stand_in: AI.stand_in!()}
    end

    defp asked(ctx) do
      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        models: ["stand-in-small"],
        fallback: false
      )

      for text <- ["A long text", "A text"], do: AI.expect_call(ctx.stand_in, {:text, text})
    end

    defp messages(ctx) do
      for _call <- 1..2, do: JSON.encode!(AI.assert_asked(ctx.stand_in).body["messages"])
    end

    test "reads why it is asked again with nothing written for it in its prompt", ctx do
      asked(ctx)
      run = run!(ctx, draft(step("write", "ai.generate", %{"prompt" => "Write about tea."})))
      assert run.state == :succeeded

      assert [first, second] = messages(ctx)
      refute first =~ "asked again"
      assert second =~ "Write about tea."
      assert second =~ "Why you are asked again"
      assert second =~ "Too long."
      assert second =~ "Your answer before"
      assert second =~ "A long text"
    end
  end
end
