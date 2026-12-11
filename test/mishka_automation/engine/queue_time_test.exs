# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.QueueTimeTest do
  @moduledoc """
  Every job of an Automation queue reports how long it waited for a slot
  (`MishkaAutomation.Engine.QueueTime`), named by its queue.
  """
  # The job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  setup :automation_site

  test "a run's job reports its wait on automation_runs", ctx do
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
    ref = watch_telemetry([[:mishka_cms, :automation_queue, :waited]])
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    assert_received {_event, ^ref, %{wait: wait},
                     %{
                       queue: :automation_runs,
                       worker: "MishkaAutomation.Engine.Workers.Advance",
                       attempt: 1
                     }}

    assert is_integer(wait) and wait >= 0
  end

  test "a job of another queue reports nothing" do
    ref = watch_telemetry([[:mishka_cms, :automation_queue, :waited]])
    job = %Oban.Job{queue: "default", worker: "Other", attempt: 1}
    :telemetry.execute([:oban, :job, :start], %{system_time: 0}, %{job: job, conf: nil})
    refute_received {_event, ^ref, _measurements, %{worker: "Other"}}
  end
end
