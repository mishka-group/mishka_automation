# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsToolAndPromptTest do
  @moduledoc """
  A person makes a suite of one tool, and one of a single prompt, in New suite (#43). The tool's cases are goals
  an agent gets with that tool alone, and what it read the first time is what its other tries read. The prompt's
  cases say what the step would have read of the steps before it, no other step runs, and a new version of the
  prompt is what the next run asks. Who may not change the workflow makes none of its prompt.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}

  alias MishkaAutomation.{EvalCase, EvalSuite, Scope}
  alias MishkaAutomation.Evals.Page.{SuiteForm, WorkflowCaseForm}
  alias MishkaAutomation.Hub.Call
  alias MishkaAutomation.Test.{AI, UrlToDraft}
  alias MishkaCmsCore.Install.Extensions

  @tool "workflows.list"

  setup :automation_site

  setup ctx do
    without_shipped!()
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, ctx.admin))
    Map.put(ctx, :project, create_project!(actor: ctx.admin, tenant: ctx.site.id))
  end

  defp made(ctx, person \\ nil, fields) do
    usual = %{proves: "It gives a good answer.", bar: 95, runs_on: :always}
    Scope.create(EvalSuite, :make, Map.merge(usual, fields), person || ctx.admin, ctx.site.id)
  end

  defp of_tool(ctx, tests),
    do: made(ctx, %{subject: "automation.tool", tests: tests, name: "Looks workflows up"})

  defp of_prompt(ctx, workflow, person \\ nil),
    do:
      made(ctx, person, %{
        subject: "automation.prompt",
        tests: workflow.id <> ":write",
        name: "The summary"
      })

  defp draft(prompt),
    do: %{
      "meta" => %{"name" => "Sums a page up"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "fetch",
          "group" => "main",
          "type" => "http",
          "name" => "Get the page",
          "settings" => %{"method" => "GET", "url" => "{{input.url}}"}
        },
        %{
          "id" => "write",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Sum it up",
          "settings" => %{"job" => "default", "prompt" => prompt}
        }
      ]
    }

  test "a tool's suite gives its goal to an agent with that tool, and its tries read once", ctx do
    assert {:error, refused} = of_tool(ctx, "no.such_tool")
    assert Exception.message(refused) =~ "Pick what it is about."

    assert {:ok, %{kind: :made, stops: :nothing, workflow_id: nil} = suite} = of_tool(ctx, @tool)

    form = WorkflowCaseForm.defaults(nil, %{suite: suite, actor: ctx.admin})
    assert Enum.map(form.input_rows, & &1.name) == ["goal"]
    assert form.rules == [%{"rule" => "uses", "path" => "steps.work", "value" => @tool}]

    uses = {"rule.used", %{step: "work", tool: @tool}}
    input = %{"start" => %{"goal" => "Which workflows are there?"}}
    example!(suite, "Looks it up", input: input, expect: [uses])

    events = [Call.event() ++ [:stop]]
    :telemetry_test.attach_event_handlers(self(), events)

    for _try <- 1..3 do
      AI.expect_call(ctx.stand_in, {:tool_call, @tool |> String.replace(".", "-"), %{}})
      AI.expect_call(ctx.stand_in, {:text, "There is none."})
    end

    assert %{state: :done, passing: 1, cases: 1} = try!(suite, ctx.admin)
    assert_received {[:mishka_cms, :automation_hub, :call, :stop], _ref, _measure, _meta}
    refute_received {[:mishka_cms, :automation_hub, :call, :stop], _ref, _measure, _meta}

    assert [%{kept: %{"work" => %{"mode" => "run", "reads" => reads}}}] =
             Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)

    assert [{@tool <> "-" <> _asked, _answer}] = Map.to_list(reads)
  end

  test "a prompt's suite asks its step alone, on what each case says it read", ctx do
    workflow =
      published_workflow!(
        [
          name: "Sums a page up",
          project_id: ctx.project.id,
          draft: draft("Sum up {{steps.fetch.output.body}} for {{input.who}}")
        ],
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    assert {:ok, suite} = of_prompt(ctx, workflow)
    assert %{kind: :made, stops: :nothing} = suite
    assert suite.workflow_id == workflow.id
    assert Ash.load!(suite, :shown_name, authorize?: false).shown_name == "The summary"

    form = WorkflowCaseForm.defaults(nil, %{suite: suite, actor: ctx.admin})
    assert form.input_rows |> Enum.map(& &1.name) |> Enum.sort() == ["fetch_body", "who"]

    start = %{"fetch_body" => "Blue mugs are back.", "who" => "the shop"}
    holds = {"rule.holds", %{path: "steps.write.output.text", texts: ["mugs"]}}
    example!(suite, "Mugs", input: %{"start" => start}, expect: [holds])

    for _try <- 1..3, do: AI.expect_call(ctx.stand_in, {:text, "The mugs are back."})
    assert %{state: :done, passing: 1, version: before} = try!(suite, ctx.admin)
    port = ctx.stand_in.port
    assert_received {:ai_stand_in, ^port, %{body: body}}
    assert JSON.encode!(body) =~ "Sum up Blue mugs are back. for the shop"

    publish!(ctx, workflow, draft("In one line, {{steps.fetch.output.body}} for {{input.who}}"))
    for _try <- 1..3, do: AI.expect_call(ctx.stand_in, {:text, "Back."})
    assert %{state: :done, passing: 0, reused: 0, version: now} = try!(suite, ctx.admin)
    assert now != before
  end

  test "a prompt is offered to who reads its workflow, and its suite made by who may change it",
       ctx do
    workflow =
      published_workflow!(
        [
          name: "Sums a page up",
          project_id: ctx.project.id,
          draft: draft("Sum up {{input.page}}")
        ],
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    rights =
      ~w(admin:dashboard:automation:evals admin:dashboard:automation:evals:write admin:dashboard:automation:workflow)

    helper = create_user_with_permissions!(rights, site_id: ctx.site.id)
    offered = &(&1 |> SuiteForm.things() |> Map.get("automation.prompt"))
    assert [{"Sum it up · Sums a page up", _id}] = offered.(ctx.admin)
    assert offered.(helper) == []
    assert {:error, _refused} = of_prompt(ctx, workflow, helper)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: helper.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert [_one] = offered.(helper)
    assert {:error, refused} = of_prompt(ctx, workflow, helper)
    assert Exception.message(refused) =~ "not change it"
  end

  defp publish!(ctx, workflow, draft) do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    {:ok, _published} =
      workflow.id
      |> MishkaAutomation.get_workflow!(opts)
      |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts)
      |> Ash.update!()
      |> MishkaAutomation.publish_workflow(%{}, opts)
  end
end
