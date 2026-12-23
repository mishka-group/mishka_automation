# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunTest do
  use MishkaAutomation.Test.Case, async: false

  @workflow "admin:dashboard:automation:workflow"

  @draft %{
    "meta" => %{"name" => "Digest"},
    "triggers" => [%{"type" => "manual"}],
    "inputs" => %{
      "fields" => [
        %{"name" => "topic", "type" => "string", "label" => "Topic", "required" => true}
      ]
    },
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      },
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}]
  }

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    people =
      for role <- [:viewer, :runner, :publisher], into: %{} do
        user = create_user_with_permissions!([@workflow], site_id: site.id)

        MishkaAutomation.add_member!(%{project_id: project.id, user_id: user.id, role: role},
          actor: admin,
          tenant: site.id
        )

        {role, user}
      end

    draft =
      create_workflow!(%{project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    live =
      create_workflow!(%{project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    live = MishkaAutomation.publish_workflow!(live, actor: admin, tenant: site.id)

    %{people: people, draft: draft, live: live}
  end

  defp start(ctx, workflow, params, actor),
    do: MishkaAutomation.start_run(Map.put(params, :workflow_id, workflow.id), opts(ctx, actor))

  test "a runner starts a run of a live workflow, pinned to its version, with its input checked",
       ctx do
    runner = ctx.people.runner

    assert {:ok, run} =
             start(ctx, ctx.live, %{input: %{"topic" => " News "}, reason: "Try it"}, runner)

    assert run.state == :queued
    assert run.version_id == ctx.live.live_version_id
    assert run.definition == nil
    assert run.steps_total == 2
    assert run.level_at_start == ctx.live.level
    assert run.input == %{"topic" => "News"}
    assert run.started_by_id == runner.id
    assert run.started_by_kind == :person
  end

  test "an input the workflow refuses starts nothing", ctx do
    assert {:error, error} = start(ctx, ctx.live, %{input: %{}}, ctx.people.runner)
    assert Exception.message(error) =~ "topic"
  end

  test "a draft runs only in the sandbox, from its draft", ctx do
    runner = ctx.people.runner
    assert {:error, _} = start(ctx, ctx.draft, %{input: %{"topic" => "x"}}, runner)

    assert {:ok, run} = start(ctx, ctx.draft, %{input: %{"topic" => "x"}, sandbox: true}, runner)
    assert run.version_id == nil
    assert run.definition["meta"]["name"] == "Digest"
  end

  test "a paused workflow starts nothing", ctx do
    paused = MishkaAutomation.pause_workflow!(ctx.live, opts(ctx, ctx.admin))
    assert {:error, error} = start(ctx, paused, %{input: %{"topic" => "x"}}, ctx.people.runner)
    assert Exception.message(error) =~ "paused"
  end

  test "a viewer reads runs but neither starts nor cancels one", ctx do
    {:ok, run} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, ctx.people.runner)
    viewer = ctx.people.viewer

    assert {:error, _} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, viewer)
    assert {:ok, [%{id: id}]} = MishkaAutomation.list_runs(opts(ctx, viewer))
    assert id == run.id
    assert {:error, %Ash.Error.Forbidden{}} = MishkaAutomation.cancel_run(run, opts(ctx, viewer))
  end

  test "a publisher cancels a run once; a runner may not (#57)", ctx do
    {:ok, run} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, ctx.people.runner)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.cancel_run(run, opts(ctx, ctx.people.runner))

    assert {:ok, cancelled} =
             MishkaAutomation.cancel_run(
               run,
               %{reason: "Wrong input"},
               opts(ctx, ctx.people.publisher)
             )

    assert cancelled.state == :cancelled
    assert cancelled.finished_at
    assert cancelled.stopped_by_id == ctx.people.publisher.id
    assert {:error, _} = MishkaAutomation.cancel_run(cancelled, opts(ctx, ctx.people.publisher))
  end

  test "a run that ended since it was read is not cancelled again, by its site or a master",
       ctx do
    {:ok, run} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, ctx.people.runner)
    cancel = &MishkaAutomation.Scope.update(run, :cancel, %{reason: &1}, &2)
    assert {:ok, _cancelled} = cancel.("First", ctx.admin)

    for actor <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      assert {:error, error} = cancel.("Again", actor)
      assert Exception.message(error) =~ "This run had already ended"
      assert %{error: "First"} = MishkaAutomation.get_run!(run.id, opts(ctx, ctx.admin))
    end
  end

  test "another site's Automation admin reads none of this site's runs, by any read", ctx do
    {:ok, run} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, ctx.people.runner)
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:error, _not_found} =
             Ash.get(MishkaAutomation.Run, run.id, action: :read_any, actor: stranger)

    assert {:ok, []} = Ash.read(MishkaAutomation.Run, action: :read_any, actor: stranger)
  end

  test "moving a run's time limit for waiting is the engine's, never a person's", ctx do
    {:ok, run} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, ctx.people.runner)

    for person <- [ctx.admin, ctx.people.publisher] do
      assert {:error, %Ash.Error.Forbidden{}} =
               run
               |> Ash.Changeset.for_update(:spare_waiting, %{seconds: 3600}, opts(ctx, person))
               |> Ash.update()
    end
  end

  test "someone outside the project sees no run", ctx do
    {:ok, _run} = start(ctx, ctx.live, %{input: %{"topic" => "x"}}, ctx.people.runner)
    outsider = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
    assert {:ok, []} = MishkaAutomation.list_runs(opts(ctx, outsider))
  end
end
