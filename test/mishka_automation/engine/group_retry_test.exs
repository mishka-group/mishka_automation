# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.GroupRetryTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  alias MishkaAutomation.Test.Work
  alias MishkaAutomation.Workflow.Draft
  alias MishkaCmsCore.Test.Installer

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.WorkSteps,
        MishkaAutomation.Plugins.event(:step_types)
      )

    Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Retry"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp work(id, group),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => id,
      "group" => group,
      "retry" => %{"max_attempts" => 1}
    }

  defp draft(group, steps, pipes \\ []) do
    oops = if pipes == [], do: [], else: [%{"key" => "oops", "name" => "Oops"}]
    handle = if pipes == [], do: [], else: [work("handle", "oops")]

    %{
      "meta" => %{"name" => "Retry"},
      "trigger" => %{"type" => "manual"},
      "groups" => [group, %{"key" => "after", "name" => "After"}] ++ oops,
      "steps" => steps ++ [work("last", "after")] ++ handle,
      "pipes" => [%{"from" => group["key"], "to" => "after"} | pipes]
    }
  end

  defp each(retry),
    do: %{
      "key" => "each",
      "name" => "Each",
      "mode" => "for_each",
      "rules" => %{"items" => "input.items", "retry" => retry, "lane" => "item"}
    }

  defp run!(ctx, draft, input) do
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp calls(run, prefix),
    do:
      Enum.count(Work.effects(), fn {key, _} ->
        String.starts_with?(key, "#{run.id}:#{prefix}")
      end)

  test "a for-each that fails once passes on its retry, and only what failed runs again", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_group, :retried]])

    items = [1, %{"fail_once" => "b"}, 3]
    run = run!(ctx, draft(each(%{"times" => 1}), [work("get", "each")]), %{"items" => items})

    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"
    # round 1: item 0 ran, item 1 failed, item 2 was skipped or ran; round 2 ran only the rest
    assert Work.effects()["#{run.id}:g1:0:get:1"] == 1
    refute Map.has_key?(Work.effects(), "#{run.id}:g2:0:get:1")
    assert Work.effects()["#{run.id}:g2:1:get:1"] == 1
    assert run.data["steps"]["each__join"]["output"]["ok"] == 3
    run_id = run.id

    assert_received {[:mishka_cms, :automation_group, :retried], ^ref, _,
                     %{run_id: ^run_id, group: "Each"}}
  end

  test "a for-each that fails twice takes its fallback: fail stops the run with the group's sentence",
       ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_group, :fell_back]])

    group = each(%{"times" => 1, "then" => "fail"})
    run = run!(ctx, draft(group, [work("get", "each")]), %{"items" => [%{"fail" => true}]})

    assert run.state == :failed
    assert run.error =~ "Group Each failed"
    assert calls(run, "g1") == 1 and calls(run, "g2") == 1
    assert_received {[:mishka_cms, :automation_group, :fell_back], ^ref, _, %{group: "Each"}}
  end

  test "carry on goes on along the group's pipes, handing the failure on", ctx do
    group = each(%{"times" => 0, "then" => "carry_on"})
    run = run!(ctx, draft(group, [work("get", "each")]), %{"items" => [%{"fail" => true}]})

    assert run.state == :succeeded
    assert run.data["steps"]["last"]["outcome"] == "ok"
    assert run.data["steps"]["each__join"]["outcome"] == "error"
  end

  test "pipe takes the group's If-it-fails pipe after the retries", ctx do
    group = each(%{"times" => 1})
    oops = [%{"from" => "each", "to" => "oops", "on" => "error"}]
    run = run!(ctx, draft(group, [work("get", "each")], oops), %{"items" => [%{"fail" => true}]})

    assert run.state == :succeeded
    assert run.data["steps"]["handle"]["outcome"] == "ok"
    refute Map.has_key?(run.data["steps"], "last")
  end

  test "an in-order group starts over at its first step", ctx do
    group = %{"key" => "main", "name" => "Main", "rules" => %{"retry" => %{"times" => 1}}}
    steps = [work("one", "main"), work("two", "main")]
    run = run!(ctx, draft(group, steps), %{"fail_once" => ["two"]})

    assert run.state == :succeeded
    assert Work.effects()["#{run.id}:one:1"] == 1
    assert Work.effects()["#{run.id}:one:2"] == 1
    assert Work.effects()["#{run.id}:two:2"] == 1
  end

  test "a default group makes no extra step, and an unknown fallback is refused on its group" do
    {:ok, attrs} = Draft.compile(draft(each(%{}), [work("get", "each")]))
    refute Enum.any?(attrs["steps"], &(&1["type"] == "caught"))

    assert {:error, [%{group: "each"}]} =
             Draft.compile(draft(each(%{"then" => "nobody.knows"}), [work("get", "each")]))
  end

  test "an in-order group that carries on hands a failed step on and goes to its next one", ctx do
    group = %{"key" => "main", "name" => "Main", "rules" => %{"on_failure" => "continue"}}
    steps = [work("one", "main"), work("two", "main")]
    run = run!(ctx, draft(group, steps), %{"fail_steps" => ["one", "two"]})

    assert run.state == :succeeded
    assert run.data["steps"]["one"]["output"]["error"] =~ "one"
    assert run.data["steps"]["two"]["outcome"] == "error"
    assert run.data["steps"]["last"]["outcome"] == "ok"
  end
end
