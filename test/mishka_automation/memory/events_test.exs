# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.EventsTest do
  @moduledoc """
  A CMS event of a memory workflow (#142): it starts a memory run with the event's data, queues
  no job and stores no signal or run, while a durable workflow listening on the same event still
  gets its job. A workflow whose limits are full and that says `on_full: "spill"` runs durable
  instead.
  """
  # The sites list is one global setting; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Memory, Run, Signal}
  alias MishkaAutomation.Memory.Admission
  alias MishkaAutomation.Triggers.Events
  alias MishkaCmsCore.Settings

  @event "blog:blog_post:after_publish"
  @stop [:mishka_cms, :automation_memory, :run, :stop]

  setup do
    ctx = automation_site(%{})
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
    ctx
  end

  defp workflow!(ctx, memory) do
    draft = %{
      "meta" => %{"name" => "Said"},
      "triggers" => [%{"type" => "event", "settings" => %{"event" => @event}}],
      "groups" => [%{"key" => "g", "name" => "G"}],
      "steps" => [
        %{
          "id" => "said",
          "group" => "g",
          "name" => "Said",
          "type" => "flow.log",
          "settings" => %{"message" => "{{input.title}}"}
        }
      ],
      "limits" => %{"run_mode" => "memory", "memory" => memory}
    }

    %{project_id: ctx.project.id, draft: draft}
    |> create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp rows(ctx, resource), do: Ash.read!(resource, tenant: ctx.site.id, authorize?: false)

  test "an event starts a memory run and writes nothing", ctx do
    workflow = workflow!(ctx, %{})

    durable =
      live_workflow(%{"type" => "event", "settings" => %{"event" => @event}},
        site: ctx.site,
        admin: ctx.admin
      )

    ref = watch_telemetry([@stop])
    workflow_id = workflow.id

    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, title: "Hallo"}
    assert Events.heard(@event, post, %{site_id: ctx.site.id}) == 2

    assert_receive {@stop, ^ref, _measurements, %{workflow_id: ^workflow_id, outcome: :ok}}
    assert Memory.Stats.counts(workflow.id).ok == 1
    assert rows(ctx, Signal) == []

    Oban.drain_queue(queue: :automation)
    assert [%{workflow_id: durable_id}] = rows(ctx, Run)
    assert durable_id == durable.workflow.id
  end

  test "a workflow that spills runs durable when its site's limit is full", ctx do
    workflow = workflow!(ctx, %{"on_full" => "spill"})
    limits = MishkaAutomation.Settings.Defaults.memory(ctx.site.id)
    held = {Ecto.UUID.generate(), nil}
    for _place <- 1..limits.at_once, do: :ok = Admission.take(ctx.site.id, held, limits)

    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, title: "Spilled"}
    assert Events.heard(@event, post, %{site_id: ctx.site.id}) == 1
    for _place <- 1..limits.at_once, do: Admission.untake(ctx.site.id, elem(held, 0))

    Oban.drain_queue(queue: :automation)

    assert [%{workflow_id: workflow_id, mode: :durable, input: %{"title" => "Spilled"}}] =
             rows(ctx, Run)

    assert workflow_id == workflow.id
  end
end
