# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AgentTest do
  @moduledoc """
  An agent in the workflow builder (#204, `MishkaAutomation.Builder.Agent`): it reads, changes,
  tries and takes back a workflow's draft through the builder's session only while a person has
  turned agents on; each op goes through the canvas form's own validation, a script holds to the
  same limits as a person's, no level or limit is loosened, and a whole draft keeps to the stamp
  the agent read.
  """
  # Editor sessions, holds and the builder's kinds are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.{AgentAccess, AgentKindDocument, DocumentSession}
  alias MishkaCmsBuilder.States.EditorSessionState

  @agent %{shared: %{hub: %{client_name: "Claude Code"}}}

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, %{resource_id: id}} when id == workflow.id, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{site: site, admin: admin, project: project, workflow: workflow}
  end

  defp on!(%{workflow: workflow, admin: admin}) do
    {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, workflow, admin)
    :ok
  end

  defp agent(action, args, actor, tenant) do
    Agent
    |> Ash.ActionInput.for_action(action, args, actor: actor, tenant: tenant, context: @agent)
    |> Ash.run_action()
  end

  defp apply!(ctx, ops, extra \\ %{}) do
    agent(
      :apply,
      Map.merge(%{id: ctx.workflow.id, label: "Agent's change", ops: ops}, extra),
      ctx.admin,
      ctx.site.id
    )
  end

  defp saved(workflow),
    do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false)

  defp step(workflow, id),
    do: Enum.find(saved(workflow).draft["steps"], &(&1["id"] == id))

  defp refusal({:error, error}), do: Exception.message(error)

  describe "agents off" do
    test "every tool of the builder is refused with the sentence, and nothing changes", ctx do
      for {action, args} <- [
            {:read_graph, %{id: ctx.workflow.id}},
            {:apply,
             %{id: ctx.workflow.id, label: "x", ops: [%{"op" => "remove_step", "step" => "wait"}]}},
            {:read_problems, %{id: ctx.workflow.id}},
            {:draft, %{id: ctx.workflow.id, draft: @draft, stamp: 0}}
          ] do
        assert {:error, %Ash.Error.Forbidden{} = error} =
                 agent(action, args, ctx.admin, ctx.site.id)

        assert Exception.message(error) =~ "Agents are off for this document", "#{action}"
      end

      assert step(ctx.workflow, "wait")
    end
  end

  describe "agents on" do
    setup :on!

    test "read_graph answers the draft, its stamp and the ops apply takes", ctx do
      assert {:ok, read} = agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)

      assert read.stamp == saved(ctx.workflow).draft_revision
      assert Enum.any?(read.document.nodes, &(&1.id == "wait"))
      assert %{needs: ["type", "group"]} = Enum.find(read.ops, &(&1.op == "add_step"))

      assert %{setup: %{"mode" => modes}} = Enum.find(read.ops, &(&1.op == "add_group"))
      assert modes =~ "for_each"
      assert %{setup: %{"is" => compares}} = Enum.find(read.ops, &(&1.op == "add_pipe"))
      assert compares =~ "not_empty"
      assert %{fields: %{"type" => types}} = Enum.find(read.ops, &(&1.op == "set_inputs"))
      assert Enum.all?(~w(string integer select), &(types =~ &1))
    end

    test "read_graph tells a step and the trigger as the canvas draws them now, not as they were made",
         ctx do
      lines = fn document -> Map.new(document.nodes, &{&1.id, unmarked(to_string(&1.line))}) end

      drawn = fn ->
        {:ok, read} = agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)
        read.document
      end

      fetch = %{
        "op" => "add_step",
        "group" => "main",
        "type" => "http",
        "id" => "get",
        "name" => "Get"
      }

      assert {:ok, _landed} = apply!(ctx, [fetch])
      assert %{"get" => "new · not set up yet", "trigger" => "By hand"} = lines.(drawn.())

      ops = [
        %{"op" => "set_trigger", "type" => "schedule", "settings" => %{"cron" => "0 9 * * 1"}},
        %{"op" => "set_up_step", "step" => "get", "settings" => %{"url" => "https://example.com"}}
      ]

      assert {:ok, %{document: tried}} = apply!(ctx, ops, %{dry_run: true})
      assert {:ok, _landed} = apply!(ctx, ops)
      after_it = drawn.()

      assert %{"get" => "http", "trigger" => starts} = lines.(after_it)
      assert starts =~ "Monday"
      assert lines.(tried) == lines.(after_it)
      assert Enum.find(after_it.nodes, &(&1.id == "trigger")).icon == "clock"
    end

    test "the longest names read_graph tells are the ones apply takes", ctx do
      assert {:ok, %{ops: ops}} =
               agent(:read_graph, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)

      for %{op: op, name_most: most} <- ops,
          op in ~w(rename_step rename_group add_group add_step) do
        about = %{
          "rename_step" => %{"step" => "wait"},
          "rename_group" => %{"group" => "main"},
          "add_step" => %{"group" => "main", "type" => "delay", "settings" => %{"seconds" => 5}},
          "add_group" => %{}
        }

        sent = fn letters ->
          [Map.merge(%{"op" => op, "name" => String.duplicate("n", letters)}, about[op])]
        end

        assert {:ok, _fits} = apply!(ctx, sent.(most), %{dry_run: true})
        assert {:error, _too_long} = apply!(ctx, sent.(most + 1), %{dry_run: true})
      end
    end

    test "a step that ends by its labels is followed by a pipe of each label", ctx do
      ops = [
        %{
          "op" => "add_step",
          "group" => "main",
          "type" => "ai.classify",
          "id" => "sort",
          "name" => "Sort it",
          "settings" => %{
            "prompt" => "{{input.message}}",
            "labels" => [
              %{"key" => "order", "means" => "They buy."},
              %{"key" => "complaint", "means" => "They complain."}
            ]
          }
        },
        %{"op" => "add_group", "name" => "Tell", "id" => "tell"},
        %{
          "op" => "add_pipe",
          "from" => "main",
          "to" => "tell",
          "kind" => "success",
          "setup" => %{"on" => "complaint"}
        }
      ]

      assert {:ok, _landed} = apply!(ctx, ops)

      assert [%{"kind" => "success", "on" => "complaint"}] =
               saved(ctx.workflow).draft["pipes"]
    end

    test "add_pipe makes a pipe of the kind it names, and one the kind refuses lands nothing",
         ctx do
      group = %{"op" => "add_group", "name" => "After", "id" => "after"}
      pipe = %{"op" => "add_pipe", "from" => "main", "to" => "after"}

      assert {:error, refused} =
               apply!(ctx, [
                 group,
                 Map.merge(pipe, %{"kind" => "failure", "setup" => %{"on" => "no"}})
               ])

      assert Exception.message(refused) =~ "ops.1.pipe"
      assert saved(ctx.workflow).draft["pipes"] in [nil, []]

      assert {:ok, _landed} =
               apply!(ctx, [
                 group,
                 %{group | "name" => "Else", "id" => "else"},
                 Map.merge(pipe, %{"kind" => "always", "name" => "Go on"}),
                 Map.merge(pipe, %{
                   "to" => "else",
                   "kind" => "condition",
                   "setup" => %{
                     "value" => "steps.wait.output.at",
                     "is" => "not_empty"
                   }
                 })
               ])

      assert [%{"kind" => "always", "label" => "Go on"}, %{"kind" => "condition"} = rule] =
               saved(ctx.workflow).draft["pipes"]

      assert %{"is" => "not_empty"} = rule["condition"]
    end

    test "add_step then set_up_step in one call: one step, saved, the History names the agent",
         ctx do
      ops = [
        %{
          "op" => "add_step",
          "type" => "delay",
          "group" => "main",
          "id" => "pause",
          "name" => "Pause"
        },
        %{"op" => "set_up_step", "step" => "pause", "settings" => %{"seconds" => 30}}
      ]

      assert {:ok, %{saved: true, step_id: step_id}} = apply!(ctx, ops)
      assert %{"name" => "Pause", "settings" => %{"seconds" => 30}} = step(ctx.workflow, "pause")

      {:ok, session} = DocumentSession.resume(WorkflowKind.key(), ctx.workflow.id, ctx.admin.id)
      assert [%{id: ^step_id, agent: "Claude Code", label: "Agent's change"} | _] = session.past
    end

    test "a dry run stores nothing and answers the draft as it would be", ctx do
      revision = saved(ctx.workflow).draft_revision
      ops = [%{"op" => "rename_step", "step" => "wait", "name" => "Wait a bit"}]

      assert {:ok, %{dry_run: true, touched: %{changed: ["wait"]}}} =
               apply!(ctx, ops, %{dry_run: true})

      assert saved(ctx.workflow).draft_revision == revision
      assert step(ctx.workflow, "wait")["name"] == "Wait"
    end

    test "a bad op is refused by the canvas form's own validation, naming its place and field",
         ctx do
      long = String.duplicate("a", 41)

      assert refusal(apply!(ctx, [%{"op" => "rename_step", "step" => "wait", "name" => long}])) =~
               "ops.0.name"

      assert refusal(
               apply!(ctx, [
                 %{"op" => "rename_step", "step" => "wait", "name" => "Ok"},
                 %{"op" => "set_up_step", "step" => "wait", "settings" => %{"seconds" => "soon"}}
               ])
             ) =~ "ops.1.seconds"

      assert refusal(apply!(ctx, [%{"op" => "remove_step", "step" => "wait", "to" => "x"}])) =~
               "remove_step does not take to"

      assert refusal(apply!(ctx, [%{"op" => "move_step", "step" => "ghost", "group" => "main"}])) =~
               "There is no step ghost"

      assert step(ctx.workflow, "wait")["name"] == "Wait"
    end

    test "undo takes the agent's own step back", ctx do
      {:ok, %{step_id: step_id}} =
        apply!(ctx, [%{"op" => "rename_step", "step" => "wait", "name" => "Wait more"}])

      assert step(ctx.workflow, "wait")["name"] == "Wait more"

      assert {:ok, %{undone: ^step_id, saved: true}} =
               agent(:undo, %{id: ctx.workflow.id, step_id: step_id}, ctx.admin, ctx.site.id)

      assert step(ctx.workflow, "wait")["name"] == "Wait"
    end

    test "check lists what stops a publish", ctx do
      {:ok, _} =
        apply!(ctx, [%{"op" => "add_group", "name" => "Lonely", "id" => "lonely"}])

      assert {:ok, %{problems: [_ | _] = problems}} =
               agent(:read_problems, %{id: ctx.workflow.id}, ctx.admin, ctx.site.id)

      assert Enum.any?(problems, &(&1.container == "lonely"))
    end
  end

  describe "levels, limits and scripts" do
    setup :on!

    test "a group's level is never raised, by workflows.apply or by the builder's own ops", ctx do
      assert refusal(
               apply!(ctx, [
                 %{"op" => "set_up_group", "group" => "main", "setup" => %{"level" => 4}}
               ])
             ) =~ "level"

      {:ok, _lowered} =
        apply!(ctx, [%{"op" => "set_up_group", "group" => "main", "setup" => %{"level" => 1}}])

      raw = %{
        kind: WorkflowKind.key(),
        id: ctx.workflow.id,
        label: "Raw",
        ops: [%{"kind" => "set_data", "id" => "main", "path" => ["level"], "value" => 2}]
      }

      assert {:error, error} =
               AgentKindDocument
               |> Ash.ActionInput.for_action(:apply_ops, raw,
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 context: @agent
               )
               |> Ash.run_action()

      assert Exception.message(error) =~ "does not raise the level"
    end

    test "a whole draft that raises a limit is refused; one that lowers it is kept", ctx do
      stamp = saved(ctx.workflow).draft_revision
      raised = put_in(@draft, ["limits"], %{"max_steps" => 5000})

      assert refusal(
               agent(
                 :draft,
                 %{id: ctx.workflow.id, draft: raised, stamp: stamp},
                 ctx.admin,
                 ctx.site.id
               )
             ) =~
               "max_steps"

      lowered = put_in(@draft, ["limits"], %{"max_steps" => 10})

      assert {:ok, %{saved: true}} =
               agent(
                 :draft,
                 %{id: ctx.workflow.id, draft: lowered, stamp: stamp},
                 ctx.admin,
                 ctx.site.id
               )
    end

    test "a script needs the script permission, and its limits are a person's", ctx do
      editor =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      [
        project_id: ctx.project.id,
        user_id: editor.id,
        role: :editor,
        actor: ctx.admin,
        tenant: ctx.site.id
      ]
      |> Generator.project_member()
      |> Generator.generate()

      script = %{
        "op" => "add_step",
        "type" => "script.lua",
        "group" => "main",
        "id" => "calc",
        "settings" => %{"code" => "return 1"}
      }

      assert {:error, error} =
               agent(
                 :apply,
                 %{id: ctx.workflow.id, label: "Script", ops: [script]},
                 editor,
                 ctx.site.id
               )

      assert Exception.message(error) =~ "admin:dashboard:automation:script"

      over = put_in(script, ["settings", "time_limit_ms"], 99_999)
      assert refusal(apply!(ctx, [over])) =~ "ops.0.time_limit_ms"

      assert {:ok, %{saved: true}} = apply!(ctx, [script])
      assert step(ctx.workflow, "calc")["settings"]["code"] == "return 1"
    end
  end

  describe "a whole draft" do
    setup :on!

    test "a stale stamp is refused and the open builder keeps its work", ctx do
      {:ok, %{saved: true}} =
        apply!(ctx, [%{"op" => "rename_step", "step" => "wait", "name" => "Kept"}])

      stale = saved(ctx.workflow).draft_revision - 1
      other = put_in(@draft, ["steps", Access.at(0), "name"], "Over it")

      assert refusal(
               agent(
                 :draft,
                 %{id: ctx.workflow.id, draft: other, stamp: stale},
                 ctx.admin,
                 ctx.site.id
               )
             ) =~
               "is stale"

      assert step(ctx.workflow, "wait")["name"] == "Kept"
    end
  end

  describe "sites" do
    setup :on!

    test "another site's admin reaches nothing; a master reaches it on its site", ctx do
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert {:error, _refused} = agent(:read_graph, %{id: ctx.workflow.id}, stranger, other.id)

      assert {:error, _refused} =
               agent(:read_graph, %{id: ctx.workflow.id}, stranger, ctx.site.id)

      master = create_user_with_permissions!(["*"], [])
      acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)

      assert {:ok, %{document: _doc}} =
               agent(:read_graph, %{id: ctx.workflow.id}, acting, ctx.site.id)
    end
  end
end
