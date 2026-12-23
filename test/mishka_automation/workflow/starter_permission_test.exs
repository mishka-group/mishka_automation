# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.StarterPermissionTest do
  @moduledoc """
  A workflow asks one more CMS permission of whoever starts it (#10): a publisher of its project
  who does not hold it starts it through no door, and cannot take it off either; a schedule and an
  event ask it of the person the run acts as. Each as a site admin, a master and on two sites.
  """
  # The memory sites are one global setting, and the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.HubTools

  alias MishkaAutomation.{API, Memory, Run, Scope}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Workflow.StarterPermission
  alias MishkaAutomationWeb.Builder.{Audit, Document}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Accounts.{AdminSite, Permission}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings

  @area "admin:dashboard:automation:workflow"
  @orders "admin:dashboard:shop:order"
  @needs "Starting this workflow also needs a CMS permission"
  @words "#{@orders} (Seeing and changing orders)"
  @engine %{private: %{ash_oban?: true}}

  setup :automation_site

  setup ctx do
    Ash.Seed.seed!(Permission, %{name: @orders, description: "Seeing and changing orders."})

    owner =
      create_user_with_permissions!(["admin:dashboard:automation:*", @orders],
        site_id: ctx.site.id
      )

    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)

    ctx = Map.merge(ctx, %{owner: owner, master: master})
    Map.put(ctx, :publisher, member!(ctx, :publisher))
  end

  defp member!(ctx, role, user \\ nil) do
    user = user || create_user_with_permissions!([@area], site_id: ctx.site.id)

    [
      project_id: ctx.project.id,
      user_id: user.id,
      role: role,
      actor: ctx.admin,
      tenant: ctx.site.id
    ]
    |> Generator.project_member()
    |> Generator.generate()

    user
  end

  defp log_step(more \\ %{}),
    do:
      Map.merge(
        %{
          "id" => "said",
          "group" => "g",
          "type" => "flow.log",
          "name" => "Said",
          "settings" => %{"message" => "Hello"}
        },
        more
      )

  defp draft(steps, trigger \\ %{"type" => "manual"}, limits \\ %{}),
    do: %{
      "meta" => %{"name" => "Refund an order"},
      "triggers" => [trigger],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => steps,
      "limits" => limits
    }

  defp workflow!(ctx, draft \\ draft([log_step()]), owner \\ nil) do
    owner = owner || ctx.owner

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx, owner))
    |> at_level!(4)
    |> asks!(@orders, ctx)
  end

  defp asks!(workflow, permission, ctx),
    do:
      MishkaAutomation.update_workflow_settings!(
        workflow,
        %{starter_permission: permission},
        opts(ctx, ctx.owner)
      )

  defp start(ctx, workflow, person, attrs \\ %{}),
    do: Scope.create(Run, :start, Map.put(attrs, :workflow_id, workflow.id), person, ctx.site.id)

  defp said({:error, %{errors: errors}}),
    do: Enum.map_join(errors, " ", &unmarked(Exception.message(&1)))

  defp runs(ctx), do: Ash.read!(Run, tenant: ctx.site.id, authorize?: false)

  describe "a start" do
    test "is refused to a publisher without it, naming it in words, and writes nothing", ctx do
      workflow = workflow!(ctx)
      ref = watch_telemetry([[:mishka_cms, :automation_run, :refused]])

      said = ctx |> start(workflow, ctx.publisher) |> said()
      assert said =~ "#{@needs} you do not hold: #{@words}."
      assert_received {[:mishka_cms, :automation_run, :refused], ^ref, _, %{check: :permission}}
      assert runs(ctx) == []

      # All of Automation is not it.
      assert ctx |> start(workflow, ctx.admin) |> said() =~ @needs

      for person <- [ctx.owner, ctx.master],
          do: assert({:ok, _run} = start(ctx, workflow, person))

      # Empty again, the role is enough, at once.
      asks!(workflow, nil, ctx)
      assert {:ok, _run} = start(ctx, workflow, ctx.publisher)
    end

    test "a wildcard above it holds it, and a workflow that asks for none costs no read", ctx do
      workflow = workflow!(ctx)
      above = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      assert {:ok, _run} = start(ctx, workflow, above)

      {nil, asked} = queries(fn -> StarterPermission.refusal(workflow, above) end)
      {nil, none} = queries(fn -> StarterPermission.refusal(%{starter_permission: nil}, nil) end)
      assert {asked, none} == {[], []}
    end

    test "in the sandbox goes on, unless a step of it runs for real", ctx do
      assert {:ok, _run} = start(ctx, workflow!(ctx), ctx.publisher, %{sandbox: true})

      real = workflow!(ctx, draft([log_step(%{"sandbox" => %{"mode" => "run"}})]))
      assert ctx |> start(real, ctx.publisher, %{sandbox: true}) |> said() =~ @needs
      assert {:ok, _run} = start(ctx, real, ctx.owner, %{sandbox: true})
    end

    @tag :capture_log
    test "from a failed step, and the whole run again, asks it too", ctx do
      :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

      failing =
        log_step(%{
          "type" => "test.work",
          "settings" => %{},
          "retry" => %{"max_attempts" => 1}
        })

      workflow = workflow!(ctx, draft([failing]))

      {:ok, run} = start(ctx, workflow, ctx.owner, %{input: %{"fail_once" => ["said"]}})
      drain()
      assert Ash.reload!(run, authorize?: false).state == :failed

      again = MishkaAutomation.start_run_from(run.id, %{}, opts(ctx, ctx.publisher))
      assert said(again) =~ @needs
      assert {:ok, _run} = MishkaAutomation.start_run_from(run.id, %{}, opts(ctx, ctx.owner))
    end

    test "through the hub is refused for the person whose key it is", ctx do
      :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      workflow = workflow!(ctx)
      tool = %{name: "runs.start", missing?: false, locked?: false}
      {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :alone)

      call = fn person ->
        person
        |> caller(ctx.site.id, read_only: false, client_name: "Claude Code")
        |> call_tool("runs.start", %{"input" => %{"workflow_id" => workflow.id}})
      end

      assert ctx.publisher |> call.() |> assert_denied() |> inspect() =~ @orders
      assert runs(ctx) == []
      assert {:ok, _answer} = call.(ctx.owner)
      assert [_run] = runs(ctx)
    end

    test "by an extension is refused for the person it acts for", ctx do
      workflow = workflow!(ctx)

      assert {:error, _} =
               refused = API.start_run(ctx.site.id, ctx.publisher, workflow.id)

      assert said(refused) =~ @needs
      assert runs(ctx) == []
      assert {:ok, %Run{}} = API.start_run(ctx.site.id, ctx.owner, workflow.id)
    end

    test "by another workflow fails that step for a run that acts as a person without it", ctx do
      child = workflow!(ctx)

      sub =
        log_step(%{
          "type" => "flow.subflow",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"workflow_id" => child.id, "input" => %{}}
        })

      parent = ctx |> workflow!(draft([sub])) |> asks!(nil, ctx)
      {:ok, run} = start(ctx, parent, ctx.publisher)
      drain()

      failed = Ash.reload!(run, authorize?: false)
      assert failed.state == :failed
      assert unmarked(failed.error) =~ "#{@needs} the person it runs as does not hold: #{@words}."
      assert [_only_the_parent] = runs(ctx)
    end
  end

  describe "a trigger" do
    setup ctx do
      member!(ctx, :publisher, ctx.owner)
      %{schedule: %{"type" => "schedule", "settings" => %{"cron" => "* * * * *"}}}
    end

    defp fire!(ctx, workflow) do
      [trigger] = MishkaAutomation.list_triggers!(workflow.id, opts(ctx))

      {:ok, signal} =
        MishkaAutomation.fire_trigger(trigger, %{event_id: Ash.UUID.generate()},
          tenant: ctx.site.id,
          context: @engine
        )

      signal
    end

    test "asks it of the workflow's owner, whom its run acts as", ctx do
      workflow = workflow!(ctx, draft([log_step()], ctx.schedule), ctx.admin)

      signal = fire!(ctx, workflow)
      assert signal.outcome == :failed

      assert unmarked(signal.note) =~
               "#{@needs} the person it runs as does not hold: #{@orders}"

      assert runs(ctx) == []

      theirs =
        MishkaAutomation.update_workflow_settings!(
          workflow,
          %{owner_id: ctx.owner.id},
          opts(ctx)
        )

      assert fire!(ctx, theirs).outcome == :started
    end

    test "of a memory workflow asks it of the owner too, from what its node keeps", ctx do
      {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
      memory = %{"run_mode" => "memory", "memory" => %{}}
      event = %{"type" => "event", "settings" => %{"event" => "blog:blog_post:after_publish"}}
      workflow = workflow!(ctx, draft([log_step()], event, memory), ctx.admin)
      [trigger] = MishkaAutomation.list_triggers!(workflow.id, opts(ctx))

      fire = fn ->
        {:ok, entry} = Memory.Triggers.entry(trigger.id, ctx.site.id)
        Memory.Fire.fire(entry, Ash.UUID.generate(), %{}, wait: true)
      end

      assert {:skipped, note} = fire.()
      assert unmarked(note) =~ "#{@needs} the person it runs as does not hold: #{@orders}"

      # Kept warm, the refusal costs no read.
      {{:skipped, _note}, tables} = queries(fire)
      assert tables == []

      Memory.Stats.flush_samples()
      assert [%{state: :skipped, error: kept}, %{state: :skipped}] = runs(ctx)
      assert unmarked(kept) =~ @orders

      # A new owner is heard at once.
      MishkaAutomation.update_workflow_settings!(workflow, %{owner_id: ctx.owner.id}, opts(ctx))
      assert {:answered, :ok, _answer} = fire.()
    end
  end

  describe "who may change it" do
    test "only a person who holds what it asks, and what it asked", ctx do
      workflow =
        published_workflow!(
          %{project_id: ctx.project.id, draft: draft([log_step()])},
          opts(ctx, ctx.owner)
        )

      set = fn workflow, person, permission ->
        Scope.update(workflow, :update_settings, %{starter_permission: permission}, person)
      end

      assert workflow.starter_permission == nil
      refused = "Only a person who holds #{@orders} may change this."
      assert workflow |> set.(ctx.publisher, @orders) |> said() =~ refused
      assert {:ok, asking} = set.(workflow, ctx.owner, @orders)

      # A publisher without it cannot take it off, and still saves the other settings.
      assert asking |> set.(ctx.publisher, nil) |> said() =~ refused
      assert asking |> set.(ctx.publisher, @area) |> said() =~ refused

      assert {:ok, %{keep_days: 30, starter_permission: @orders}} =
               Scope.update(
                 asking,
                 :update_settings,
                 %{keep_days: 30, starter_permission: @orders},
                 ctx.publisher
               )

      assert asking |> set.(ctx.master, "admin:dashboard:no:such") |> said() =~
               "The CMS has no such permission."

      assert {:ok, %{starter_permission: nil}} = set.(asking, ctx.master, nil)
    end

    test "a copy asks for the same", ctx do
      workflow = workflow!(ctx)
      copy = MishkaAutomation.duplicate_workflow!(workflow.id, opts(ctx, ctx.publisher))
      assert copy.starter_permission == @orders
    end
  end

  test "each site's workflows ask for their own, and a person of one starts none of the other",
       ctx do
    there = automation_site(%{})
    owner = create_user_with_permissions!(["*"], site_id: there.site.id)

    open =
      published_workflow!(
        %{project_id: there.project.id, draft: draft([log_step()])},
        opts(there, owner)
      )

    closed = workflow!(ctx)

    # The other site's person holds the permission, on their own site only.
    assert {:error, _not_yours} = start(ctx, closed, owner)
    assert {:ok, _run} = start(there, open, owner)
    assert {:ok, _run} = start(there, open, there.admin)
    assert runs(ctx) == []
  end

  test "the Audit warns when the workflow's own person does not hold it", ctx do
    findings = fn workflow, person ->
      {:ok, graph} = [log_step()] |> draft() |> Document.to_graph() |> Graph.builder()

      graph
      |> Graph.dump()
      |> Audit.findings(%{actor: person, site_id: ctx.site.id, id: workflow && workflow.id})
      |> Enum.filter(&(&1.rule == "starter_permission"))
    end

    held = workflow!(ctx)
    lacking = workflow!(ctx, draft([log_step()]), ctx.admin)

    for person <- [ctx.owner, ctx.master] do
      assert findings.(held, person) == []
      assert [%{level: :warning, message: message}] = findings.(lacking, person)
      assert unmarked(message) =~ "the person it runs as does not hold: #{@words}."
    end

    assert findings.(nil, ctx.admin) == []
  end
end
