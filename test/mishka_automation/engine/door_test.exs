# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.DoorTest do
  @moduledoc """
  The door of the call lane (`MishkaAutomation.Engine.Door`): the jobs that come at once start a little apart,
  an idle door holds nobody up, and a site over its limit takes no turn.
  """
  # The door, its rate and the settings cache are the whole server's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Door
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepRun
  alias MishkaCmsCore.Settings

  doctest MishkaAutomation.Engine.Door

  @calls "automation_calls"

  setup :automation_site

  setup do
    on_exit(&Door.open/0)
  end

  defp rate!(rate) do
    before = Application.get_env(:mishka_automation, :engine, [])
    Application.put_env(:mishka_automation, :engine, call_starts_per_second: rate)
    on_exit(fn -> Application.put_env(:mishka_automation, :engine, before) end)
  end

  defp job(ctx), do: %{site_id: ctx.site.id, run_id: Ecto.UUID.generate(), branch_id: nil}
  defp now, do: System.monotonic_time(:millisecond)

  test "a hundred that come in the same moment start 50 ms apart, and no two together" do
    cell = Door.cell(-5)

    slots =
      1..100
      |> Enum.map(fn _job -> Task.async(fn -> Door.take(cell, 0, 50) end) end)
      |> Task.await_many()

    assert Enum.sort(slots) == Enum.map(0..99, &(&1 * 50))
  end

  test "its rate is twice the connections, at least 5, or what a developer says" do
    rate!(nil)
    assert Door.per_second() == max(2 * Defaults.connections(), 5)
    assert Door.interval() == div(1_000, Door.per_second())

    rate!(4)
    assert Door.interval() == 250
  end

  test "a call at an idle door goes in at once, and the next one stands behind it", ctx do
    rate!(1)
    :ok = Door.open(now() - 60_000)
    came = now()

    assert :ok = Door.enter(job(ctx), @calls)
    assert Door.free_at() in (came + 1_000)..(now() + 1_000)
  end

  test "a site over its limit, a step that works and work no queue runs take no turn", ctx do
    Settings.put(Defaults.setting_keys().calls_at_once, 1, site_id: ctx.site.id)
    %{run: run} = running_call!(ctx)
    :ok = Door.open(now() + :timer.hours(1))
    free_at = Door.free_at()

    assert {:error, %AshOban.Errors.SnoozeJob{snooze_for: 5}} = Door.enter(job(ctx), @calls)
    assert :ok = Door.enter(job(ctx), "automation_runs")
    assert :ok = Door.enter(%{job(ctx) | run_id: run.id}, nil)
    assert Door.free_at() == free_at
  end

  # A call of another run of the site that is out now.
  defp running_call!(ctx) do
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

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    StepRun
    |> Ash.Changeset.for_create(
      :record,
      %{
        run_id: run.id,
        step_id: "ask",
        type: "ai.agent",
        key: "#{run.id}:ask:1",
        execution_id: "#{run.id}:ask:1:1",
        lane: :call
      },
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.create!()

    %{run: run}
  end
end
