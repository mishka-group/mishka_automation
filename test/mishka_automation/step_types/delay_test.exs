# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.DelayTest do
  @moduledoc """
  "Wait" until a time (#12): a delay step set to a clock time parks its run on a wait that wakes
  at that time in the site's time zone, a job queued for it, and the run goes on when it comes; a
  time already passed goes on at once; a sandbox run waits the same way.
  """
  # The job queue and the site's settings are every test's.
  use MishkaAutomation.Test.Case, async: false

  use Oban.Testing, repo: MishkaAutomation.Repo

  alias MishkaAutomation.Engine.Workers.Expire
  alias MishkaAutomation.Run
  alias MishkaAutomation.Triggers.Defaults

  setup :automation_site

  setup ctx do
    MishkaCmsCore.Settings.put(Defaults.key("timezone"), "Asia/Tokyo", site_id: ctx.site.id)
    :ok
  end

  defp run!(ctx, until, attrs \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Wait until"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "pause",
          "group" => "g",
          "type" => "delay",
          "name" => "Pause",
          "settings" => %{"mode" => "until", "until" => until}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(Map.put(attrs, :workflow_id, workflow.id), opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  # Three hours from now on the minute, written as the site's clock in Tokyo reads it.
  defp in_three_hours do
    at =
      DateTime.utc_now() |> DateTime.add(3, :hour) |> Map.merge(%{second: 0, microsecond: {0, 6}})

    local = DateTime.shift_zone!(at, "Asia/Tokyo")
    {Calendar.strftime(local, "%Y-%m-%d %H:%M"), at}
  end

  defp open_wait(ctx, run),
    do: Enum.find(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))

  for sandbox <- [false, true] do
    test "parks the run until the site's clock reads the time (sandbox: #{sandbox})", ctx do
      {typed, at} = in_three_hours()
      run = run!(ctx, typed, %{sandbox: unquote(sandbox)})

      assert run.state == :waiting
      wait = open_wait(ctx, run)
      assert wait.kind == :timer
      assert DateTime.compare(wait.until, at) == :eq

      assert_enqueued(
        worker: Expire,
        args: %{"primary_key" => %{"id" => wait.id}},
        scheduled_at: {at, delta: 1}
      )

      MishkaAutomation.Repo.query!(
        "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
        [Ecto.UUID.dump!(wait.id)]
      )

      drain(scheduled: true)

      assert Ash.get!(Run, run.id, opts(ctx)).state == :succeeded
    end
  end

  test "a time already passed goes on at once, with no wait", ctx do
    run = run!(ctx, "2020-01-01 09:00")

    assert run.state == :succeeded
    assert open_wait(ctx, run) == nil
  end
end
