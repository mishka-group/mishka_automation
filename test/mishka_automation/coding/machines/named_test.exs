# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.NamedTest do
  @moduledoc """
  A step that names one machine (#71, `MishkaAutomation.Coding.Machines.Named`): only that one gets its task,
  naming it reaches no further than the machine's own page lets the project, asked at the save, before the
  publish and at the run, and a machine that is gone ends the step with its reason instead of a silent wait.
  """
  # Step types are plugged in on a global event, and the hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready, only: [answers!: 2, output: 2, site!: 0]
  import MishkaAutomation.Test.StandInAgent
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaCmsCore.Localized, only: [unmark: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.Coding.Step.Job
  alias MishkaAutomation.{CodingMachine, CodingTask, Usage, Workflow}
  alias MishkaAutomationWeb.Builder.{Audit, Document, WorkflowKind}
  alias MishkaCmsBuilder.{AgentAccess, Graph}

  doctest Named

  setup :set_req_test_to_shared
  setup do: site!()
  setup ctx, do: agent!(ctx, name: "Desk", at_once: 3, owner_id: ctx.admin.id)

  defp ask(machine, settings \\ %{}) do
    %{
      "id" => "ask",
      "type" => "ai.generate",
      "name" => "Ask",
      "group" => "main",
      "settings" =>
        Map.merge(
          %{"work" => "mine", "prompt" => "Greet Ana.", "machine" => machine.id},
          settings
        )
    }
  end

  defp session(machine),
    do: %{
      "id" => "ask",
      "type" => "agent.session",
      "name" => "Ask",
      "group" => "main",
      "settings" => %{"task" => "Greet Ana.", "machine" => machine.id}
    }

  defp draft(step),
    do: %{
      "meta" => %{"name" => "Ask"},
      "metadata" => %{"sandbox_first" => false},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [step]
    }

  defp publish!(ctx, step),
    do: published_workflow!(%{project_id: ctx.project.id, draft: draft(step)}, opts(ctx))

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp task(ctx, run) do
    CodingTask
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp change!(machine, action, params, ctx) do
    {:ok, machine} =
      machine.id
      |> CodingMachine.of(ctx.admin)
      |> elem(1)
      |> CodingMachine.change(action, params, ctx.admin)

    drain()
    machine
  end

  # Its owner opens it to another project instead.
  defp closed_to_project!(ctx) do
    other = create_project!(%{name: "Other"}, opts(ctx))
    change!(ctx.machine, :edit, %{project_ids: [other.id]}, ctx)
  end

  defp ready(agent), do: call!(agent, "tasks.list").ready

  defp refusal({:error, error}), do: Exception.message(error)

  describe "the machine a step names" do
    test "is the only one that gets its task, and its answer goes on", ctx do
      other = agent!(ctx, name: "Rack")
      run = run!(ctx, publish!(ctx, ask(ctx.machine)))
      assert %{machine_id: id, only_machine_id: id} = task(ctx, run)
      assert id == ctx.machine.id
      assert ready(other.agent) == []

      task = take!(ctx.agent)
      hand_in!(ctx.agent, task.task_id, %{"answer" => "Hi Ana"})
      drain()
      assert %{state: :succeeded} = run = reload(ctx, run)
      assert output(run, "ask")["text"] == "Hi Ana"
    end

    test "gets the task of a Coding agent step too, and not one that is started for another",
         ctx do
      other = agent!(ctx, name: "Rack")
      run = run!(ctx, publish!(ctx, session(ctx.machine)))
      assert ready(other.agent) == []
      assert [%{title: "Greet Ana."}] = ready(ctx.agent)
      assert task(ctx, run).only_machine_id == ctx.machine.id
    end

    test "is said on the run when it is paused, and takes the task once it works again", ctx do
      machine = change!(ctx.machine, :pause, %{}, ctx)
      run = run!(ctx, publish!(ctx, ask(ctx.machine)))
      assert reload(ctx, run).state == :waiting

      %{id: id} = task(ctx, run)
      assert %{^id => %{text: text}} = Job.told([id], ctx.site.id)
      assert unmark(text) =~ "The machine Desk is paused"

      change!(machine, :resume, %{}, ctx)
      assert %{title: "Greet Ana."} = take!(ctx.agent)
    end
  end

  describe "a machine that is gone while its step waits" do
    test "unpaired: the API model answers and says why, no other machine under its name gets it",
         ctx do
      answers!(ctx, "Hello from the model")
      run = run!(ctx, publish!(ctx, ask(ctx.machine)))
      assert reload(ctx, run).state == :waiting

      change!(ctx.machine, :unpair, %{why: "The laptop is old"}, ctx)
      again = agent!(ctx, name: "Desk")
      assert ready(again.agent) == []

      assert %{state: :succeeded} = run = reload(ctx, run)
      assert %{"text" => "Hello from the model"} = output = output(run, "ask")
      assert output["fell_back"]["said"] =~ "This machine is not paired any more"
      assert %{state: :stopped} = task(ctx, run)

      # The published version names the old machine still: nobody else gets the next run either.
      answers!(ctx, "Hello again from the model")
      run = run!(ctx, reload_workflow(ctx, run))
      assert %{state: :succeeded} = run = reload(ctx, run)
      assert task(ctx, run) == nil
      assert ready(again.agent) == []
    end

    test "its owner took the project off after the publish: the step stops with that reason",
         ctx do
      workflow = publish!(ctx, ask(ctx.machine, %{"if_off" => "stop"}))
      waiting = run!(ctx, workflow)
      closed_to_project!(ctx)

      assert %{state: :failed} = waiting = reload(ctx, waiting)
      assert inspect(waiting.error) =~ "This project may not send work to this machine"

      next = run!(ctx, workflow)
      assert %{state: :failed} = next = reload(ctx, next)
      assert inspect(next.error) =~ "Desk"
      assert task(ctx, next) == nil
      assert Ash.read!(Usage, tenant: ctx.site.id, authorize?: false) == []
    end

    test "a task its agent works on already stays its own, and is finished once", ctx do
      workflow = publish!(ctx, ask(ctx.machine))
      run = run!(ctx, workflow)
      task = take!(ctx.agent)
      closed_to_project!(ctx)
      assert reload(ctx, run).state == :waiting

      hand_in!(ctx.agent, task.task_id, %{"answer" => "Hi Ana"})
      drain()
      assert %{state: :succeeded} = run = reload(ctx, run)
      assert output(run, "ask")["text"] == "Hi Ana"
    end
  end

  describe "who may name a machine" do
    setup ctx do
      elsewhere = create_project!(%{name: "Elsewhere"}, opts(ctx))

      colleague =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      %{
        theirs:
          ready_machine!(ctx,
            name: "Theirs",
            owner_id: colleague.id,
            project_ids: [elsewhere.id]
          ),
        elsewhere: elsewhere,
        master: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: nil)
      }
    end

    test "a machine that is not open to the project is refused by a save, whoever saves", ctx do
      workflow = publish!(ctx, ask(ctx.machine))

      draft =
        put_in(workflow.draft, ["steps", Access.at(0), "settings", "machine"], ctx.theirs.id)

      for {actor, action} <- [{ctx.admin, :save_draft}, {ctx.master, :master_save_draft}] do
        assert workflow
               |> Ash.Changeset.for_update(
                 action,
                 %{draft: draft, stamp: workflow.draft_revision},
                 actor: actor,
                 tenant: if(action == :save_draft, do: ctx.site.id)
               )
               |> Ash.update()
               |> refusal() =~ "Theirs: This project may not send work to this machine"
      end

      assert {:error, _why} =
               Workflow
               |> Ash.Changeset.for_create(
                 :create,
                 %{name: "New", project_id: ctx.project.id, draft: draft(ask(ctx.theirs))},
                 opts(ctx)
               )
               |> Ash.create()

      # Its own project may.
      assert {:ok, _workflow} =
               Workflow
               |> Ash.Changeset.for_create(
                 :create,
                 %{name: "New", project_id: ctx.elsewhere.id, draft: draft(ask(ctx.theirs))},
                 opts(ctx)
               )
               |> Ash.create()
    end

    test "and by the tools an agent of the hub changes a draft with", ctx do
      workflow = publish!(ctx, ask(ctx.machine))
      {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, workflow, ctx.admin)

      call = fn action, args ->
        Agent
        |> Ash.ActionInput.for_action(action, Map.put(args, :id, workflow.id),
          actor: ctx.admin,
          tenant: ctx.site.id,
          context: %{shared: %{hub: %{client_name: "Claude Code"}}}
        )
        |> Ash.run_action()
      end

      draft =
        put_in(workflow.draft, ["steps", Access.at(0), "settings", "machine"], ctx.theirs.id)

      stamp = Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false).draft_revision

      assert refusal(call.(:draft, %{draft: draft, stamp: stamp})) =~
               "may not send work to this machine"

      ops = [
        %{"op" => "set_up_step", "step" => "ask", "settings" => ask(ctx.theirs)["settings"]}
      ]

      assert refusal(call.(:apply, %{label: "Theirs", ops: ops})) =~
               "may not send work to this machine"
    end

    test "what was named before stays, so the rest of the draft can be changed", ctx do
      workflow = publish!(ctx, ask(ctx.machine))
      closed_to_project!(ctx)
      draft = put_in(workflow.draft, ["steps", Access.at(0), "name"], "Say hello")

      assert {:ok, saved} =
               workflow
               |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts(ctx))
               |> Ash.update()

      # The API model may do it, so the publish is told and not held.
      assert [%{level: :warning, holds: false, message: message}] = audit(ctx, saved)
      assert message =~ "Desk: This project may not send work"

      stop = put_in(draft, ["steps", Access.at(0), "settings", "if_off"], "stop")

      {:ok, saved} =
        saved |> Ash.Changeset.for_update(:save_draft, %{draft: stop}, opts(ctx)) |> Ash.update()

      assert [%{holds: true}] = audit(ctx, saved)

      assert saved
             |> Ash.Changeset.for_update(:go_live, %{}, opts(ctx))
             |> Ash.update()
             |> refusal() =~ "This project may not send work to this machine"
    end

    test "the Audit says a machine that is only paused or closed, and the publish goes on", ctx do
      change!(ctx.machine, :pause, %{}, ctx)
      workflow = publish!(ctx, session(ctx.machine))

      assert [%{holds: false, message: message}] = audit(ctx, workflow)
      assert unmark(message) =~ "The machine Desk is paused"
    end
  end

  defp audit(ctx, workflow) do
    {:ok, graph} = workflow.draft |> Document.to_graph() |> Graph.builder()

    graph
    |> Graph.dump()
    |> Audit.findings(%{id: workflow.id, actor: ctx.admin, site_id: ctx.site.id})
    |> Enum.filter(&(&1.rule == "machine_off"))
  end

  defp reload_workflow(ctx, run),
    do: Ash.get!(Workflow, run.workflow_id, opts(ctx) ++ [action: :read_any])
end
