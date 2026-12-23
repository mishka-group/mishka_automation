# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.EventsTest do
  @moduledoc """
  A CMS event of a memory workflow (#142): it starts a memory run with the event's data, queues
  no job and stores no signal or run, while a durable workflow listening on the same event still
  gets its job. An event a run of the same workflow made does not start it again. A workflow whose
  limits are full and that says `on_full: "spill"` runs durable instead.
  """
  # The sites list is one global setting; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory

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

  test "on a warm node an event starts its memory run with no read, until a trigger changes",
       ctx do
    workflow = workflow!(ctx, %{})
    ref = watch_telemetry([@stop])
    workflow_id = workflow.id
    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, title: "Warm"}

    assert Events.heard(@event, post, %{site_id: ctx.site.id}) == 1
    assert_receive {@stop, ^ref, _measurements, %{workflow_id: ^workflow_id, outcome: :ok}}

    {1, queries} =
      queries_anywhere(fn ->
        Events.heard(@event, %{post | id: Ash.UUID.generate()}, %{site_id: ctx.site.id})
      end)

    assert_receive {@stop, ^ref, _measurements, %{workflow_id: ^workflow_id, outcome: :ok}}
    assert queries == []

    [trigger] = Ash.read!(MishkaAutomation.Trigger, tenant: ctx.site.id, authorize?: false)
    MishkaAutomation.switch_trigger!(trigger, false, opts(ctx))
    assert Events.heard(@event, %{post | id: Ash.UUID.generate()}, %{site_id: ctx.site.id}) == 0
  end

  test "an event a run of the same workflow made does not start it again", ctx do
    workflow = workflow!(ctx, %{})
    ref = watch_telemetry([@stop, [:mishka_cms, :automation_trigger, :loop_stopped]])
    workflow_id = workflow.id
    own = %{workflow_id: workflow.id, run_id: Ash.UUID.generate(), depth: 0}
    other = %{own | workflow_id: Ash.UUID.generate()}
    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, title: "Again"}

    Events.heard(@event, post, %{site_id: ctx.site.id, origin: own})

    assert_receive {[_, _, :loop_stopped], ^ref, _,
                    %{workflow_id: ^workflow_id, reason: :same_workflow, depth: 1}}

    refute_received {@stop, ^ref, _measurements, _metadata}

    Events.heard(@event, post, %{site_id: ctx.site.id, origin: other})
    assert_receive {@stop, ^ref, _measurements, %{workflow_id: ^workflow_id, outcome: :ok}}
    assert Memory.Stats.counts(workflow.id).ok == 1
  end

  test "a workflow that spills runs durable when its site's limit is full", ctx do
    workflow = workflow!(ctx, %{"on_full" => "spill"})
    limits = MishkaAutomation.Settings.Defaults.memory(ctx.site.id)
    held = {Ecto.UUID.generate(), nil}
    for _place <- 1..limits.at_once, do: {:ok, []} = Admission.take(ctx.site.id, held, limits)

    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, title: "Spilled"}
    assert Events.heard(@event, post, %{site_id: ctx.site.id}) == 1
    for _place <- 1..limits.at_once, do: Admission.untake(ctx.site.id, elem(held, 0))

    Oban.drain_queue(queue: :automation)

    assert [%{workflow_id: workflow_id, mode: :durable, input: %{"title" => "Spilled"}}] =
             rows(ctx, Run)

    assert workflow_id == workflow.id
  end
end
