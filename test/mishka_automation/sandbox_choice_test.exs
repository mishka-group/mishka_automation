# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SandboxChoiceTest do
  @moduledoc """
  What a step's author picks for the sandbox in the Builder (`MishkaAutomation.Workflow.Step.Sandbox`)
  and what a step type gives it (`sample/2`, `sandbox_warnings/2`, `sandbox_runs`): an answer the
  step gives in place of running, an `error` answer that takes the failure path at once, a step
  that really runs in its test place, a sample output a later step reads, a choice the type does
  not allow refused, and the lines `MishkaAutomation.Engine.Sandbox.Ready` says before a try.
  """
  # The job queue, the plugin event and the telemetry handlers are every test's.
  use MishkaAutomation.Test.Case, async: false

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Builder.{StepSandbox, Typed}
  alias MishkaAutomation.Engine.Sandbox
  alias MishkaAutomation.Engine.Sandbox.Ready
  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomation.Workflow.Definition
  alias MishkaAutomationWeb.Workflow.Actions

  require Ash.Query

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.MessageSteps)
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(name: "Chats", actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project, opts: [actor: admin, tenant: site.id]}
  end

  defp message(sandbox \\ nil, settings \\ %{}) do
    %{
      "id" => "tell",
      "type" => "test.message",
      "name" => "Tell the team",
      "retry" => %{"max_attempts" => 3},
      "settings" => Map.merge(%{"chat" => "team", "test_chat" => "test-room"}, settings)
    }
    |> then(&if(sandbox, do: Map.put(&1, "sandbox", sandbox), else: &1))
  end

  defp after_step(id \\ "after"),
    do: %{
      "id" => id,
      "type" => "condition",
      "name" => "Read it",
      "settings" => %{
        "match" => "all",
        "rules" => [%{"path" => "steps.tell.output.message_id", "op" => "eq", "value" => "1"}]
      }
    }

  # "tell" sits in group "g"; every other step in group "h", which a pipe from "g" enters on `on`.
  defp draft(steps, on \\ nil) do
    {tell, others} = Enum.split_with(steps, &(&1["id"] == "tell"))

    groups =
      [%{"key" => "g", "name" => "g"}] ++
        for(_ <- others |> Enum.take(1), do: %{"key" => "h", "name" => "h"})

    pipes = for _ <- others |> Enum.take(1), do: pipe(on)

    %{
      "meta" => %{"name" => "Chat"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups,
      "steps" =>
        Enum.map(tell, &Map.put(&1, "group", "g")) ++ Enum.map(others, &Map.put(&1, "group", "h")),
      "pipes" => pipes
    }
  end

  defp pipe("error"), do: %{"from" => "g", "to" => "h", "kind" => "failure", "on" => "error"}
  defp pipe(on), do: %{"from" => "g", "to" => "h", "on" => on}

  defp workflow!(ctx, steps, on \\ nil) do
    published_workflow!(
      [name: "Chat", project_id: ctx.project.id, draft: draft(steps, on)],
      ctx.opts
    )
  end

  defp try!(ctx, workflow, stand_ins \\ %{}) do
    run =
      start_run!(%{workflow_id: workflow.id, sandbox: true, stand_ins: stand_ins}, ctx.opts)

    drain()

    steps = StepRun |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(ctx.opts)
    {Ash.get!(Run, run.id, ctx.opts), steps}
  end

  defp step(steps, id), do: Enum.find(steps, &(&1.step_id == id))

  test "a written-down step hands on its type's sample, so a later step reads it", ctx do
    ref = watch_telemetry([[:mishka_automation_test, :message_sent]])

    workflow =
      workflow!(ctx, [message(), after_step()], "sent")

    {run, steps} = try!(ctx, workflow)

    assert run.state == :succeeded
    tell = step(steps, "tell")
    assert tell.recorded

    assert tell.output == %{
             "message_id" => 1,
             "chat" => "team",
             "sample" => true,
             "recorded" => true,
             "would" => %{"chat" => "team", "text" => "hello"}
           }

    assert step(steps, "after").outcome == "true"
    refute_received {[:mishka_automation_test, :message_sent], ^ref, _, _}
  end

  test "the step's own answer from the Builder stands in, and a run's stand-in wins over it",
       ctx do
    answer = %{"mode" => "answer", "outcome" => "blocked", "output" => %{"why" => "muted"}}
    workflow = workflow!(ctx, [message(answer)])

    {_run, steps} = try!(ctx, workflow)

    assert %{outcome: "blocked", output: %{"why" => "muted", "stand_in" => true}} =
             step(steps, "tell")

    {_run, steps} = try!(ctx, workflow, %{"tell" => %{"outcome" => "sent", "output" => %{}}})
    assert step(steps, "tell").outcome == "sent"
  end

  test "an error answer fails the step at once, with no retry, and takes its error path", ctx do
    error = %{"mode" => "answer", "outcome" => "error", "output" => %{"message" => "Bot kicked"}}

    with_path =
      workflow!(ctx, [message(error), after_step()], "error")

    {run, steps} = try!(ctx, with_path)
    assert run.state == :succeeded
    assert Enum.count(steps, &(&1.step_id == "tell")) == 1
    assert step(steps, "tell").error == "Bot kicked"
    assert step(steps, "after")

    {run, steps} = try!(ctx, workflow!(ctx, [message(error)]))
    assert run.state == :failed
    assert Enum.count(steps, &(&1.step_id == "tell")) == 1
    assert run.error =~ "Bot kicked"
  end

  test "Run it for real sends to the type's test place, told by telemetry", ctx do
    ref =
      watch_telemetry([
        [:mishka_automation_test, :message_sent],
        [:mishka_cms, :automation_sandbox, :real]
      ])

    {run, steps} = try!(ctx, workflow!(ctx, [message(%{"mode" => "run"})]))

    assert run.state == :succeeded

    assert %{outcome: "sent", recorded: false, output: %{"chat" => "test-room"}} =
             step(steps, "tell")

    assert_received {[:mishka_automation_test, :message_sent], ^ref, %{},
                     %{chat: "test-room", text: "hello"}}

    assert_received {[:mishka_cms, :automation_sandbox, :real], ^ref, %{},
                     %{step_id: "tell", type: "test.message"}}

    assert Sandbox.reached(step(steps, "tell")) == :outside
    assert Ready.for_real(draft([message(%{"mode" => "run"})])).outside == ["Tell the team"]
    assert Ready.for_real(draft([message()])) == %{model: [], outside: []}
  end

  test "a failed model step asked its model only when a call of it is kept" do
    failed = %{type: "ai.generate", state: :failed, recorded: false}
    assert Sandbox.reached(Map.put(failed, :model_calls, 1)) == :model
    assert Sandbox.reached(Map.put(failed, :model_calls, 0)) == :outside
    assert Sandbox.reached(failed) == :outside
    assert Sandbox.reached(%{failed | state: :succeeded}) == :model
    assert Sandbox.reached(%{failed | recorded: true}) == nil
    assert Sandbox.reached(%{failed | type: "condition"}) == nil
  end

  test "a choice the step's type does not allow is a problem of the draft", _ctx do
    bad_outcome = %{"mode" => "answer", "outcome" => "nope"}
    assert {:error, [error | _]} = Definition.build_step(message(bad_outcome))
    assert error.rule == "sandbox"
    assert error.message =~ "sent, blocked, error"

    wait = %{
      "id" => "wait",
      "type" => "delay",
      "name" => "Wait",
      "settings" => %{"seconds" => 60},
      "sandbox" => %{"mode" => "answer", "outcome" => "ok"}
    }

    assert {:ok, _step} = Definition.build_step(wait)

    post = %{
      "id" => "post",
      "type" => "http",
      "name" => "Post it",
      "settings" => %{"url" => "https://example.test", "method" => "POST"},
      "sandbox" => %{"mode" => "run"}
    }

    assert {:error, [error | _]} = Definition.build_step(post)
    assert error.message =~ "cannot run for real"
  end

  test "Ready says a step an agent does is written down, as the sandbox does with it" do
    ask = %{
      "id" => "ask",
      "type" => "agent.session",
      "name" => "Ask",
      "settings" => %{"task" => "Name a city"}
    }

    assert [%{level: :info, text: text}] = Ready.lines(draft([ask]))
    assert text =~ "no agent is asked"
    refute text =~ "waits for real"

    for_real = Ready.lines(draft([Map.put(ask, "sandbox", %{"mode" => "run"})]))
    assert Enum.any?(for_real, &(&1.text =~ "waits for an agent"))
  end

  test "Ready says what to set up before a try, warnings first" do
    read_later = draft([message(nil, %{"test_chat" => nil}), after_step()])
    lines = Ready.lines(read_later)

    assert [%{level: :warning, step: "tell", text: "No test chat is set."} | rest] = lines
    assert Enum.any?(rest, &(&1.step == "tell" and &1.text =~ "only written down"))

    no_sample = %{
      "id" => "work",
      "type" => "http",
      "name" => "Post it",
      "settings" => %{"url" => "https://example.test", "method" => "POST"}
    }

    reads_work =
      put_in(after_step(), ["settings", "rules"], [
        %{"path" => "steps.work.output.status", "op" => "eq", "value" => "1"}
      ])

    assert [%{level: :warning, step: "work", text: text} | _] =
             Ready.lines(draft([no_sample, reads_work]))

    assert text =~ "a later step reads its output"

    error = %{"mode" => "answer", "outcome" => "error"}

    assert [%{level: :warning, text: text}] =
             Ready.step_lines(draft([message(error)]), "tell")

    assert text =~ "the run fails there"

    assert [%{level: :warning, text: text}] =
             Ready.step_lines(draft([message(%{"mode" => "run"})]), "tell")

    assert text =~ "really runs"

    assert [%{level: :info}] =
             Ready.step_lines(draft([message()]), "tell",
               stand_ins: %{"tell" => %{"outcome" => "sent"}}
             )
  end

  test "what a step type asks is said once for the workflow, with the names of its steps" do
    real = fn id, name ->
      %{
        "id" => id,
        "type" => "ai.generate",
        "name" => name,
        "settings" => %{"prompt" => "x"},
        "sandbox" => %{"mode" => "run"}
      }
    end

    draft = draft([real.("a", "Write"), real.("b", "Check")])

    assert [%{level: :warning, steps: ["Write", "Check"], text: text}] =
             draft |> Ready.lines() |> Enum.filter(&(&1.text =~ "calls the model"))

    assert text =~ "counts against the site's budgets"
    assert [%{steps: [], text: ^text} | _own] = Ready.step_lines(draft, "a")

    html =
      render_component(&MishkaAutomationWeb.Builder.Parts.sandbox_lines/1,
        lines: Ready.lines(draft)
      )

    assert unmarked(html) =~ "Steps: Write, Check."
    assert [_once] = Regex.scan(~r/calls the model and counts/, html)
  end

  test "Run now says which steps cost money, and nothing for a workflow that asks no model" do
    ask = %{"id" => "a", "type" => "ai.generate", "name" => "Write", "settings" => %{}}
    workflow = &%MishkaAutomation.Workflow{live_version: nil, draft: draft(&1)}

    note = Actions.models_note(workflow.([ask, message()]))
    assert unmarked(note) =~ "This step calls a model, and a run outside the sandbox pays for it"
    assert unmarked(note) =~ "Write"
    refute unmarked(note) =~ "Tell"

    own = &%{ask | "name" => "Sort", "settings" => Map.put(&1, "work", "mine")}
    assert workflow.([own.(%{"if_off" => "stop"})]) |> Actions.models_note() == nil

    note = [ask, own.(%{})] |> workflow.() |> Actions.models_note() |> unmarked()
    assert note =~ "pays for it: Write. A coding agent does this step. Only when none takes it"
    assert note =~ ~r/a model of the site answer.*: Sort\.$/

    html =
      render_component(&MishkaAutomationWeb.Workflow.Parts.models_note/1,
        workflow: workflow.([ask, %{ask | "name" => "Check"}])
      )

    assert unmarked(html) =~ "These steps call a model"
    assert unmarked(html) =~ "Write, Check"

    assert Actions.models_note(workflow.([message()])) == nil
  end

  test "the Sandbox chip's form makes the step's choice, and the default leaves none" do
    answer = %{"mode" => "answer", "outcome" => "blocked", "output" => ~s({"why": "muted"})}

    assert [%{"path" => ["sandbox"], "value" => value}] =
             Typed.ops(StepSandbox, "tell", answer, %{})

    assert value == %{"mode" => "answer", "outcome" => "blocked", "output" => %{"why" => "muted"}}

    assert [] = Typed.ops(StepSandbox, "tell", %{answer | "output" => "{not json"}, %{})

    assert [%{"value" => %{"mode" => "run"}}] =
             Typed.ops(StepSandbox, "tell", %{"mode" => "run"}, %{})

    assert [%{"value" => nil}] = Typed.ops(StepSandbox, "tell", %{"mode" => "record"}, %{})
  end
end
