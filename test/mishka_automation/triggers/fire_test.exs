# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.FireTest do
  @moduledoc """
  Triggers fire on their own (#15): a schedule's time starts a run (and follows its missed-time
  rule), a CMS event and a named signal start one in the record's site only, every incoming event
  is one stored signal with its outcome, a repeated id starts nothing, and nothing starts while
  the trigger, the site's Automation or the workflow is off. Every start goes through
  `MishkaAutomation.start_run` and says what started it. Fires at the same instant are each their
  own run, up to the workflow's `max_parallel_runs`; over it the run is held and starts, oldest
  first, when a run ends.
  """

  # The settings cache, the compiled events and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Run, Signal, Trigger}

  alias MishkaAutomation.Resources.Actions.{Fire, ReleaseHeld}
  alias MishkaAutomation.Resources.Changes.StoreSignal
  alias MishkaAutomation.Settings.{Defaults, Switch}
  alias MishkaAutomation.Test.Engine
  alias MishkaAutomation.Triggers.{Events, Taps}
  alias MishkaCmsCore.Settings

  @engine %{private: %{ash_oban?: true}}

  setup do
    ctx = live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "* * * * *"}})

    [row] =
      MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    Map.put(ctx, :row, row)
  end

  defp fire(row, given),
    do: MishkaAutomation.fire_trigger(row, given, tenant: row.site_id, context: @engine)

  defp runs(ctx), do: MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

  defp send_test(trigger, actor, tenant) do
    with {:ok, %Trigger{} = sent} <-
           MishkaAutomation.send_trigger_test(trigger, actor: actor, tenant: tenant) do
      {:ok, sent.__metadata__.signal}
    end
  end

  defp member(ctx, role) do
    person =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: person.id, role: role},
      opts(ctx)
    )

    person
  end

  defp signals(ctx),
    do:
      Signal
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp due(row, seconds_ago) do
    row
    |> Ash.Changeset.for_update(
      :fired,
      %{next_at: DateTime.add(DateTime.utc_now(), -seconds_ago, :second)},
      context: @engine
    )
    |> Ash.update!()
  end

  defp cancel_all(ctx) do
    for run <- runs(ctx),
        run.state in [:queued, :running, :waiting],
        do: MishkaAutomation.cancel_run!(run, actor: ctx.admin, tenant: ctx.site.id)
  end

  defp tick, do: AshOban.Test.schedule_and_run_triggers({Trigger, :tick})

  test "a schedule whose time came starts one run, says so, and moves on", ctx do
    ref = watch_telemetry([Fire.fired_event()])
    due(ctx.row, 5)

    # The next time is the minute after the tick, which a clock read after it may have passed.
    ticked_at = DateTime.utc_now()
    tick()

    assert [run] = runs(ctx)
    assert run.started_by_kind == :schedule
    assert run.started_by_label == "Every minute"
    assert run.started_by_id == ctx.admin.id, "it runs as the workflow's owner"

    assert [%Signal{outcome: :started, source: "schedule", run_id: run_id}] = signals(ctx)
    assert run_id == run.id
    assert_received {[:mishka_cms, :automation_trigger, :fired], ^ref, _, %{outcome: :started}}

    row = Ash.get!(Trigger, ctx.row.id, tenant: ctx.site.id, authorize?: false)
    assert row.last_fired_at
    assert DateTime.compare(row.next_at, ticked_at) == :gt

    # Its next minute may begin while this runs, so it is moved a minute on.
    due(row, -60)
    tick()
    assert length(signals(ctx)) == 1, "nothing is due until its next time"
  end

  test "a schedule's run says the time it covers from: its last run, else a day back", ctx do
    due(ctx.row, 5)
    tick()

    [first] = runs(ctx)
    {:ok, due_at, 0} = DateTime.from_iso8601(first.input["scheduled_for"])
    assert first.input["since"] == due_at |> DateTime.add(-1, :day) |> DateTime.to_iso8601()

    row = Ash.get!(Trigger, ctx.row.id, tenant: ctx.site.id, authorize?: false)
    cancel_all(ctx)
    due(row, 5)
    tick()

    [second] = Enum.reject(runs(ctx), &(&1.id == first.id))
    assert second.input["since"] == DateTime.to_iso8601(row.last_fired_at)
  end

  test "a missed time runs once, is skipped, or runs each, as the trigger says", ctx do
    due(ctx.row, 600)
    ticked_at = DateTime.utc_now()
    tick()
    assert [_once] = runs(ctx)
    row = Ash.get!(Trigger, ctx.row.id, tenant: ctx.site.id, authorize?: false)
    assert DateTime.compare(row.next_at, ticked_at) == :gt

    {:ok, skip} =
      MishkaAutomation.add_trigger(
        %{
          workflow_id: ctx.workflow.id,
          type: "schedule",
          settings: %{"cron" => "* * * * *", "missed" => "skip"}
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    MishkaAutomation.switch_trigger!(ctx.row, false, actor: ctx.admin, tenant: ctx.site.id)
    due(skip, 600)
    tick()
    assert [_still_one] = runs(ctx)

    {:ok, each} =
      MishkaAutomation.edit_trigger(
        skip,
        %{settings: %{"cron" => "* * * * *", "missed" => "each"}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    cancel_all(ctx)
    due(each, 600)
    tick()
    each = Ash.get!(Trigger, each.id, tenant: ctx.site.id, authorize?: false)
    assert length(runs(ctx)) == 2

    assert DateTime.compare(each.next_at, DateTime.utc_now()) == :lt,
           "the next missed time is caught up next"
  end

  test "a paused workflow starts nothing and fills no log", ctx do
    MishkaAutomation.pause_workflow!(ctx.workflow, actor: ctx.admin, tenant: ctx.site.id)
    due(ctx.row, 5)
    tick()

    assert runs(ctx) == []
    assert signals(ctx) == []
  end

  test "nothing starts while the site's Automation or the trigger is off; a repeat is dropped",
       ctx do
    Settings.put(Switch.keys().on, false, site_id: ctx.site.id)
    {:ok, off} = fire(ctx.row, %{event_id: "a"})
    assert off.outcome == :skipped and off.note =~ "switched off"

    Settings.put(Switch.keys().on, true, site_id: ctx.site.id)
    assert {:ok, %{outcome: :started}} = fire(ctx.row, %{event_id: "a"})

    cancel_all(ctx)
    assert {:ok, %{outcome: :repeated}} = fire(ctx.row, %{event_id: "a"})
    assert {:ok, %{outcome: :started}} = fire(ctx.row, %{event_id: "b"})
    assert {:ok, %{outcome: :started}} = fire(ctx.row, %{event_id: "c"})

    switched =
      MishkaAutomation.switch_trigger!(ctx.row, false, actor: ctx.admin, tenant: ctx.site.id)

    assert {:ok, %{outcome: :skipped, note: "The trigger is off."}} =
             fire(switched, %{event_id: "d"})

    assert length(runs(ctx)) == 3
  end

  test "a trigger with no dedupe starts a run per fire, but one that comes once only once", ctx do
    row = Ash.Seed.update!(ctx.row, %{dedupe: false})

    assert {:ok, %{outcome: :started}} = fire(row, %{event_id: "a"})
    cancel_all(ctx)
    assert {:ok, %{outcome: :started}} = fire(row, %{event_id: "a"})
    cancel_all(ctx)
    assert {:ok, %{outcome: :repeated}} = fire(row, %{event_id: "a", once: true})
    assert {:ok, %{outcome: :started}} = fire(row, %{event_id: "b", once: true})
    assert length(runs(ctx)) == 3
  end

  describe "fires at the same instant" do
    defp at_once(row, ids) do
      ids
      |> Enum.map(fn event_id -> Task.async(fn -> fire(row, %{event_id: event_id}) end) end)
      |> Task.await_many()
      |> Enum.map(fn {:ok, signal} -> signal end)
    end

    defp parallel(ctx, count) do
      MishkaAutomation.update_workflow_settings!(ctx.workflow, %{max_parallel_runs: count},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
    end

    defp states(ctx), do: ctx |> runs() |> Enum.map(& &1.state) |> Enum.frequencies()

    # The engine has taken the run's job and runs its first step.
    defp running(run) do
      run
      |> Ash.Changeset.for_update(:progress, %{}, context: @engine)
      |> Ash.Changeset.force_change_attribute(:state, :running)
      |> Ash.update!()
    end

    test "each is its own run, up to the workflow's parallel runs", ctx do
      fired = at_once(ctx.row, ~w(x y z))

      assert Enum.map(fired, & &1.outcome) == [:started, :started, :started]
      assert fired |> MapSet.new(& &1.run_id) |> MapSet.size() == 3
      assert states(ctx) == %{queued: 3}
    end

    test "over the limit a run is held, and starts oldest first as runs end", ctx do
      parallel(ctx, 1)
      ref = watch_telemetry([Fire.held_event(), ReleaseHeld.released_event()])

      fired = at_once(ctx.row, ~w(x y z))

      assert fired |> Enum.map(& &1.outcome) |> Enum.sort() == [:queued, :queued, :started]
      assert states(ctx) == %{queued: 1, held: 2}
      assert_received {[:mishka_cms, :automation_run, :held], ^ref, _, _}

      [first_held, second_held] =
        fired |> Enum.filter(&(&1.outcome == :queued)) |> Enum.map(& &1.run_id) |> Enum.sort()

      [going] = Enum.filter(runs(ctx), &(&1.state == :queued))
      MishkaAutomation.cancel_run!(going, actor: ctx.admin, tenant: ctx.site.id)
      Engine.drain()

      assert_received {[:mishka_cms, :automation_run, :released], ^ref, %{waited_ms: _},
                       %{run_id: ^first_held}}

      assert %{held: 1, cancelled: 1, waiting: 1} = states(ctx)
      assert Enum.find(runs(ctx), &(&1.id == second_held)).state == :held
    end

    test "a held run takes the level its workflow has when it is let go, higher or lower", ctx do
      parallel(ctx, 1)
      at_level!(ctx.workflow, 2)

      for level <- [3, 1] do
        by_hand = fn ->
          MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
        end

        {first, held} = {by_hand.(), by_hand.()}
        assert {held.state, held.level_at_start} == {:held, first.level_at_start}

        at_level!(ctx.workflow, level)
        MishkaAutomation.cancel_run!(first, opts(ctx))
        Engine.drain()

        assert %{level_at_start: ^level} =
                 let_go = MishkaAutomation.get_run!(held.id, opts(ctx))

        refute let_go.state == :held
        MishkaAutomation.cancel_run!(let_go, opts(ctx))
      end
    end

    test "a fire waits behind older held runs even when a slot is free", ctx do
      parallel(ctx, 1)
      assert [%{outcome: :started}] = at_once(ctx.row, ~w(a))
      assert [%{outcome: :queued}] = at_once(ctx.row, ~w(b))

      [going] = Enum.filter(runs(ctx), &(&1.state == :queued))
      MishkaAutomation.cancel_run!(going, actor: ctx.admin, tenant: ctx.site.id)

      assert [%{outcome: :queued}] = at_once(ctx.row, ~w(c))
      assert %{held: 2, cancelled: 1} = states(ctx)
    end

    test "two triggers hearing the same event both start", ctx do
      {:ok, other} =
        MishkaAutomation.add_trigger(
          %{
            workflow_id: ctx.workflow.id,
            type: "schedule",
            settings: %{"cron" => "* * * * *"}
          },
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      [one, two] =
        [ctx.row, other]
        |> Enum.map(fn row -> Task.async(fn -> fire(row, %{event_id: "same"}) end) end)
        |> Task.await_many()

      assert {:ok, %{outcome: :started}} = one
      assert {:ok, %{outcome: :started}} = two
    end

    test "a sandbox run takes no slot", ctx do
      parallel(ctx, 1)

      {:ok, _sandbox} =
        MishkaAutomation.start_run(%{workflow_id: ctx.workflow.id, sandbox: true},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert [%{outcome: :started}] = at_once(ctx.row, ~w(a))
    end

    test "a run by hand over the limit waits its turn too, and starts as a run ends", ctx do
      parallel(ctx, 1)
      ref = watch_telemetry([Fire.held_event(), ReleaseHeld.released_event()])
      by_hand = fn -> MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx)) end

      first = by_hand.()
      second = by_hand.()

      assert first.state == :queued
      assert second.state == :held
      assert_received {[:mishka_cms, :automation_run, :held], ^ref, _, %{trigger_id: nil}}
      assert [%{outcome: :queued}] = at_once(ctx.row, ~w(a))

      MishkaAutomation.cancel_run!(first, opts(ctx))
      Engine.drain()

      second_id = second.id
      assert_received {[:mishka_cms, :automation_run, :released], ^ref, _, %{run_id: ^second_id}}
      assert %{held: 1, cancelled: 1} = Map.take(states(ctx), [:held, :cancelled])
    end

    test "over the site's runs at once a run of another workflow is held for the site, and starts in turn",
         ctx do
      Settings.put(Defaults.setting_keys().at_once, 1, site_id: ctx.site.id)
      ref = watch_telemetry([Fire.held_event(), ReleaseHeld.released_event()])

      other =
        live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin).workflow

      first = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
      second = MishkaAutomation.start_run!(%{workflow_id: other.id}, opts(ctx))
      [fired] = at_once(ctx.row, ~w(a))

      assert first.state == :queued
      assert {second.state, second.held_for} == {:held, :site}
      assert fired.outcome == :queued and unmarked(fired.note) =~ "at most 1 at once"
      second_id = second.id
      assert_received {[:mishka_cms, :automation_run, :held], ^ref, _, %{held_for: :site}}

      assert unmarked(
               MishkaAutomationWeb.Run.Words.progress(%{shown_state: :held, held_for: :site})
             ) =~
               "the site runs its most"

      assert unmarked(MishkaAutomationWeb.Run.Parts.held_text(second)) =~ "at most 1 at once"

      MishkaAutomation.cancel_run!(first, opts(ctx))
      Engine.drain()

      assert_received {[:mishka_cms, :automation_run, :released], ^ref, _,
                       %{run_id: ^second_id, held_for: :site}}

      released = MishkaAutomation.get_run!(second.id, opts(ctx))
      assert released.held_for == nil
      assert Enum.find(runs(ctx), &(&1.id == fired.run_id)).state == :waiting
    end

    test "while Automation is off a held run does not begin when a place is free, and begins once it is on",
         ctx do
      Settings.put(Defaults.setting_keys().at_once, 1, site_id: ctx.site.id)
      ref = watch_telemetry([ReleaseHeld.released_event()])
      first = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
      second = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
      assert {first.state, second.state} == {:queued, :held}
      second_id = second.id

      {:ok, _why} = Switch.off(ctx.admin, ctx.site.id, "We move tonight")
      MishkaAutomation.cancel_run!(first, opts(ctx))
      Engine.drain()
      assert :ok = ReleaseHeld.release(ctx.site.id, net?: true)

      assert MishkaAutomation.get_run!(second.id, opts(ctx)).state == :held
      refute_received {[:mishka_cms, :automation_run, :released], ^ref, _, _}

      :ok = Switch.on(ctx.admin, ctx.site.id)
      assert :ok = ReleaseHeld.release(ctx.site.id, net?: true)

      assert_received {[:mishka_cms, :automation_run, :released], ^ref, _, %{run_id: ^second_id}}
    end

    test "a run started while another runs is held for the site at once, and starts when that one ends",
         ctx do
      Settings.put(Defaults.setting_keys().at_once, 1, site_id: ctx.site.id)
      ref = watch_telemetry([Fire.held_event(), ReleaseHeld.released_event()])

      other =
        live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin).workflow

      first =
        %{workflow_id: ctx.workflow.id}
        |> MishkaAutomation.start_run!(opts(ctx))
        |> running()

      second = MishkaAutomation.start_run!(%{workflow_id: other.id}, opts(ctx))

      assert first.state == :running
      assert {second.state, second.held_for} == {:held, :site}
      assert unmarked(Fire.held_note(second)) =~ "at most 1 at once"
      second_id = second.id
      assert_received {[:mishka_cms, :automation_run, :held], ^ref, _, %{run_id: ^second_id}}

      MishkaAutomation.cancel_run!(first, opts(ctx))
      Engine.drain()

      assert_received {[:mishka_cms, :automation_run, :released], ^ref, _,
                       %{run_id: ^second_id, held_for: :site}}

      refute MishkaAutomation.get_run!(second.id, opts(ctx)).state == :held
    end

    test "two runs started together beside a running one count it: one starts, one is held",
         ctx do
      Settings.put(Defaults.setting_keys().at_once, 2, site_id: ctx.site.id)

      others =
        for _two <- 1..2,
            do: live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin).workflow

      %{workflow_id: ctx.workflow.id}
      |> MishkaAutomation.start_run!(opts(ctx))
      |> running()

      started =
        others
        |> Enum.map(fn workflow ->
          Task.async(fn ->
            MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
          end)
        end)
        |> Task.await_many()

      assert started |> Enum.map(&{&1.state, &1.held_for}) |> Enum.sort() ==
               [{:held, :site}, {:queued, nil}]
    end

    test "a run that starts to wait frees its place on the site, not in its workflow", ctx do
      Settings.put(Defaults.setting_keys().at_once, 1, site_id: ctx.site.id)
      parallel(ctx, 1)
      ref = watch_telemetry([ReleaseHeld.released_event()])

      other =
        live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin).workflow

      first = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
      second = MishkaAutomation.start_run!(%{workflow_id: other.id}, opts(ctx))
      third = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
      assert {second.held_for, third.held_for} == {:site, :workflow}

      Engine.drain()

      second_id = second.id
      assert_received {[:mishka_cms, :automation_run, :released], ^ref, _, %{run_id: ^second_id}}
      assert MishkaAutomation.get_run!(first.id, opts(ctx)).state == :waiting
      assert MishkaAutomation.get_run!(second.id, opts(ctx)).state == :waiting
      assert MishkaAutomation.get_run!(third.id, opts(ctx)).state == :held
    end

    test "a higher runs at once lets the held runs start", ctx do
      Settings.put(Defaults.setting_keys().at_once, 1, site_id: ctx.site.id)

      assert [%{outcome: :started}, %{outcome: :queued}] =
               Enum.map(~w(a b), &hd(at_once(ctx.row, [&1])))

      Settings.put(Defaults.setting_keys().at_once, 5, site_id: ctx.site.id)
      AshOban.schedule(Run, :release_all_held)
      Engine.drain()

      refute Enum.any?(runs(ctx), &(&1.state == :held))
    end

    test "held runs of an archived workflow are cancelled", ctx do
      parallel(ctx, 1)
      at_once(ctx.row, ~w(a))
      at_once(ctx.row, ~w(b))

      MishkaAutomation.archive_workflow!(ctx.workflow, actor: ctx.admin, tenant: ctx.site.id)
      AshOban.schedule(Run, :release_all_held)
      Engine.drain()
      assert Enum.any?(runs(ctx), &(&1.state == :held)), "an Undo still finds it"

      MishkaAutomation.Test.Later.minute_later(ctx.workflow)
      refute Enum.any?(runs(ctx), &(&1.state == :held))
      assert [held | _] = Enum.filter(runs(ctx), &(&1.state == :cancelled))
      assert held.error =~ "was archived"
    end
  end

  test "a CMS event starts a run in the record's site only, when its condition holds", ctx do
    other =
      live_workflow(%{
        "type" => "event",
        "settings" => %{"event" => "blog:blog_post:after_publish"}
      })

    {:ok, _english} =
      MishkaAutomation.add_trigger(
        %{
          workflow_id: ctx.workflow.id,
          type: "event",
          settings: %{
            "event" => "blog:blog_post:after_publish",
            "only_when" => ~s(language is "en")
          }
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    post = %{id: Ash.UUID.generate(), site_id: ctx.site.id, language: "de", title: "Hallo"}
    assert Events.heard("blog:blog_post:after_publish", post, %{site_id: ctx.site.id}) == 0

    post = %{post | language: "en"}
    assert Events.heard("blog:blog_post:after_publish", post, %{site_id: ctx.site.id}) == 1
    Oban.drain_queue(queue: :automation)

    assert [run] = runs(ctx)
    assert run.started_by_kind == :event
    assert run.input["title"] == "Hallo"
    assert MishkaAutomation.list_runs!(actor: other.admin, tenant: other.site.id) == []
  end

  test "a CMS event no trigger takes is told, not stored as a signal", ctx do
    ref = watch_telemetry([Fire.unmatched_event()])
    site_id = ctx.site.id
    post = %{id: Ash.UUID.generate(), site_id: site_id, language: "de", title: "Hallo"}

    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log([level: :debug], fn ->
        assert Events.heard("blog:blog_post:after_publish", post, %{site_id: site_id}) == 0
      end)

    Logger.configure(level: level)

    assert_received {[:mishka_cms, :automation_trigger, :unmatched], ^ref, %{listening: 0},
                     %{site_id: ^site_id, kind: "event", name: "blog:blog_post:after_publish"}}

    assert log =~ "blog:blog_post:after_publish"
    assert signals(ctx) == []

    {:ok, _english_only} =
      MishkaAutomation.add_trigger(
        %{
          workflow_id: ctx.workflow.id,
          type: "event",
          settings: %{
            "event" => "blog:blog_post:after_publish",
            "only_when" => ~s(language is "en")
          }
        },
        actor: ctx.admin,
        tenant: site_id
      )

    assert Events.heard("blog:blog_post:after_publish", post, %{site_id: site_id}) == 0
    assert_received {[:mishka_cms, :automation_trigger, :unmatched], ^ref, %{listening: 1}, _meta}

    assert Events.heard("blog:blog_post:after_publish", %{post | language: "en"}, %{
             site_id: site_id
           }) == 1

    refute_received {[:mishka_cms, :automation_trigger, :unmatched], ^ref, _measures, _meta}
  end

  test "an installer event reaches its tap and starts the run", ctx do
    ref = watch_telemetry([Taps.heard_event()])
    site_id = ctx.site.id
    on_exit(fn -> Taps.put(site_id, %{}) end)

    {:ok, _trigger} =
      MishkaAutomation.add_trigger(
        %{
          workflow_id: ctx.workflow.id,
          type: "event",
          settings: %{"event" => "cms_core:media:after_create"}
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    :sys.get_state(Taps)
    assert Taps.tapped?("cms_core:media:after_create")

    MishkaInstaller.Event.Hook.call(
      "cms_core:media:after_create",
      %{id: Ash.UUID.generate(), name: "a.png"},
      meta: %{site_id: ctx.site.id},
      return: false
    )

    assert_receive {[:mishka_cms, :automation_tap, :heard], ^ref, %{queued: 1},
                    %{site_id: ^site_id, outcome: :queued}}

    Oban.drain_queue(queue: :automation)
    assert [%{started_by_kind: :event}] = runs(ctx)
  end

  test "a named signal starts the workflows that listen on it", ctx do
    {:ok, _trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "signal", settings: %{"name" => "issue.labeled"}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    assert MishkaAutomation.signal(ctx.site.id, "issue.other") == 0

    assert MishkaAutomation.signal(ctx.site.id, "issue.labeled", %{"label" => "agent:fix"},
             event_id: "7"
           ) == 1

    Oban.drain_queue(queue: :automation)

    assert [%{started_by_kind: :signal, input: %{"label" => "agent:fix"}}] = runs(ctx)
    assert [%Signal{source: "signal", event_id: "7", outcome: :started}] = signals(ctx)
  end

  test "Send a test starts a sandbox run as the person, even of a draft", ctx do
    draft =
      %{project_id: ctx.project.id, draft: trigger_draft(%{"type" => "manual"})}
      |> create_workflow!(actor: ctx.admin, tenant: ctx.site.id)

    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: draft.id, type: "signal", settings: %{"name" => "x"}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    assert {:ok, %Signal{outcome: :started, source: "test", sandbox: true, run_id: run_id}} =
             send_test(trigger, ctx.admin, ctx.site.id)

    run = Ash.get!(Run, run_id, actor: ctx.admin, tenant: ctx.site.id)
    assert run.sandbox and run.workflow_id == draft.id

    assert is_nil(
             Ash.get!(Trigger, trigger.id, tenant: ctx.site.id, authorize?: false).last_fired_at
           )
  end

  test "a viewer of the project may not send a test; a runner may", ctx do
    viewer = member(ctx, :viewer)
    runner = member(ctx, :runner)

    assert {:error, %Ash.Error.Forbidden{}} = send_test(ctx.row, viewer, ctx.site.id)
    assert [] = signals(ctx)

    assert {:ok, %Signal{outcome: :started, sandbox: true, run_id: run_id}} =
             send_test(ctx.row, runner, ctx.site.id)

    assert Ash.get!(Run, run_id, opts(ctx)).started_by_id == runner.id
  end

  test "another site's admin may not send a test of this site's trigger under their own site",
       ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:error, _refused} = send_test(ctx.row, stranger, other.id)
    assert [] = signals(ctx)
    assert [] = runs(ctx)
  end

  test "a master may send a test of any site's trigger", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    [topic] = MishkaAutomation.Topics.triggers(ctx.workflow.id)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    assert {:ok, %Signal{outcome: :started, sandbox: true}} =
             send_test(ctx.row, master, ctx.site.id)

    refute_received %Phoenix.Socket.Broadcast{topic: ^topic},
                    "a test writes no trigger row, so its cards are not read again"

    unchanged = Ash.get!(Trigger, ctx.row.id, tenant: ctx.site.id, authorize?: false)
    assert unchanged.updated_at == ctx.row.updated_at
  end

  test "a payload keeps no secret and no long text" do
    cut =
      StoreSignal.cut(%{
        "token" => "abc",
        "nested" => %{"password" => "x"},
        "text" => String.duplicate("a", 500)
      })

    assert cut["token"] == "[hidden]"
    assert cut["nested"]["password"] == "[hidden]"
    assert String.length(cut["text"]) == 301
  end
end
