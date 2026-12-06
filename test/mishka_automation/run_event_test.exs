# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunEventTest do
  @moduledoc """
  A run's journal and each step's log are rows (`MishkaAutomation.RunEvent`): only the engine
  writes them (`MishkaAutomation.Engine.Journal.write/3`), a viewer of the run's project reads them in the
  order they were written, a page that reconnects reads only what came after, and each line is
  broadcast on the run's topic.
  """
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Engine.Journal
  alias MishkaAutomation.{RunEvent, StepRun}

  @workflow "admin:dashboard:automation:workflow"

  @draft %{
    "meta" => %{"name" => "Digest"},
    "trigger" => %{"type" => "manual"},
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    viewer = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: viewer.id, role: :viewer},
      actor: admin,
      tenant: site.id
    )

    workflow =
      MishkaAutomation.create_workflow!(%{project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    run =
      MishkaAutomation.start_run!(%{workflow_id: workflow.id, sandbox: true},
        actor: admin,
        tenant: site.id
      )

    step_run =
      StepRun
      |> Ash.Changeset.for_create(
        :record,
        %{
          run_id: run.id,
          step_id: "fetch",
          type: "http",
          key: "run:fetch:1",
          execution_id: "e-#{run.id}"
        },
        tenant: site.id,
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.create!()

    %{site: site, admin: admin, viewer: viewer, run: run, step_run: step_run}
  end

  test "the engine writes the journal and a step's log, read in the order written", ctx do
    {:ok, first} = Journal.write(ctx.run, "run_started", message: "The run started.")

    {:ok, line} =
      Journal.write(ctx.run, "log",
        step_run: ctx.step_run,
        message: "GET https://example.com: 200",
        meta: %{"status" => 200}
      )

    {:ok, last} = Journal.write(ctx.run, "run_finished", message: "The run finished well.")

    assert first.seq < line.seq and line.seq < last.seq

    opts = [actor: ctx.viewer, tenant: ctx.site.id]

    assert ["run_started", "run_finished"] =
             ctx.run.id |> MishkaAutomation.run_journal!(opts) |> Enum.map(& &1.kind)

    assert [%{message: "GET https://example.com: 200", meta: %{"status" => 200}}] =
             MishkaAutomation.step_log!(ctx.step_run.id, opts)

    assert ["log", "run_finished"] =
             ctx.run.id
             |> MishkaAutomation.run_events_after!(first.seq, opts)
             |> Enum.map(& &1.kind)
  end

  test "nobody but the engine writes a line", ctx do
    attributes = %{run_id: ctx.run.id, kind: "log", message: "Written by hand."}

    for actor <- [ctx.admin, ctx.viewer] do
      assert {:error, %Ash.Error.Forbidden{}} =
               RunEvent
               |> Ash.Changeset.for_create(:write, attributes, actor: actor, tenant: ctx.site.id)
               |> Ash.create()
    end
  end

  test "someone outside the project, or of another site, reads no line", ctx do
    {:ok, _line} = Journal.write(ctx.run, "run_started", message: "The run started.")

    outsider = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
    elsewhere = create_site!()

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: elsewhere.id)

    assert MishkaAutomation.run_journal!(ctx.run.id, actor: outsider, tenant: ctx.site.id) == []

    refute match?(
             {:ok, [_ | _]},
             MishkaAutomation.run_journal(ctx.run.id, actor: stranger, tenant: ctx.site.id)
           )

    assert MishkaAutomation.run_journal!(ctx.run.id, actor: stranger, tenant: elsewhere.id) == []
  end

  test "each line is broadcast on its run's topic, with telemetry", ctx do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    endpoint.subscribe(MishkaAutomation.Topics.run_events(ctx.run.id))

    test_pid = self()
    handler = "run-event-test-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      Journal.written_event(),
      fn _event, measurements, metadata, _ ->
        send(test_pid, {:written, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    {:ok, line} = Journal.write(ctx.run, "wait_opened", message: "A card was sent.")

    assert_receive %Phoenix.Socket.Broadcast{
      payload: %Ash.Notifier.Notification{data: %RunEvent{seq: seq}}
    }

    assert seq == line.seq
    assert_receive {:written, %{count: 1}, %{kind: "wait_opened", step_run_id: nil}}
  end

  test "a kind is a word, or an extension's name and a word", ctx do
    assert {:ok, _} = Journal.write(ctx.run, "my_extension.checked", message: "Checked.")
    assert {:error, _} = Journal.write(ctx.run, "Not A Kind", message: "No.")
  end
end
