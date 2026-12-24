# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantTryTest do
  @moduledoc """
  "Try it" in the talk with the assistant (#326), as a site admin and as a master: the draft is tried
  in the sandbox, what fails is told with a fix as a question, the fix lands after a yes, the second
  try passes, and a person publishes. And what a try refuses.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.{AssistantMessage, Run, Workflow}
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Test.{AI, AssistantPage, BlogDesk, WorkflowAgent}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    # A try waits for its run inside the assistant's own step: the queue is worked while it waits.
    test = self()
    id = "assistant-try-#{System.unique_integer()}"

    :telemetry.attach(
      id,
      Answer.waiting_event(),
      fn _event, _measured, %{run_id: run_id}, _config ->
        send(test, {:tried, run_id})
        drain()
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    %{stand_in: stand_in}
  end

  defp step(id, type, name, settings, more \\ %{}),
    do:
      Map.merge(
        %{"id" => id, "group" => "main", "type" => type, "name" => name, "settings" => settings},
        more
      )

  defp draft!(ctx, steps) do
    create_workflow!(
      %{
        name: "Prices",
        project_id: ctx.project.id,
        draft: %{
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => steps
        }
      },
      opts(ctx)
    )
  end

  defp prices(ctx, code),
    do: [
      step("sum", "script.lua", "Add it up", %{"code" => code}),
      step("send", "http", "Send it on", %{
        "method" => "POST",
        "url" => "https://example.com/prices",
        "body" => "{{steps.sum.output}}"
      }),
      step("ask", "approval", "Ask me", %{
        "prompt" => "Right?",
        "answered_by" => ["user:" <> ctx.admin.id]
      })
    ]

  # `person` asks `text` on their page; `calls` are what the model does, its last words last.
  defp said!(ctx, workflow, person, text, calls) do
    for call <- calls, do: AI.expect_call(ctx.stand_in, call)
    page = AssistantPage.open!(workflow, person)
    assert {:ok, %{run_id: run_id}} = Assistant.ask(page, text, person)
    drain()
    :ok = DocumentSession.close(page.token)
    AssistantMessage.of_run(run_id, ctx.site.id)
  end

  defp tries(workflow, input \\ %{}),
    do: {:tool_call, "workflows-try", %{"input" => %{"id" => workflow.id, "input" => input}}}

  defp fixes(workflow, code),
    do:
      {:tool_call, "workflows-apply",
       %{
         "input" => %{
           "id" => workflow.id,
           "label" => "The fix",
           "ops" => [%{"op" => "set_up_step", "step" => "sum", "settings" => %{"code" => code}}]
         }
       }}

  defp states(%{trial: %{"steps" => steps}}), do: Map.new(steps, &{&1["step"], &1["state"]})

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.admin

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who} tries, says yes to the fix, tries again and publishes", ctx do
      person = person(ctx)
      workflow = draft!(ctx, prices(ctx, ~s|error("No price given")|))

      first =
        said!(ctx, workflow, person, "Try it.", [
          tries(workflow),
          {:text, ~s("Add it up" failed: no price was given. Shall I start from 1?)}
        ])

      assert first.state == :asks
      assert first.changed == []
      assert %{"state" => "failed", "number" => number, "run_id" => run_id} = first.trial
      assert is_integer(number)
      assert states(first) == %{"sum" => "failed", "send" => "skipped", "ask" => "skipped"}
      assert %{"detail" => why} = hd(first.trial["steps"])
      assert why =~ "No price given"

      run = Ash.get!(Run, run_id, tenant: ctx.site.id, authorize?: false)
      assert run.sandbox
      assert run.started_by_id == person.id
      assert run.started_by_kind == :bot

      second =
        said!(ctx, workflow, person, "Yes.", [
          fixes(workflow, "return 1"),
          tries(workflow),
          {:text, "It worked. The call was only written down."}
        ])

      assert second.state == :done
      assert [_changed] = second.changed
      assert states(second) == %{"sum" => "done", "send" => "written", "ask" => "answered"}
      assert second.trial["state"] == "succeeded"
      told = second.run_id |> asked_of(ctx)
      assert told =~ "Tried in the sandbox, failed: Add it up: failed"

      stored = Ash.get!(Workflow, workflow.id, action: :read_any, actor: person)
      assert stored.state == :draft

      assert {:ok, %{state: :active}} =
               MishkaAutomation.Scope.update(stored, :publish, %{}, person)
    end
  end

  # What the model was handed of the talk before.
  defp asked_of(run_id, ctx),
    do: Ash.get!(Run, run_id, tenant: ctx.site.id, authorize?: false).input["talk"]

  test "after a try the same answer changes nothing and tries no second time", ctx do
    workflow = draft!(ctx, prices(ctx, ~s|error("No price given")|))

    answer =
      said!(ctx, workflow, ctx.admin, "Try it.", [
        tries(workflow),
        fixes(workflow, "return 1"),
        tries(workflow),
        {:text, "It failed. Shall I start from 1?"}
      ])

    assert answer.changed == []
    assert_received {:tried, _first}
    refute_received {:tried, _second}

    stored = Ash.get!(Workflow, workflow.id, action: :read_any, actor: ctx.admin)
    assert Enum.find(stored.draft["steps"], &(&1["id"] == "sum"))["settings"]["code"] =~ "error"
  end

  test "a step set to run for real is tried by a person only, and starts nothing", ctx do
    steps = [
      step("write", "ai.generate", "Write it", %{"prompt" => "Hello"}, %{
        "sandbox" => %{"mode" => "run"}
      })
    ]

    workflow = draft!(ctx, steps)

    answer =
      said!(ctx, workflow, ctx.admin, "Try it.", [
        tries(workflow),
        {:text, "A step runs for real, so you start this try."}
      ])

    assert answer.trial == nil
    refute_received {:tried, _run}
    assert [_own] = Run |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "a wait longer than a try ends the try at once, and the step is told as still going",
       ctx do
    workflow = draft!(ctx, [step("pause", "delay", "A day later", %{"seconds" => 86_400})])
    test = self()
    id = "assistant-try-given-#{System.unique_integer()}"

    :telemetry.attach(
      id,
      Answer.given_event(),
      fn _event, %{waited_ms: ms}, _meta, _config -> send(test, {:waited, ms}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)

    answer =
      said!(ctx, workflow, ctx.admin, "Try it.", [
        tries(workflow),
        {:text, "It waits a day before it goes on."}
      ])

    assert answer.trial["state"] == "waiting"
    assert states(answer) == %{"pause" => "waits"}
    assert_received {:waited, ms}
    assert ms < Answer.most()
  end

  test "a try names a tool the person may not use, which the sandbox only writes down",
       ctx do
    BlogDesk.install!()
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_blog, "0.0.0")
    person = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    workflow =
      draft!(ctx, [
        step("posts", "cms.tool_call", "Read the posts", %{"tool" => "blog:blog_post:read"})
      ])

    answer =
      said!(ctx, workflow, person, "Try it.", [
        tries(workflow),
        {:text,
         "It ran in the sandbox, but you may not read the blog, so a real run stops there."}
      ])

    assert %{"steps" => [%{"state" => "written", "detail" => detail}]} = answer.trial
    assert detail =~ "The person this runs as may not"
    _asked = AI.assert_asked(ctx.stand_in)

    assert AI.assert_asked(ctx.stand_in).body |> JSON.encode!() |> unmarked() =~
             "The person this runs as may not"
  end

  test "an agent outside tries it too, and a person without the right starts nothing", ctx do
    workflow = draft!(ctx, prices(ctx, "return 1"))
    :ok = WorkflowAgent.open!(workflow, ctx.admin)

    assert {:ok, answer} =
             WorkflowAgent.call(ctx.admin, ctx.site.id, "workflows.try", %{
               "input" => %{"id" => workflow.id}
             })

    assert inspect(answer) =~ "written"

    viewer = create_user_with_permissions!(["admin:dashboard:blog:*"], site_id: ctx.site.id)

    assert {:refused, _why} =
             WorkflowAgent.call(viewer, ctx.site.id, "workflows.try", %{
               "input" => %{"id" => workflow.id}
             })
  end
end
