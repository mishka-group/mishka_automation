# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.LoopGuardTest do
  @moduledoc """
  A workflow that changes what it listens on does not start itself again, and a chain of
  workflows that start each other stops at the site's depth (#147): a run's write carries its
  origin through the core's event `meta`, the same workflow is skipped with a stored sentence,
  another one starts one level deeper until `runs.event_depth`, events and signals count one
  chain, a person's own edit still starts the workflow, `own_changes: "start"` lets it start
  itself up to the depth, a refused hop is said once and the tap reads nothing for it, and the
  Audit warns before the loop exists.
  """

  # The taps, the compiled events, the settings cache and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Signal
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Test.Hooks.TouchPageSteps
  alias MishkaAutomation.Test.TouchPage
  alias MishkaAutomation.Triggers.{DeepStops, Taps}
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaCmsCore.Settings

  @saved "cms_core:page:after_save"

  setup_all do
    MishkaInstaller.Event.Discovery.refresh()
  end

  setup do
    :ok = plug_in(:step_types, TouchPageSteps)
    TouchPage.reset()

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(name: "Loops", actor: admin, tenant: site.id)

    on_exit(fn ->
      Taps.put(site.id, %{})
      :sys.get_state(Taps)
    end)

    %{site: site, admin: admin, project: project, heard: watch_telemetry([Taps.heard_event()])}
  end

  defp workflow(ctx, name, trigger, steps) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [trigger],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => numbered(steps)
    }

    workflow =
      published_workflow!(
        name: name,
        project_id: ctx.project.id,
        draft: draft,
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    :sys.get_state(Taps)
    workflow
  end

  defp numbered(steps) do
    steps
    |> Enum.with_index(1)
    |> Enum.map(fn {step, n} ->
      Map.merge(%{"id" => "s#{n}", "group" => "g", "name" => "Step #{n}"}, step)
    end)
  end

  defp on_page(only_when \\ nil, own_changes \\ nil) do
    settings =
      %{"event" => @saved, "only_when" => only_when, "own_changes" => own_changes}
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    %{"type" => "event", "settings" => settings}
  end

  defp touch, do: %{"type" => "test.touch_page"}

  # Every page save is heard once by the tap: the person's own and each step's. Each heard event
  # that queued triggers runs them, which may save the page again, until none is left.
  defp settle(ctx, heard \\ 0, outcomes \\ []) do
    if heard == 1 + TouchPage.calls() do
      Enum.reverse(outcomes)
    else
      site_id = ctx.site.id
      ref = ctx.heard

      assert_receive {_event, ^ref, _measurements, %{site_id: ^site_id, outcome: outcome}}
      if outcome == :queued, do: drain()
      settle(ctx, heard + 1, [outcome | outcomes])
    end
  end

  defp person_saves(ctx, title \\ "a"), do: create_page!(site_id: ctx.site.id, title: title)

  defp runs(ctx, workflow) do
    ctx
    |> all_runs()
    |> Enum.filter(&(&1.workflow_id == workflow.id))
  end

  defp all_runs(ctx), do: MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

  defp signals(ctx, workflow) do
    Signal
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  describe "the same workflow" do
    test "runs once: its own change is stored as skipped with the sentence", ctx do
      flow = workflow(ctx, "Last checked", on_page(), [touch()])
      stopped = watch_telemetry([Origin.stopped_event()])

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          person_saves(ctx)
          assert settle(ctx) == [:queued, :queued]
        end)

      assert [%{state: :succeeded}] = runs(ctx, flow)

      assert [%{outcome: :started}, %{outcome: :skipped, note: note}] = signals(ctx, flow)
      assert note == "This workflow's own change did not start it again."

      flow_id = flow.id
      assert_received {_event, ^stopped, %{}, %{reason: :same_workflow, workflow_id: ^flow_id}}
      refute_received {_event, ^stopped, _measurements, _metadata}
      assert log =~ "did not start workflow #{flow_id}: it was caused by its own run"
    end

    test "an \"any way\" trigger runs once too: its own change through another action is skipped",
         ctx do
      trigger = %{"type" => "event", "settings" => %{"event" => "cms_core:page:any_update"}}
      flow = workflow(ctx, "Any change", trigger, [touch()])

      [site_id: ctx.site.id, title: "a"]
      |> create_page!()
      |> Ash.Changeset.for_update(:update, %{title: "b"}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      assert settle(ctx) == [:queued, :queued]
      assert [%{state: :succeeded}] = runs(ctx, flow)
      assert [%{outcome: :started}, %{outcome: :skipped}] = signals(ctx, flow)
    end

    test "a person's own edits still start it, also while its earlier run waits", ctx do
      flow = workflow(ctx, "Last checked", on_page(), [touch()])
      page = person_saves(ctx)

      page
      |> Ash.Changeset.for_update(:master_update, %{title: "b"}, authorize?: false)
      |> Ash.update!()

      site_id = ctx.site.id
      ref = ctx.heard

      for _person <- 1..2,
          do: assert_receive({_event, ^ref, _, %{site_id: ^site_id, outcome: :queued}})

      drain()

      for _run <- 1..2,
          do: assert_receive({_event, ^ref, _, %{site_id: ^site_id, outcome: :queued}})

      drain()

      assert length(runs(ctx, flow)) == 2
      outcomes = ctx |> signals(flow) |> Enum.map(& &1.outcome) |> Enum.frequencies()
      assert outcomes == %{started: 2, skipped: 2}
    end

    test "with own_changes \"start\" starts itself up to the depth and no further", ctx do
      flow = workflow(ctx, "Again", on_page(nil, "start"), [touch()])

      person_saves(ctx)

      assert settle(ctx) == [:queued, :queued, :queued, :queued, :too_deep]
      depths = ctx |> runs(flow) |> Enum.map(& &1.signal_depth) |> Enum.sort()
      assert depths == [0, 1, 2, 3]
    end
  end

  describe "a chain of workflows" do
    setup ctx do
      flows =
        for {name, from} <- [{"A", "a"}, {"B", "b"}, {"C", "c"}],
            do: workflow(ctx, name, on_page(~s(title is "#{from}")), [touch()])

      Map.put(ctx, :flows, flows)
    end

    test "A, B and C start each other until the site's default depth, then stop", ctx do
      stopped = watch_telemetry([Origin.stopped_event()])
      person_saves(ctx)

      assert settle(ctx) == [:queued, :queued, :queued, :queued, :too_deep]
      assert ctx |> all_runs() |> Enum.map(& &1.signal_depth) |> Enum.sort() == [0, 1, 2, 3]

      assert_received {_event, ^stopped, %{}, %{reason: :too_deep, depth: 4, limit: 3}}
      refute_received {_event, ^stopped, _measurements, _metadata}
    end

    test "with the limit set to 5 the chain goes two hops further", ctx do
      Settings.put(Defaults.setting_keys().event_depth, 5, site_id: ctx.site.id)

      on_exit(fn ->
        Settings.put(Defaults.setting_keys().event_depth, nil, site_id: ctx.site.id)
      end)

      person_saves(ctx)

      assert settle(ctx) == List.duplicate(:queued, 6) ++ [:too_deep]
      assert length(all_runs(ctx)) == 6
    end
  end

  test "a signal hop and an event hop count one chain", ctx do
    signal = %{
      "type" => "signal",
      "settings" => %{"name" => "b.go", "data" => %{"id" => "{{input.id}}"}}
    }

    a = workflow(ctx, "A", on_page(), [signal])
    b = workflow(ctx, "B", %{"type" => "signal", "settings" => %{"name" => "b.go"}}, [touch()])

    person_saves(ctx)

    assert settle(ctx) == [:queued, :queued, :too_deep]
    assert ctx |> runs(a) |> Enum.map(& &1.signal_depth) |> Enum.sort() == [0, 2]
    assert ctx |> runs(b) |> Enum.map(& &1.signal_depth) |> Enum.sort() == [1, 3]
  end

  test "a hop past the depth is refused in the tap with no query", ctx do
    workflow(ctx, "Last checked", on_page(), [touch()])
    stopped = watch_telemetry([Origin.stopped_event()])
    origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 3}
    site_id = ctx.site.id

    {{:reply, data}, queries} =
      queries(fn ->
        Taps.heard(@saved, %{"title" => "a"}, %{site_id: site_id, origin: origin})
      end)

    assert data == %{"title" => "a"}
    assert queries == []

    assert_received {_event, ^stopped, %{},
                     %{reason: :too_deep, depth: 4, limit: 3, workflow_id: nil, site_id: ^site_id}}

    ref = ctx.heard
    assert_received {_event, ^ref, %{queued: 0}, %{outcome: :too_deep}}
  end

  test "a hop refused for its depth is counted on its triggers in a batch, per day", ctx do
    flow = workflow(ctx, "Counted", on_page(), [touch()])
    other = workflow(ctx, "Elsewhere", %{"type" => "manual"}, [touch()])
    origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 3}
    meta = %{site_id: ctx.site.id, origin: origin}

    [trigger] = triggers(ctx, flow)
    yesterday = Date.add(Date.utc_today(), -1)

    trigger
    |> Ash.Changeset.for_update(:deep_stopped, %{count: 5, at: DateTime.utc_now(), on: yesterday},
      authorize?: false
    )
    |> Ash.update!()

    {_replies, queries} =
      queries(fn ->
        for _twice <- 1..2, do: Taps.heard(@saved, %{"title" => "a"}, meta)
      end)

    assert queries == []
    assert [%{deep_stops: 5}] = triggers(ctx, flow)

    :ok = DeepStops.flush()

    assert [%{deep_stops: 2, deep_stopped_on: today, deep_stopped_at: %DateTime{}}] =
             triggers(ctx, flow)

    assert today == Date.utc_today()
    assert [%{deep_stops: 0}] = triggers(ctx, other)

    Taps.heard(@saved, %{"title" => "a"}, meta)
    :ok = DeepStops.flush()
    assert [%{deep_stops: 3}] = triggers(ctx, flow)

    :ok = DeepStops.flush()
    assert [%{deep_stops: 3}] = triggers(ctx, flow)
  end

  defp triggers(ctx, workflow) do
    id = workflow.id

    MishkaAutomation.Trigger
    |> Ash.Query.filter(workflow_id == ^id)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  describe "Origin" do
    test "opts/2 puts the context's origin in the shared Ash context and keeps the rest" do
      origin = %{workflow_id: "w", run_id: "r", depth: 1}

      assert Origin.opts(%{origin: origin}, actor: :me, context: %{shared: %{x: 1}, y: 2}) == [
               actor: :me,
               context: %{shared: %{x: 1, automation_origin: origin}, y: 2}
             ]

      assert Origin.opts(%{}, actor: :me) == [actor: :me]
      assert Origin.from(%{"workflow_id" => "w", "run_id" => "r", "depth" => 1}) == origin
      assert Origin.from(%{"workflow_id" => "w"}) == nil
    end
  end

  describe "the Audit's trigger_loop" do
    defp loops(trigger, steps) do
      draft = %{
        "meta" => %{"name" => "Loop"},
        "triggers" => [trigger],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => numbered(steps)
      }

      {:ok, definition} = Draft.definition(draft)
      for %{rule: "trigger_loop"} = warning <- Definition.warnings(definition), do: warning
    end

    test "warns on a step that writes what the trigger listens on" do
      assert [%{trigger: 1, message: message}] = loops(on_page(), [touch()])
      assert message =~ "its own change will not start this workflow again"
    end

    test "is quiet for a step that writes another resource, or a start that chose to start again" do
      assert loops(on_page(), [%{"type" => "delay", "settings" => %{"seconds" => 60}}]) == []

      assert loops(
               %{"type" => "event", "settings" => %{"event" => "cms_core:media:after_create"}},
               [touch()]
             ) == []

      assert loops(on_page(nil, "start"), [touch()]) == []
    end

    test "is quiet for a tool that only changes a record beside a start on a new one" do
      MishkaAutomation.Test.BlogDesk.install!()

      approve = %{
        "type" => "cms.tool_call",
        "settings" => %{"tool" => "blog:comment:approve", "args" => %{"id" => "{{input.id}}"}}
      }

      on = &%{"type" => "event", "settings" => %{"event" => "blog:comment:" <> &1}}

      assert ToolCall.writes_for(%{tool: "blog:comment:approve"}) == ["blog:comment:update"]
      assert loops(on.("any_create"), [approve]) == []
      assert [_warning] = loops(on.("any_update"), [approve])
      assert [_warning] = loops(on.("after_create"), [approve])
    end

    test "warns on a signal step that sends what the workflow's own start listens on" do
      start = %{"type" => "signal", "settings" => %{"name" => "again"}}
      send = %{"type" => "signal", "settings" => %{"name" => "again"}}

      assert [%{message: message}] = loops(start, [send])
      assert message =~ "until the site's limit of signals in a row"
    end

    test "is quiet for such a signal behind a person's yes, not behind one that silence gives" do
      start = %{"type" => "signal", "settings" => %{"name" => "again"}}
      send = %{"type" => "signal", "settings" => %{"name" => "again"}}

      ask = fn more ->
        %{
          "type" => "approval",
          "settings" =>
            Map.merge(%{"prompt" => "Again?", "answered_by" => ["role:publisher"]}, more)
        }
      end

      assert loops(start, [ask.(%{}), send]) == []

      assert [_warning] =
               loops(start, [ask.(%{"timeout_hours" => 1, "on_timeout" => "approve"}), send])

      assert [_warning] = loops(start, [send, ask.(%{})])
    end
  end
end
