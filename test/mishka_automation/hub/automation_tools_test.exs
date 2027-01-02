# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AutomationToolsTest do
  @moduledoc """
  Automation's own hub tools (#177, `MishkaAutomation.Hooks.HubTools`): an agent lists and reads
  the workflows its person may see, keeps a draft, tries it in the sandbox, starts a run and
  reads it, each as that person on the key's site; a person's own decisions have no tool, and a
  call from a run holds to the loop guard of triggers.
  """
  # The hub's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.HubTools

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Hub.{Catalog, Tool}
  alias MishkaAutomation.{Run, Workflow}
  alias MishkaAutomation.Settings.StandIns

  @owner "admin:dashboard:automation:*"
  @area "admin:dashboard:automation:workflow"

  setup do
    people = people!([@owner])
    %{site: site, other: other, admin: admin} = people

    mine = create_project!(name: "Mine", actor: admin, tenant: site.id)
    theirs = create_project!(name: "Theirs", actor: admin, tenant: site.id)
    draft = trigger_draft(%{"type" => "manual"})

    runnable = workflow!(mine, draft, admin, site)
    closed = workflow!(theirs, draft, admin, site)

    away = create_project!(name: "Away", actor: people.stranger, tenant: other.id)
    elsewhere = workflow!(away, draft, people.stranger, other)

    runner = create_user_with_permissions!([@area], site_id: site.id)

    [project_id: mine.id, user_id: runner.id, role: :runner, actor: admin, tenant: site.id]
    |> Generator.project_member()
    |> Generator.generate()

    Map.merge(people, %{runnable: runnable, closed: closed, elsewhere: elsewhere, runner: runner})
  end

  defp workflow!(project, draft, actor, site),
    do:
      published_workflow!(
        project_id: project.id,
        draft: draft,
        actor: actor,
        tenant: site.id
      )

  defp alone!(ctx, name) do
    tool = %{name: name, missing?: false, locked?: false}
    {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :alone)
  end

  defp hub(user, site_id, opts \\ []),
    do: caller(user, site_id, Keyword.merge([read_only: false, client_name: "Claude Code"], opts))

  defp start(caller, workflow),
    do: call_tool(caller, "runs.start", %{"input" => %{"workflow_id" => workflow.id}})

  describe "the catalogue" do
    test "by hand, reads and what an agent may do itself: no publish of a workflow, answer, level or policy tool" do
      ours =
        for tool <- Catalog.tools(), tool.app == :mishka_automation, not tool.derived, do: tool

      assert Enum.map(ours, & &1.name) |> Enum.sort() ==
               ~w(checks.finding checks.findings checks.packs checks.week components.add components.find knowledge.add_source knowledge.ask knowledge.save knowledge.search lessons.active lessons.propose lessons.read machines.pair media.find page.details pages.find receipts.read receipts.recent runs.answer runs.read runs.start tasks.ask tasks.claim tasks.context tasks.list tasks.progress tasks.release tasks.skill tasks.submit themes.compare themes.export themes.import themes.publish themes.undo workflows.apply workflows.check workflows.draft workflows.dry_run workflows.list workflows.read workflows.read_graph workflows.step_types workflows.try workflows.undo)

      for %Tool{resource: resource, action: action} <- ours,
          do:
            assert(
              {resource, action} in [
                {Workflow, :list},
                {Workflow, :read},
                {Workflow, :read_step_types},
                {MishkaAutomation.Builder.Agent, :draft},
                {MishkaAutomation.Builder.Agent, :read_graph},
                {MishkaAutomation.Builder.Agent, :apply},
                {MishkaAutomation.Builder.Agent, :undo},
                {MishkaAutomation.Builder.Agent, :read_problems},
                {MishkaAutomation.Builder.Agent, :try},
                {MishkaAutomation.Builder.PageParts, :read_pictures},
                {MishkaAutomation.Builder.PageParts, :read_components},
                {MishkaAutomation.Builder.PageParts, :write_details},
                {MishkaAutomation.Builder.PageParts, :read_pages},
                {MishkaAutomation.Builder.PageParts, :add_component},
                {Run, :read},
                {MishkaAutomation.Run.Agent, :read_answer},
                {MishkaAutomation.Receipts.Agent, :read_receipt},
                {MishkaAutomation.Receipts.Agent, :read_recent},
                {MishkaAutomation.Checks.Agent, :read_packs},
                {MishkaAutomation.Checks.Agent, :read_findings},
                {MishkaAutomation.Checks.Agent, :read_finding},
                {MishkaAutomation.Checks.Agent, :read_week},
                {MishkaAutomation.Checks.Agent, :read_active},
                {MishkaAutomation.Checks.Agent, :read_lesson},
                {MishkaAutomation.Checks.Agent, :propose_lesson},
                {Run, :start},
                {MishkaAutomation.Knowledge.Agent, :read_hits},
                {MishkaAutomation.Knowledge.Agent, :read_answer},
                {MishkaAutomation.KnowledgeNote, :add},
                {MishkaAutomation.KnowledgeSource, :add},
                {MishkaAutomation.Theme.Agent, :read_export},
                {MishkaAutomation.Theme.Agent, :read_compare},
                {MishkaAutomation.Theme.Agent, :bring},
                {MishkaAutomation.Theme.Agent, :publish},
                {MishkaAutomation.Theme.Agent, :undo},
                {MishkaAutomation.CodingMachine, :pair_agent},
                {MishkaAutomation.Coding.Tasks.Agent, :read_ready},
                {MishkaAutomation.Coding.Tasks.Agent, :claim_task},
                {MishkaAutomation.Coding.Tasks.Agent, :read_context},
                {MishkaAutomation.Coding.Tasks.Agent, :read_skill},
                {MishkaAutomation.Coding.Tasks.Agent, :add_progress},
                {MishkaAutomation.Coding.Tasks.Agent, :ask_person},
                {MishkaAutomation.Coding.Tasks.Agent, :release_task},
                {MishkaAutomation.Coding.Tasks.Agent, :submit_work}
              ]
            )
    end

    test "they are in dev and all, the reads also in read", %{admin: admin, site: site} do
      in_group = fn key -> admin |> hub(site.id) |> Catalog.for(key) |> Enum.map(& &1.name) end

      for name <-
            ~w(workflows.list workflows.read runs.read runs.answer workflows.draft workflows.dry_run runs.start
               workflows.read_graph workflows.step_types workflows.apply workflows.undo workflows.check workflows.try) do
        assert name in in_group.("dev")
        assert name in in_group.("all")
        refute name in in_group.("content")
      end

      assert ~w(runs.answer runs.read workflows.check workflows.list workflows.read workflows.read_graph workflows.step_types) ==
               "read"
               |> in_group.()
               |> Enum.filter(&(&1 =~ ~r/^(workflows|runs)\./))
               |> Enum.sort()
    end

    test "a try fixes the sandbox and the draft: a caller is not shown them", ctx do
      {:ok, tool} = ctx.admin |> hub(ctx.site.id) |> Catalog.describe("dev", "workflows.dry_run")
      takes = Tool.schema(tool)["properties"]["input"]["properties"]

      assert Map.has_key?(takes, "workflow_id")
      refute Map.has_key?(takes, "sandbox") or Map.has_key?(takes, "draft")
    end
  end

  describe "the reads" do
    test "a site admin and a master read the key site's workflows, never another site's", ctx do
      for user <- [ctx.admin, ctx.master] do
        listed = user |> hub(ctx.site.id) |> call_tool("workflows.list") |> assert_allowed()

        assert ctx.runnable.id in record_ids(listed)
        refute ctx.elsewhere.id in record_ids(listed)

        one =
          user
          |> hub(ctx.site.id)
          |> call_tool("workflows.read", %{"id" => ctx.runnable.id})
          |> assert_allowed()

        assert %{"record" => %{"id" => id, "draft" => %{"steps" => [_ | _]}}} = one
        assert id == ctx.runnable.id

        user
        |> hub(ctx.site.id)
        |> call_tool("workflows.read", %{"id" => ctx.elsewhere.id})
        |> assert_denied()
      end
    end

    test "a list leaves out the workflows no page lists, for an agent and for a script", ctx do
      hidden =
        Workflow
        |> Ash.Changeset.for_create(
          :create_ask,
          %{name: "Trials of Safety", draft: ctx.runnable.draft},
          tenant: ctx.site.id,
          authorize?: false
        )
        |> Ash.create!()

      for user <- [ctx.admin, ctx.master], name <- ~w(workflows.list automation:workflow:list) do
        ids =
          user
          |> hub(ctx.site.id, group: "all")
          |> call_tool(name)
          |> assert_allowed()
          |> record_ids()

        assert ctx.runnable.id in ids, name
        refute hidden.id in ids, name
      end

      code = """
      local ids = {}
      for _, w in ipairs(assert(automation.workflows.list({ fields = { "id" } }))) do
        ids[#ids + 1] = w.id
      end
      return ids
      """

      assert {:ok, %{result: ids}} =
               MishkaAutomation.Script.test_run(code, site_id: ctx.site.id, actor: ctx.admin)

      assert ctx.runnable.id in ids
      refute hidden.id in ids
    end

    test "another site's admin reads none of this site's workflows, on its key or this one",
         ctx do
      listed =
        ctx.stranger |> hub(ctx.other.id) |> call_tool("workflows.list") |> assert_allowed()

      refute ctx.runnable.id in record_ids(listed)

      for site_id <- [ctx.other.id, ctx.site.id] do
        ctx.stranger
        |> hub(site_id)
        |> call_tool("workflows.read", %{"id" => ctx.runnable.id})
        |> assert_denied()
      end
    end
  end

  describe "a draft and a try" do
    test "workflows.draft keeps a draft in the builder, once agents are on, and never changes what runs",
         ctx do
      live = ctx.runnable.live_version_id

      draft =
        put_in(
          trigger_draft(%{"type" => "manual"}),
          ["steps", Access.at(0), "name"],
          "Agent's wait"
        )

      args = %{"id" => ctx.runnable.id, "draft" => draft, "stamp" => ctx.runnable.draft_revision}

      ctx.admin
      |> hub(ctx.site.id)
      |> call_tool("workflows.draft", %{"input" => args})
      |> assert_denied()

      {:ok, _on} =
        MishkaCmsBuilder.AgentAccess.turn_on(
          {:kind, MishkaAutomationWeb.Builder.WorkflowKind.key()},
          ctx.runnable,
          ctx.admin
        )

      ctx.admin
      |> hub(ctx.site.id)
      |> call_tool("workflows.draft", %{"input" => args})
      |> assert_allowed()

      saved = Ash.get!(Workflow, ctx.runnable.id, tenant: ctx.site.id, authorize?: false)
      assert [%{"name" => "Agent's wait"}] = saved.draft["steps"]
      assert saved.live_version_id == live

      # The stamp read before is behind now: refused, with the code `stale` on `stamp`.
      reason =
        ctx.admin
        |> hub(ctx.site.id)
        |> call_tool("workflows.draft", %{"input" => args})
        |> assert_denied()

      assert %{"class" => "invalid", "errors" => [%{"code" => "stale", "fields" => ["stamp"]}]} =
               MishkaAutomation.Hub.Error.of({:failed, reason})

      # A bad op names its place and field, from the canvas form's own validation.
      bad = %{"op" => "set_up_step", "step" => "wait", "settings" => %{"seconds" => "soon"}}

      reason =
        ctx.admin
        |> hub(ctx.site.id)
        |> call_tool("workflows.apply", %{
          "input" => %{"id" => ctx.runnable.id, "label" => "Bad", "ops" => [bad]}
        })
        |> assert_denied()

      assert %{"errors" => [%{"fields" => ["ops.0.seconds"], "message" => message}]} =
               MishkaAutomation.Hub.Error.of({:failed, reason})

      assert message =~ "seconds"
    end

    test "workflows.dry_run tries the draft in the sandbox, even when told otherwise", ctx do
      args = %{"input" => %{"workflow_id" => ctx.runnable.id, "sandbox" => false}}

      %{"id" => id} =
        ctx.admin |> hub(ctx.site.id) |> call_tool("workflows.dry_run", args) |> assert_allowed()

      assert %{sandbox: true, started_by_kind: :bot} =
               Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false)
    end
  end

  describe "what the hub answers about a run" do
    test "hides a value under a secret's name, for a site admin and a master", ctx do
      input = %{"api_key" => "sk-typed", "deep" => %{"token" => "t0k"}, "tokens_in" => 12}

      %{id: id} =
        run =
        start_run!(%{workflow_id: ctx.runnable.id, input: input},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      Ash.Seed.update!(run, %{data: %{"steps" => %{"a" => %{"output" => input}}}})

      for user <- [ctx.admin, ctx.master] do
        %{"record" => %{"id" => ^id} = record} =
          user
          |> hub(ctx.site.id)
          |> call_tool("runs.read", %{"id" => id})
          |> assert_allowed()

        refute inspect(record) =~ "sk-typed"
        refute inspect(record) =~ "t0k"

        assert record["input"] ==
                 %{"api_key" => "[hidden]", "deep" => %{"token" => "[hidden]"}, "tokens_in" => 12}
      end
    end
  end

  describe "the shape of call_tool's arguments" do
    setup ctx do
      alone!(ctx, "runs.start")
      :ok
    end

    test "a try and a start take their arguments flat or under input, and keep their own input",
         ctx do
      run_input = %{"item" => "x", "mode" => "go"}
      flat = %{"workflow_id" => ctx.runnable.id, "input" => run_input, "reason" => "A try"}
      caller = hub(ctx.admin, ctx.site.id)

      for tool <- ~w(workflows.dry_run runs.start), args <- [flat, %{"input" => flat}] do
        %{"id" => id} = caller |> call_tool(tool, args) |> assert_allowed()

        assert %{input: ^run_input, reason: "A try"} =
                 Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false)
      end
    end

    test "either shape costs the same queries", ctx do
      flat = %{"workflow_id" => ctx.runnable.id, "input" => %{"item" => "x"}}
      caller = hub(ctx.admin, ctx.site.id)
      call = fn args -> caller |> call_tool("runs.start", args) |> assert_allowed() end
      call.(%{"input" => flat})

      {_wrapped, wrapped_queries} = queries(fn -> call.(%{"input" => flat}) end)
      {_flat, flat_queries} = queries(fn -> call.(flat) end)

      assert flat_queries == wrapped_queries
    end

    test "a wrong key is named with the keys sent and the shape describe_tool shows", ctx do
      caller = hub(ctx.admin, ctx.site.id)
      flat = %{"workflow_id" => ctx.runnable.id, "nope" => 1}

      for args <- [flat, %{"input" => flat}] do
        assert {:refused, {:invalid, sentence, _table}} =
                 call_tool(caller, "workflows.dry_run", args)

        assert sentence =~ "nope"
        assert sentence =~ "workflow_id"
        assert sentence =~ "describe_tool"
        refute sentence =~ "sandbox"
      end
    end
  end

  describe "runs.answer" do
    setup ctx do
      steps = [
        %{
          "id" => "told",
          "type" => "flow.answer",
          "name" => "Told",
          "group" => "main",
          "settings" => %{"values" => %{"total" => "{{input.total}}"}}
        }
      ]

      draft = %{
        "meta" => %{"name" => "Answers"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => steps
      }

      mine =
        MishkaAutomation.get_workflow!(ctx.runnable.id, actor: ctx.admin, tenant: ctx.site.id)

      workflow =
        published_workflow!(
          project_id: mine.project_id,
          draft: draft,
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      run =
        start_run!(%{workflow_id: workflow.id, input: %{"total" => 12, "note" => "inner"}},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      %{run: run}
    end

    defp answer_of(user, site_id, run, args \\ %{}, opts \\ []),
      do:
        user
        |> hub(site_id, opts)
        |> call_tool("runs.answer", %{"input" => Map.put(args, "id", run.id)})

    test "a site admin, a runner and a master hear it, a read-only key too; it never tells the run's data",
         ctx do
      assert %{"result" => "running", "answer" => nil} =
               ctx.admin |> answer_of(ctx.site.id, ctx.run) |> assert_allowed()

      drain()

      for user <- [ctx.admin, ctx.runner, ctx.master] do
        told =
          user
          |> answer_of(ctx.site.id, ctx.run, %{"wait_seconds" => 5}, read_only: true)
          |> assert_allowed()

        assert %{"result" => "answered", "answer" => %{"total" => 12}} = told
        refute inspect(told) =~ "inner"
      end
    end

    test "nobody hears it on another site, nor without the right to read the run", ctx do
      ctx.stranger |> answer_of(ctx.other.id, ctx.run) |> assert_denied()
      ctx.master |> answer_of(ctx.other.id, ctx.run) |> assert_denied()
      outsider = create_user_with_permissions!([@area], site_id: ctx.site.id)
      outsider |> answer_of(ctx.site.id, ctx.run) |> assert_denied()
    end
  end

  describe "runs.start" do
    setup ctx do
      alone!(ctx, "runs.start")
      :ok
    end

    test "a real start asks a person first until the site lets it run alone", ctx do
      {:ok, _} =
        StandIns.set_tool_policy(
          ctx.admin,
          ctx.site.id,
          %{name: "runs.start", missing?: false, locked?: false},
          nil
        )

      assert {:asked, %{call: _call}} = ctx.admin |> hub(ctx.site.id) |> start(ctx.runnable)
    end

    test "a runner starts a workflow they may run and is refused one they may not", ctx do
      %{"id" => id} = ctx.runner |> hub(ctx.site.id) |> start(ctx.runnable) |> assert_allowed()

      run = Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false, load: [:started_by])
      assert {run.started_by_kind, run.started_by_label} == {:bot, "Claude Code"}
      assert run.started_by.id == ctx.runner.id

      ctx.runner |> hub(ctx.site.id) |> start(ctx.closed) |> assert_denied()

      read =
        ctx.runner
        |> hub(ctx.site.id)
        |> call_tool("runs.read", %{"id" => id})
        |> assert_allowed()

      assert %{"record" => %{"id" => ^id, "state" => _state}} = read
    end

    test "a master's key for this site starts its runs and none of another site's", ctx do
      ctx.master |> hub(ctx.site.id) |> start(ctx.runnable) |> assert_allowed()
      ctx.master |> hub(ctx.site.id) |> start(ctx.elsewhere) |> assert_denied()
    end

    test "a call from a run never starts its own workflow, nor one past the site's depth", ctx do
      run = start_run!(%{workflow_id: ctx.runnable.id}, actor: ctx.admin, tenant: ctx.site.id)
      origin = Origin.of_run(run)
      ref = watch_telemetry([Origin.stopped_event()])

      ctx.admin |> hub(ctx.site.id, origin: origin) |> start(ctx.runnable) |> assert_denied()
      assert_receive {_event, ^ref, _measures, %{reason: :same_workflow}}

      %{"id" => id} =
        ctx.admin |> hub(ctx.site.id, origin: origin) |> start(ctx.closed) |> assert_allowed()

      assert Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false).signal_depth == 1

      deep = %{origin | depth: Origin.limit(ctx.site.id)}
      ctx.admin |> hub(ctx.site.id, origin: deep) |> start(ctx.closed) |> assert_denied()
      assert_receive {_event, ^ref, _measures, %{reason: :too_deep}}
    end
  end
end
