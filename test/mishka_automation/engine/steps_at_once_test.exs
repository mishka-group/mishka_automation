# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepsAtOnceTest do
  @moduledoc """
  A site's "steps at once" (`MishkaAutomation.Engine.Limits.steps_room/1`): a run's job that finds
  its site already running that many steps elsewhere snoozes instead of failing, and another
  site's run in the same queue goes on.
  """
  # The settings cache is every test's.
  use MishkaAutomation.Test.Case, async: false
  use Oban.Testing, repo: MishkaAutomation.Repo

  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Settings

  @key Defaults.setting_keys().steps_at_once
  @engine %{private: %{ash_oban?: true}}

  setup :automation_site

  setup do
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    project = create_project!(actor: admin, tenant: other.id)
    %{other: %{site: other, admin: admin, project: project}}
  end

  defp start!(%{site: site, admin: admin, project: project}, attrs \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Note"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "note",
          "group" => "g",
          "type" => "flow.log",
          "name" => "Note",
          "settings" => %{"message" => "hi"}
        }
      ]
    }

    opts = [actor: admin, tenant: site.id]
    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts)
    start_run!(Map.put(attrs, :workflow_id, workflow.id), opts)
  end

  # A step of another run of the site that is running now.
  defp running_step!(ctx) do
    busy = start!(ctx)

    StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: busy.id,
        step_id: "slow",
        type: "test.work",
        key: "#{busy.id}:slow:1",
        execution_id: "#{busy.id}:slow:1:1"
      },
      tenant: ctx.site.id,
      context: @engine
    )
    |> Ash.create!()

    busy
  end

  defp state(ctx, run), do: Ash.get!(Run, run.id, opts(ctx)).state

  test "a run over its site's steps at once snoozes, and another site's run goes on", ctx do
    Settings.put(@key, 1, site_id: ctx.site.id)
    assert Defaults.steps_at_once(ctx.site.id) == 1
    busy = running_step!(ctx)

    ref = watch_telemetry([[:mishka_cms, :automation_engine, :snoozed]])
    held = start!(ctx)
    free = start!(ctx.other)

    # the busy run's own running step does not count against its own job, so it walks and ends
    assert %{snoozed: 1, success: 2, failure: 0} =
             Oban.drain_queue(queue: :automation_runs, with_recursion: true)

    site_id = ctx.site.id
    held_id = held.id

    assert_received {_event, ^ref, %{running: 1, limit: 1},
                     %{site_id: ^site_id, run_id: ^held_id, branch_id: nil}}

    assert state(ctx, held) == :queued
    assert state(ctx, busy) == :succeeded
    assert state(ctx.other, free) == :succeeded

    assert [%Oban.Job{state: "scheduled", args: %{"primary_key" => %{"id" => ^held_id}}}] =
             all_enqueued(queue: :automation_runs)
  end

  test "a sandbox run is never held back", ctx do
    Settings.put(@key, 1, site_id: ctx.site.id)
    running_step!(ctx)
    sandboxed = start!(ctx, %{sandbox: true})

    drain()

    assert state(ctx, sandboxed) == :succeeded
  end
end
