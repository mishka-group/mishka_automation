# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.StepsAtOnceTest do
  @moduledoc """
  A site's "steps at once" and "model calls at once" (`MishkaAutomation.Engine.Limits.room/1`): a run's job
  that finds its site already running that many steps of its lane elsewhere snoozes instead of failing, and
  another site's run in the same queue goes on.
  """
  # The settings cache is every test's.
  use MishkaAutomation.Test.Case, async: false
  use Oban.Testing, repo: MishkaAutomation.Repo

  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Settings

  @key Defaults.setting_keys().steps_at_once
  @calls Defaults.setting_keys().calls_at_once
  @engine %{private: %{ash_oban?: true}}

  defmodule Thinks do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.thinks",
      label: "Thinks",
      summary: "Answers at once, in the call lane.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      lane: :call,
      outcomes: ["ok"]

    @impl Jido.Action
    def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
  end

  defmodule Steps do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Engine.StepsAtOnceTest.Thinks]}}
  end

  setup :automation_site

  setup do
    :ok = plug_in(:step_types, Steps)
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    project = create_project!(actor: admin, tenant: other.id)
    %{other: %{site: other, admin: admin, project: project}}
  end

  defp start!(%{site: site, admin: admin} = ctx, attrs \\ %{}) do
    {type, attrs} = Map.pop(attrs, :type, "flow.log")
    workflow = workflow!(ctx, type)
    start_run!(Map.put(attrs, :workflow_id, workflow.id), actor: admin, tenant: site.id)
  end

  defp workflow!(%{site: site, admin: admin, project: project}, type) do
    settings = if type == "flow.log", do: %{"message" => "hi"}, else: %{}

    draft = %{
      "meta" => %{"name" => "Note"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "note",
          "group" => "g",
          "type" => type,
          "name" => "Note",
          "settings" => settings
        }
      ]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, actor: admin, tenant: site.id)
  end

  # A step of another run of the site that is running now.
  defp running_step!(ctx, lane \\ :work), do: running_step!(ctx, start!(ctx), lane)

  defp running_step!(ctx, busy, lane) do
    StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: busy.id,
        step_id: "slow",
        type: "test.work",
        key: "#{busy.id}:slow:1",
        execution_id: "#{busy.id}:slow:1:1",
        lane: lane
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
                     %{site_id: ^site_id, run_id: ^held_id, branch_id: nil, lane: :work}}

    assert state(ctx, held) == :queued
    assert state(ctx, busy) == :succeeded
    assert state(ctx.other, free) == :succeeded

    assert [%Oban.Job{state: "scheduled", args: %{"primary_key" => %{"id" => ^held_id}}}] =
             all_enqueued(queue: :automation_runs)
  end

  test "a run over its site's model calls at once snoozes in the call lane, and another site's goes on",
       ctx do
    Settings.put(@calls, 1, site_id: ctx.site.id)
    assert Defaults.calls_at_once(ctx.site.id) == 1
    assert Defaults.calls_at_once(ctx.other.site.id) == 20
    running_step!(ctx, :call)

    ref = watch_telemetry([[:mishka_cms, :automation_engine, :snoozed]])
    held = start!(ctx, %{type: "test.thinks"})
    free = start!(ctx.other, %{type: "test.thinks"})
    plain = start!(ctx)

    Oban.drain_queue(queue: :automation_runs)

    assert %{snoozed: 1, success: 1, failure: 0} = Oban.drain_queue(queue: :automation_calls)

    held_id = held.id
    assert_received {_event, ^ref, %{running: 1, limit: 1}, %{run_id: ^held_id, lane: :call}}
    refute_received {_event, ^ref, _count, _job}

    assert state(ctx, held) == :running
    assert state(ctx.other, free) == :succeeded
    assert state(ctx, plain) == :succeeded
  end

  test "a step that waits for a model is none of the site's steps at once", ctx do
    Settings.put(@key, 1, site_id: ctx.site.id)
    running_step!(ctx, :call)
    plain = start!(ctx)

    assert %{snoozed: 0, failure: 0} = Oban.drain_queue(queue: :automation_runs)
    assert state(ctx, plain) == :succeeded
  end

  test "the steps a deploy cut go on, also when more were out than the site lets", ctx do
    Settings.put(@calls, 1, site_id: ctx.site.id)
    cut = for _run <- 1..3, do: start!(ctx, %{type: "test.thinks"})
    Oban.drain_queue(queue: :automation_runs)
    Enum.each(cut, &running_step!(ctx, &1, :call))

    assert %{snoozed: 0, success: 3, failure: 0} = Oban.drain_queue(queue: :automation_calls)
    for run <- cut, do: assert(state(ctx, run) == :succeeded)
  end

  test "a run whose agent thinks is one of its workflow's runs at the same time", ctx do
    opts = opts(ctx)

    workflow =
      ctx
      |> workflow!("test.thinks")
      |> MishkaAutomation.update_workflow_settings!(%{max_parallel_runs: 1}, opts)

    thinks = start_run!(%{workflow_id: workflow.id}, opts)
    Oban.drain_queue(queue: :automation_runs)
    assert [_hopped] = all_enqueued(queue: :automation_calls)

    assert %{state: :held} = next = start_run!(%{workflow_id: workflow.id}, opts)
    drain()
    assert state(ctx, thinks) == :succeeded
    assert state(ctx, next) == :succeeded
  end

  test "a sandbox run is never held back", ctx do
    Settings.put(@key, 1, site_id: ctx.site.id)
    running_step!(ctx)
    sandboxed = start!(ctx, %{sandbox: true})

    drain()

    assert state(ctx, sandboxed) == :succeeded
  end
end
