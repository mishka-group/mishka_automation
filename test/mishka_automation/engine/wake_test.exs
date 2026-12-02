# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.WakeTest do
  @moduledoc """
  A wait with a time queues its own `:expire` job for that time, so a delay wakes its run when its
  time comes and not at the scheduler's next minute; a person's card is no different.
  """

  use MishkaAutomation.DataCase, async: false

  use Oban.Testing, repo: MishkaAutomation.Repo

  alias MishkaAutomation.Engine.Workers.Expire

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp workflow!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Wake"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [Map.put(step, "group", "g")],
      "pipes" => []
    }

    workflow =
      MishkaAutomation.create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

    MishkaAutomation.publish_workflow!(workflow, opts(ctx))
  end

  defp open_wait(ctx, run) do
    MishkaAutomation.list_waits!(opts(ctx))
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  test "a delay queues its run's wake for its own time, and that job alone wakes the run", ctx do
    step = %{
      "id" => "pause",
      "type" => "delay",
      "name" => "Pause",
      "settings" => %{"seconds" => 10}
    }

    run = MishkaAutomation.start_run!(%{workflow_id: workflow!(ctx, step).id}, opts(ctx))
    Oban.drain_queue(queue: :automation)

    wait = open_wait(ctx, run)
    assert wait.kind == :timer

    live = %{id: run.workflow_id, actor: ctx.admin, site_id: ctx.site.id}

    assert {:ok, %{run: %{state: :waiting, waits_for: :time}} = overlay} =
             MishkaAutomationWeb.Builder.Live.overlay(:opened, %{shown?: true}, live)

    assert MishkaAutomationWeb.Builder.Live.link_label(%{overlay: overlay}) =~
             ~s(waits at "Pause" until its time comes)

    assert_enqueued(
      worker: Expire,
      args: %{"primary_key" => %{"id" => wait.id}},
      scheduled_at: {wait.until, delta: 1}
    )

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
      [
        Ecto.UUID.dump!(wait.id)
      ]
    )

    Oban.drain_queue(queue: :automation, with_scheduled: true, with_recursion: true)

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
  end

  test "a person's card queues its expiry at the card's own time", ctx do
    step = %{
      "id" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

    run = MishkaAutomation.start_run!(%{workflow_id: workflow!(ctx, step).id}, opts(ctx))
    Oban.drain_queue(queue: :automation)

    wait = open_wait(ctx, run)
    assert wait.kind == :decision

    live = %{id: run.workflow_id, actor: ctx.admin, site_id: ctx.site.id}

    assert {:ok, %{run: %{waits_for: :person}}} =
             MishkaAutomationWeb.Builder.Live.overlay(:opened, %{shown?: true}, live)

    assert_enqueued(worker: Expire, scheduled_at: {wait.until, delta: 1})
  end
end
