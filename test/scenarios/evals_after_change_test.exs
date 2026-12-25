# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsAfterChangeTest do
  @moduledoc """
  A site changes a tool's rule, and the suites whose work may call it run by themselves (#43, #335): the hub's,
  and the one of the workflow whose agent has the tool. A suite set to run by hand waits, one whose work never
  calls it is left alone, and so are all of them where the site turned it off. A package of another version
  asks them once as a node starts.
  """
  # The hub's cases and the plugins' versions are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}

  alias MishkaAutomation.{BlockRule, EvalSuite, Tools}
  alias MishkaAutomation.Evals.{AfterChange, Night}
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Test.{AI, UrlToDraft}
  alias MishkaCmsCore.Install.Extensions

  @tool "workflows.list"

  setup :automation_site

  setup ctx do
    without_shipped!()
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, ctx.admin))
    project = create_project!(actor: ctx.admin, tenant: ctx.site.id)
    ctx = Map.put(ctx, :project, project)

    Map.merge(ctx, %{
      hub: suite!(ctx.site, "automation.hub"),
      agent: workflow!(ctx, "Finds a workflow", [@tool]),
      other: workflow!(ctx, "Finds a run", ["runs.list"])
    })
  end

  # The suite of a published workflow whose one agent step has `tools`, with one example.
  defp workflow!(ctx, name, tools) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "work",
          "group" => "main",
          "type" => "ai.agent",
          "name" => "Look",
          "settings" => %{"job" => "default", "prompt" => "Look it up.", "tools" => tools}
        }
      ]
    }

    [name: name, project_id: ctx.project.id, draft: draft]
    |> published_workflow!(actor: ctx.admin, tenant: ctx.site.id)
    |> workflow_suite!(ctx.admin)
    |> tap(&example!(&1, "One", input: %{"start" => %{}}, expect: ["rule.accepts"]))
  end

  defp looks!(hub),
    do:
      example!(hub, "Finds it",
        input: %{"as" => "staff", "group" => "all", "read_only" => false},
        expect: [{"rule.value", %{path: "offered", op: "gt", value: "0"}}]
      )

  defp asked(suite),
    do: Ash.get!(EvalSuite, suite.id, tenant: suite.site_id, authorize?: false).asked_why

  defp asked_of(ctx), do: Enum.map([ctx.hub, ctx.agent, ctx.other], &asked/1)

  test "a rule of a tool runs the suites whose work may call it, and no other", ctx do
    looks!(ctx.hub)
    never = %{tool: @tool, cap: :never}
    assert {:ok, _rule} = Rules.add(ctx.admin, ctx.site.id, never)
    assert asked_of(ctx) == ["tool", "tool", nil]

    for _try <- 1..3, do: AI.expect_call(ctx.stand_in, {:text, "There is none."})
    _run = tried!(ctx.agent)
    assert %{why: "tool", state: :done} = last_run(ctx.hub)
    assert %{why: "tool", state: :done} = last_run(ctx.agent)
    assert asked(ctx.hub) == nil
  end

  test "so does its own policy, and a rule of Never allowed", ctx do
    change = %{
      tool: @tool,
      kind: :policy,
      to: "ask",
      reason: "A person reads it first",
      subject: @tool |> Tools.of(ctx.site.id) |> Map.from_struct()
    }

    assert {:ok, _change} =
             MishkaAutomation.change_tool(change, actor: ctx.admin, tenant: ctx.site.id)

    assert asked(ctx.agent) == "tool"
    assert asked(ctx.other) == nil

    BlockRule
    |> Ash.Changeset.for_create(:create, %{pattern: "runs.*", why: "Not here"},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.create!()

    assert asked(ctx.other) == "tool"
  end

  test "one set to run by hand waits, and so do all where the site says so", ctx do
    ctx.agent
    |> Ash.Changeset.for_update(:configure, %{runs_on: :hand}, authorize?: false)
    |> Ash.update!()

    :ok = AfterChange.tool(ctx.site.id, AfterChange.named(@tool))
    assert asked(ctx.agent) == nil

    {:ok, _kept} =
      Night.put(ctx.admin, ctx.site.id, %{on?: true, hour: 2, on_tool?: false, on_plugin?: false})

    :ok = AfterChange.tool(ctx.site.id, AfterChange.named("runs.list"))
    assert asked(ctx.other) == nil
  end

  test "a package of another version asks a suite once, as a node starts", ctx do
    looks!(ctx.hub)
    run = run!(ctx.hub)
    version = :mishka_automation |> Application.spec(:vsn) |> to_string()
    assert %{"mishka_automation" => ^version} = run.about["packages"]

    :ok = AfterChange.updated()
    assert asked(ctx.hub) == nil

    before = put_in(run.about["packages"]["mishka_automation"], "0.0.0")
    Ash.Seed.update!(run, %{about: before.about})
    :ok = AfterChange.updated()
    assert asked(ctx.hub) == "plugin"
    assert asked(ctx.agent) == nil

    drain!()
    assert %{why: "plugin", reused: 0} = last_run(ctx.hub)
    :ok = AfterChange.updated()
    assert asked(ctx.hub) == nil
  end
end
