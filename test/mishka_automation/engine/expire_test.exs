# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ExpireTest do
  @moduledoc """
  A wait's time comes (`MishkaAutomation.Wait :expire`): it wakes the run or branch that waits on
  it; when that one has ended already (its gate skipped it, its run stopped) the wait closes and
  wakes nothing, with no error; when its job has not parked it yet, the wait stays open for the
  scheduler's next look.
  """

  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Expire"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  defp pause(group),
    do: %{
      "id" => "pause",
      "group" => group,
      "type" => "delay",
      "name" => "Pause",
      "settings" => %{"seconds" => 60}
    }

  defp run!(ctx, groups, steps, input) do
    draft = %{
      "meta" => %{"name" => "Expire"},
      "trigger" => %{"type" => "manual"},
      "groups" => groups,
      "steps" => steps
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp waits(ctx, run),
    do: ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))

  defp expire(ctx, wait),
    do: wait |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update()

  defp attach,
    do: :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_wait, :skipped]])

  test "a for-each's delay whose branch the gate skipped closes quietly when its time comes",
       ctx do
    each = %{
      "key" => "each",
      "name" => "Each",
      "mode" => "for_each",
      "rules" => %{"items" => "input.items", "join" => "count", "count" => 1}
    }

    run = run!(ctx, [each], [pause("each")], %{"items" => ["a", "b"]})
    [first, second] = waits(ctx, run) |> Enum.sort_by(& &1.until, DateTime)

    {:ok, _expired} = expire(ctx, first)
    Oban.drain_queue(queue: :automation_branches, with_recursion: true)

    skipped = Ash.get!(MishkaAutomation.Branch, second.branch_id, opts(ctx))
    assert skipped.state == :skipped
    assert Ash.get!(MishkaAutomation.Wait, second.id, opts(ctx)).state == :open

    handler = attach()
    assert {:ok, %{state: :cancelled}} = expire(ctx, second)

    second_id = second.id

    assert_received {[:mishka_cms, :automation_wait, :skipped], ^handler, %{count: 1},
                     %{wait_id: ^second_id, why: :waiter_ended}}

    drain()
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
  end

  test "the delay of a run that failed for good closes quietly when its time comes", ctx do
    run = run!(ctx, [%{"key" => "wait", "name" => "Wait"}], [pause("wait")], %{})
    assert run.state == :waiting
    [wait] = waits(ctx, run)

    run
    |> Ash.Changeset.for_update(:fail, %{error: "The job failed."}, engine(ctx))
    |> Ash.update!()

    assert {:ok, %{state: :cancelled}} = expire(ctx, wait)
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :failed
  end

  test "a wait whose run is not parked yet stays open for the scheduler's next look", ctx do
    run = run!(ctx, [%{"key" => "wait", "name" => "Wait"}], [pause("wait")], %{})
    [wait] = waits(ctx, run)

    run
    |> Ash.Changeset.for_update(:progress, %{}, engine(ctx))
    |> Ash.Changeset.force_change_attribute(:state, :running)
    |> Ash.update!()

    handler = attach()
    assert {:ok, %{state: :open}} = expire(ctx, wait)
    wait_id = wait.id

    assert_received {[:mishka_cms, :automation_wait, :skipped], ^handler, %{count: 1},
                     %{wait_id: ^wait_id, why: :waiter_busy}}

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :running
  end
end
