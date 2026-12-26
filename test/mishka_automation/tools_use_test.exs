# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ToolsUseTest do
  @moduledoc """
  How much a tool is used (`MishkaAutomation.Tools.Use`): a "Use a CMS tool" step's runs keep the
  tool they call, a workflow the tools its steps call, and a tool's numbers, bars, calls and Used
  by are read from them in one query each, the Library's columns for every tool in four, with the
  agents that called each through the hub. A
  blocklist rule may name a tool, and refuses the step that calls it.
  """
  # The test's tools are a plugin on a global event; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Run, Topics, Workflow}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Use
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Test.Installer

  @create "automation_test:project:create"
  @read "automation_test:project:read"

  setup :automation_site

  setup do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    :ok
  end

  defp args(@read), do: %{}
  defp args(_tool), do: %{"name" => "{{input.name}}"}

  defp workflow!(ctx, name, tool) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Use it",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"tool" => tool, "args" => args(tool)}
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, name: name, draft: draft}, opts(ctx))
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{"name" => "From a run"}}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp policy!(ctx, name, policy),
    do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), policy)

  test "a step names its tool; any other step none" do
    assert Use.tool_of(%{
             "type" => "cms.tool_call",
             "settings" => %{"tool" => " Blog:Post:Read "}
           }) ==
             "blog:post:read"

    assert Use.tool_of(%{"type" => "http", "settings" => %{"tool" => @read}}) == nil
    assert Use.tool_of(%{"type" => "cms.tool_call", "settings" => %{}}) == nil
    assert Use.tool_of(nil) == nil

    assert Use.tools_of(%{"type" => "cms.tool_call", "settings" => %{"tool" => @read}}) == [@read]

    # An agent step names the ones it gives its model, half filled in or not.
    lists = %{"type" => "ai.agent", "settings" => %{"tools" => [@read, @create, @read, "", nil]}}
    assert Use.tools_of(lists) == [@read, @create]
    assert Use.tools_of(%{"type" => "ai.agent", "settings" => %{"tools" => nil}}) == []
    assert Use.tools_of(nil) == []
  end

  test "Used by finds the workflows whose agent steps name the tool, and counts those steps, in the same two queries",
       ctx do
    agent = &%{"id" => &1, "group" => "g", "type" => "ai.agent", "name" => &2, "settings" => &3}
    tool = &%{"type" => "cms.tool_call", "settings" => %{"tool" => &1}, "name" => "Use it"}

    drafts = %{
      "Desk" => [
        agent.("a", "Answer", %{"prompt" => "x", "tools" => [@create, @read]}),
        agent.("b", "Tidy", %{"prompt" => "x", "tools" => [@create]}),
        agent.("c", "Think", %{"prompt" => "x"})
      ],
      "Both" => [
        agent.("a", "Look", %{"prompt" => "x", "tools" => [@create]}),
        Map.merge(tool.(@create), %{"id" => "use", "group" => "g"})
      ],
      "Reads" => [Map.merge(tool.(@read), %{"id" => "use", "group" => "g"})]
    }

    for {name, steps} <- drafts do
      draft = %{"groups" => [%{"key" => "g", "name" => "g"}], "steps" => steps}
      create_workflow!(%{project_id: ctx.project.id, name: name, draft: draft}, opts(ctx))
    end

    {{:ok, used}, tables} = queries(fn -> Use.used_by(@create, ctx.site.id) end)
    assert [_counts, _read] = tables
    assert %{count: 2, tool_steps: 1, ai_steps: 3} = used

    assert Map.new(used.workflows, &{&1.name, &1.steps}) == %{
             "Desk" => ["Answer", "Tidy"],
             "Both" => ["Look", "Use it"]
           }

    # The counts are of every workflow, not of the ones shown.
    assert {:ok, %{count: 2, ai_steps: 3, workflows: [_one]}} =
             Use.used_by(@create, ctx.site.id, 1)

    assert {:ok, %{count: 2, tool_steps: 1, ai_steps: 1}} = Use.used_by(@read, ctx.site.id)

    assert %{@create => %{workflows: 2}, @read => %{workflows: 2}} =
             Use.library([@create, @read], ctx.site.id)

    # A workflow no list of the site shows (a template's try, a bot's own) is in neither count.
    [tried, _other] = Enum.map(used.workflows, &MishkaAutomation.get_workflow!(&1.id, opts(ctx)))
    Ash.Seed.update!(tried, %{template_try: true})
    assert {:ok, %{count: 1, workflows: [_one]}} = Use.used_by(@create, ctx.site.id)
    assert %{@create => %{workflows: 1}} = Use.library([@create], ctx.site.id)

    none = %{workflows: [], count: 0, tool_steps: 0, ai_steps: 0}
    assert Use.used_by(@create, create_site!().id) == {:ok, none}
    assert Use.used_by(@create, nil) == {:ok, none}
  end

  test "a workflow keeps the tools its steps call, and Used by finds it in one query", ctx do
    workflow = workflow!(ctx, "Makes projects", @create)
    assert {workflow.tools, workflow.live_tools} == {[@create], [@create]}
    _other = workflow!(ctx, "Reads projects", @read)

    {{:ok, used}, tables} = queries(fn -> Use.used_by(@create, ctx.site.id) end)
    assert [_read, _count] = tables
    assert hd(tables) == "mishka_automation_workflows"
    assert used.count == 1
    assert [%{name: "Makes projects", steps: ["Use it"], calls: 0}] = used.workflows

    assert {:ok, %{count: 0}} = Use.used_by(@create, create_site!().id)
  end

  test "its numbers, bars and calls come from its steps' runs, each published on the site's topic",
       ctx do
    policy!(ctx, @create, :alone)
    workflow = workflow!(ctx, "Makes projects", @create)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, hd(Topics.tool_calls(ctx.site.id)))
    ref = watch_telemetry([Use.event()])

    run = run!(ctx, workflow)
    assert run.state == :succeeded
    assert_received %Phoenix.Socket.Broadcast{payload: %{data: %{tool: @create}}}

    {{:ok, numbers}, tables} = queries(fn -> Use.numbers(@create, ctx.site.id) end)
    assert tables == ["mishka_automation_step_runs", "mishka_automation_hub_calls"]
    assert %{calls: 1, asked: 0, refused: 0} = numbers
    assert is_integer(numbers.usual_ms)
    assert Enum.sum(numbers.bars) == 1 and List.last(numbers.bars) == 1
    assert_received {_event, ^ref, %{calls: 1}, %{tool: @create, site_id: site_id}}
    assert site_id == ctx.site.id

    {{:ok, [call]}, tables} = queries(fn -> Use.calls(@create, ctx.site.id) end)
    assert tables == ["mishka_automation_step_runs"]

    assert %{result: :answered, asked?: false, workflow_name: "Makes projects", run_number: n} =
             call

    assert {call.run_id, call.workflow_id, call.acts_as} ==
             {run.id, workflow.id, {:person, MishkaAutomation.People.display(ctx.admin)}}

    assert is_integer(n) and is_integer(call.ms)
    assert call.sent =~ @create

    assert {:ok, %{workflows: [%{calls: 1}]}} = Use.used_by(@create, ctx.site.id)
    assert {:ok, %{calls: 0}} = Use.numbers(@read, ctx.site.id)
    assert {:ok, []} = Use.calls(@create, create_site!().id)
  end

  test "a master counts every site's calls of the tool at once, in the same two queries", ctx do
    policy!(ctx, @create, :alone)
    run!(ctx, workflow!(ctx, "Makes projects", @create))
    other = automation_site(%{})
    policy!(other, @create, :alone)
    run!(other, workflow!(other, "Makes projects too", @create))
    master = create_user_with_permissions!(["admin:dashboard:*"])

    {{:ok, numbers}, tables} = queries(fn -> Use.numbers(@create, master) end)
    assert tables == ["mishka_automation_step_runs", "mishka_automation_hub_calls"]
    assert %{calls: 2, refused: 0} = numbers
    assert Enum.sum(numbers.bars) == 2

    assert {:ok, %{calls: 1}} = Use.numbers(@create, ctx.site.id)
    assert {:ok, %{calls: 0}} = Use.numbers(@create, nil)
  end

  test "a run a master started names them to who may read masters, and is \"A master\" to others",
       ctx do
    policy!(ctx, @create, :alone)
    workflow = workflow!(ctx, "Makes projects", @create)
    master = create_user_with_permissions!(["*"], [])

    start_run!(%{workflow_id: workflow.id, input: %{"name" => "By a master"}},
      actor: master,
      tenant: ctx.site.id
    )

    drain()

    Ash.Seed.seed!(MishkaAutomation.HubCall, %{
      site_id: ctx.site.id,
      group: "all",
      tool: @create,
      outcome: :ok,
      user_id: master.id
    })

    name = MishkaAutomation.People.display(master)
    refute name == "A master"

    for {read, before} <- [
          {&Use.calls/3, ["mishka_automation_step_runs"]},
          {&Use.hub_calls/3,
           ["mishka_automation_hub_calls", "users", "mishka_automation_hub_clients"]}
        ],
        {viewer, said} <- [{ctx.admin, "A master"}, {nil, "A master"}, {master, name}] do
      {{:ok, [call]}, tables} = queries(fn -> read.(@create, ctx.site.id, viewer) end)
      assert call.acts_as == {:person, said}
      assert tables == before ++ ["users"]
    end
  end

  test "a run on its way waits at a tool set to Never, and stops at one the blocklist names",
       ctx do
    policy!(ctx, @create, :alone)
    workflow = workflow!(ctx, "Makes projects", @create)
    input = %{workflow_id: workflow.id, input: %{"name" => "From a run"}}

    waits = start_run!(input, opts(ctx))
    policy!(ctx, @create, :never)
    drain()
    assert Ash.get!(Run, waits.id, opts(ctx)).state == :waiting
    assert {:ok, %{calls: 1, asked: 0, refused: 0}} = Use.numbers(@create, ctx.site.id)

    assert {:ok, [%{result: :waits, asked?: false, ms: nil}]} =
             Use.calls(@create, ctx.site.id)

    policy!(ctx, @create, :alone)
    drain()
    stops = start_run!(input, opts(ctx))

    {:ok, _rule} =
      MishkaAutomation.block_step("automation_test:*:create", "A person makes them.", opts(ctx))

    drain()
    blocked = Ash.get!(Run, stops.id, opts(ctx))
    assert blocked.state == :cancelled

    [step_run] = step_runs(blocked, opts(ctx))
    assert {step_run.blocked_by, step_run.tool} == {"automation_test:*:create", @create}

    assert {:ok, %{calls: 2, refused: 1}} = Use.numbers(@create, ctx.site.id)
    assert {:ok, [%{result: :refused}, %{result: :answered}]} = Use.calls(@create, ctx.site.id)
  end

  test "a call that asks a person first counts as asked, waiting and once answered", ctx do
    policy!(ctx, @create, :ask)
    workflow = workflow!(ctx, "Makes projects", @create)
    run = run!(ctx, workflow)
    assert run.state == :waiting

    assert {:ok, %{calls: 1, asked: 1}} = Use.numbers(@create, ctx.site.id)
    assert {:ok, [%{result: :asked, asked?: true, ms: nil}]} = Use.calls(@create, ctx.site.id)

    [card] =
      opts(ctx)
      |> MishkaAutomation.list_waits!()
      |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision))

    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()

    assert Ash.get!(Run, run.id, opts(ctx)).state == :succeeded
    assert {:ok, %{calls: 1, asked: 1, refused: 0}} = Use.numbers(@create, ctx.site.id)
    assert {:ok, [%{result: :answered, asked?: true}]} = Use.calls(@create, ctx.site.id)
  end

  test "the hub's calls join its numbers and the Library's, a step's own hub call counted once",
       ctx do
    policy!(ctx, @create, :alone)
    run = run!(ctx, workflow!(ctx, "Makes projects", @create))

    for {outcome, ms, card, run_id, more} <- [
          {:ok, 300, nil, nil, %{}},
          {:asked, nil, Ash.UUID.generate(), nil, %{}},
          {:failed, 40, nil, nil, %{}},
          # The tool step's own, and an agent step's call answered from before.
          {:ok, 999, nil, run.id, %{tool_step: true}},
          {:ok, 999, nil, run.id, %{reason: "same_key"}}
        ] do
      Ash.Seed.seed!(
        MishkaAutomation.HubCall,
        Map.merge(more, %{
          site_id: ctx.site.id,
          group: "all",
          tool: @create,
          outcome: outcome,
          ms: ms,
          card_id: card,
          run_id: run_id
        })
      )
    end

    {:ok, [%{run_ms: step_ms}]} =
      MishkaAutomation.StepRun |> Ash.read(tenant: ctx.site.id, authorize?: false)

    assert {:ok, numbers} = Use.numbers(@create, ctx.site.id)
    assert %{calls: 4, asked: 1, refused: 1} = numbers
    assert Enum.sum(numbers.bars) == 4
    assert numbers.usual_ms == round((step_ms + 300) / 2)

    assert %{@create => %{calls: 4}} = Use.library([@create], ctx.site.id)

    assert {:ok, hub} = Use.hub_calls(@create, ctx.site.id)
    assert [_, _, _] = hub
  end

  test "the Library reads every tool's calls today, workflows and agents in four queries", ctx do
    policy!(ctx, @create, :alone)
    workflow = workflow!(ctx, "Makes projects", @create)
    run!(ctx, workflow)
    workflow!(ctx, "Reads projects", @read)
    names = Enum.map(Tools.all(), & &1.name)

    {uses, tables} = queries(fn -> Use.library(names, ctx.site.id) end)

    assert tables == [
             "mishka_automation_step_runs",
             "mishka_automation_hub_calls",
             "mishka_automation_workflows",
             "mishka_automation_hub_calls"
           ]

    assert uses[@create] == %{calls: 1, workflows: 1, agents: 0}
    assert uses[@read] == %{calls: 0, workflows: 1, agents: 0}
    assert Use.library(names, create_site!().id) == %{}
    assert Use.library(names, nil) == %{}
  end

  test "the Library counts each agent that called a tool through the hub once, for 30 days",
       ctx do
    [desk, coder] = for name <- ["Desk agent", "Coder"], do: client!(ctx, name)
    old = DateTime.add(DateTime.utc_now(), -(Use.agent_days() + 1), :day)
    run = run!(ctx, workflow!(ctx, "Makes projects", @create))

    for {client, run_id, at} <- [
          {desk, nil, nil},
          {desk, nil, nil},
          {coder, nil, nil},
          {nil, nil, nil},
          {coder, run.id, nil},
          {client!(ctx, "Gone quiet"), nil, old}
        ] do
      Ash.Seed.seed!(
        MishkaAutomation.HubCall,
        %{site_id: ctx.site.id, group: "all", tool: @read, outcome: :ok, run_id: run_id}
        |> Map.put(:client_id, client && client.id)
        |> then(&if(at, do: Map.put(&1, :inserted_at, at), else: &1))
      )
    end

    assert %{@read => %{agents: 2, workflows: 0}, @create => %{agents: 0}} =
             Use.library([@read, @create], ctx.site.id)

    assert Use.library([@read], create_site!().id) == %{}
  end

  test "the agents of a tool are the ones the Library counts, the busiest first, each with its calls and last call",
       ctx do
    [desk, coder] = for name <- ["Desk agent", "Coder"], do: client!(ctx, name)
    old = DateTime.add(DateTime.utc_now(), -(Use.agent_days() + 1), :day)
    run = run!(ctx, workflow!(ctx, "Makes projects", @create))

    for {client, run_id, at} <- [
          {coder, nil, nil},
          {desk, nil, nil},
          {desk, nil, nil},
          {nil, nil, nil},
          # A key a run sent to its own site's hub is that agent's call, with its run.
          {desk, run.id, nil},
          {client!(ctx, "Gone quiet"), nil, old}
        ] do
      Ash.Seed.seed!(
        MishkaAutomation.HubCall,
        %{site_id: ctx.site.id, group: "all", tool: @read, outcome: :ok, run_id: run_id}
        |> Map.put(:client_id, client && client.id)
        |> then(&if(at, do: Map.put(&1, :inserted_at, at), else: &1))
      )
    end

    assert {:ok, %{count: 2, agents: [first, second]}} = Use.agents(@read, ctx.site.id)
    assert %{id: id, name: "Desk agent", kind: :agent, calls: 3, last_at: %DateTime{}} = first
    assert id == desk.id
    assert %{name: "Coder", calls: 1} = second
    assert %{@read => %{agents: 2}} = Use.library([@read], ctx.site.id)

    assert {:ok, %{count: 0, agents: []}} = Use.agents(@create, ctx.site.id)
    assert {:ok, %{count: 0, agents: []}} = Use.agents(@read, create_site!().id)
    assert {:ok, %{count: 0, agents: []}} = Use.agents(@read, nil)
  end

  defp client!(ctx, name),
    do:
      Ash.Seed.seed!(MishkaAutomation.HubClient, %{
        site_id: ctx.site.id,
        kind: :agent,
        name: name,
        group: "all",
        user_id: ctx.admin.id,
        sign_in: Ash.UUIDv7.generate(),
        ends_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

  test "an archived workflow is no longer one that calls it", ctx do
    workflow = workflow!(ctx, "Makes projects", @create)

    {:ok, _archived} =
      workflow
      |> Ash.Changeset.for_update(:archive, %{reason: "Done."}, opts(ctx))
      |> Ash.update()

    assert {:ok, %{count: 0}} = Use.used_by(@create, ctx.site.id)
    assert Use.library([@create], ctx.site.id) == %{}
    assert [%Workflow{tools: [@create]}] = Ash.read!(Workflow, opts(ctx))
  end
end
