# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Triggers.WaitingTest do
  @moduledoc """
  A flood of events and calls (#343): the starts over the workflow's starts a minute wait and begin
  in the order they came, those past "Starts that may wait" are turned away and counted, and one
  that waited too long is ended with a sentence and can be run by hand. The owner is told once as a
  spell begins and once as it ends.

  A minute passes by moving the runs' `started_at` back (`next_minute/1`); the job that then comes is
  run by hand, as a drain would run it again and again.
  """

  # The settings cache and the counts of the node are every test's.
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog, only: [capture_log: 1]

  require Ash.Query

  alias MishkaAutomation.{Repo, Run, Signal, StartCount, Trigger, Workflow}
  alias MishkaAutomation.Resources.Actions.{Fire, ReleaseHeld}
  alias MishkaAutomation.Resources.Fragments.WorkflowStarts
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Test.Engine
  alias MishkaAutomation.Triggers.{TurnedAway, Waiting}
  alias MishkaAutomation.Triggers.Workers.StartWaiting
  alias MishkaAutomationWeb.Triggers.Words
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Settings

  @engine %{private: %{ash_oban?: true}}

  setup do
    # The counts are the node's, not the test's.
    on_exit(fn -> :ets.delete_all_objects(TurnedAway) end)
    ctx = live_workflow()
    Settings.put(Defaults.setting_keys().at_once, 500, site_id: ctx.site.id)
    set(ctx, %{max_parallel_runs: 100})

    Map.put(ctx, :row, webhook(ctx))
  end

  defp webhook(ctx) do
    MishkaAutomation.add_trigger!(
      %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
      opts(ctx)
    )
  end

  defp set(ctx, settings),
    do: MishkaAutomation.update_workflow_settings!(workflow(ctx), settings, opts(ctx))

  defp workflow(ctx, load \\ []),
    do: Ash.get!(Workflow, ctx.workflow.id, authorize?: false, tenant: ctx.site.id, load: load)

  defp per_minute(ctx, count),
    do: Settings.put("automation.triggers.per_minute", count, site_id: ctx.site.id)

  defp order(ctx, number, given \\ %{}) do
    given = Map.merge(%{payload: %{"order" => number}, event_id: "order-#{number}"}, given)

    {:ok, signal} =
      MishkaAutomation.fire_trigger(ctx.row, given, tenant: ctx.site.id, context: @engine)

    signal
  end

  defp orders(ctx, numbers),
    do: numbers |> Enum.map(&order(ctx, &1).outcome) |> Enum.frequencies()

  defp runs(ctx),
    do: Run |> Ash.Query.sort(id: :asc) |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  defp states(ctx), do: ctx |> runs() |> Enum.frequencies_by(& &1.state)

  defp counted(ctx) do
    StartCount
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    |> Enum.reduce({0, 0, 0}, fn row, {turned, old, unlogged} ->
      {turned + row.turned_away, old + row.too_old, unlogged + row.unlogged}
    end)
  end

  defp bells(ctx) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    |> Enum.filter(&String.starts_with?(&1.type, "automation:starts:"))
  end

  defp said(ctx),
    do: ctx |> workflow(WorkflowStarts.shown()) |> Words.waiting() |> Enum.map(&unmarked/1)

  # The jobs that let waiting starts begin.
  defp jobs do
    worker = StartWaiting |> Module.split() |> Enum.join(".")
    Repo.all(from(job in Oban.Job, where: job.worker == ^worker and job.state != "completed"))
  end

  # The runs that went have ended, a minute passed, and the workflow's job came.
  defp next_minute(ctx) do
    ended(ctx)
    [job] = jobs()
    run_job(job)
  end

  defp run_job(job) do
    Repo.delete!(job)
    assert {:ok, _workflow} = StartWaiting.perform(job)
  end

  defp ended(ctx) do
    Repo.query!(
      """
      UPDATE mishka_automation_runs
      SET state = 'done', started_at = started_at - interval '61 seconds'
      WHERE site_id = $1 AND started_at IS NOT NULL
      """,
      [Ecto.UUID.dump!(ctx.site.id)]
    )
  end

  defp back(table, column, ctx, interval) do
    Repo.query!(
      "UPDATE #{table} SET #{column} = #{column} - interval '#{interval}' WHERE site_id = $1",
      [Ecto.UUID.dump!(ctx.site.id)]
    )
  end

  # The order numbers of the held runs that began, as they began.
  defp began(ctx, ref) do
    input = Map.new(runs(ctx), &{&1.id, &1.input["order"]})
    Enum.map(heard(ref), &input[&1.run_id])
  end

  defp heard(ref) do
    receive do
      {[:mishka_cms, :automation_run, :released], ^ref, _measured, meta} -> [meta | heard(ref)]
    after
      0 -> []
    end
  end

  test "300 orders in a minute: 60 begin, 240 wait and begin in the order they came", ctx do
    ref = watch_telemetry([ReleaseHeld.released_event()])
    assert orders(ctx, 1..300) == %{started: 60, queued: 240}
    assert states(ctx) == %{queued: 60, held: 240}

    assert %{note: note, run_id: run_id} = order(ctx, 301)
    assert unmarked(note) == "It waits: over 60 starts a minute."

    assert %{held_for: :per_minute, started_at: nil} =
             run = Ash.get!(Run, run_id, authorize?: false, tenant: ctx.site.id)

    assert unmarked(MishkaAutomationWeb.Run.Parts.held_text(run)) =~ "at most 60 runs a minute"

    assert said(ctx) == ["241 starts wait. The oldest has waited less than a minute."]

    # One job for all of them, for the moment the first start of the minute is a minute old.
    assert [%{scheduled_at: at}] = jobs()
    assert DateTime.diff(at, DateTime.utc_now()) in 1..60

    # The job that comes too early lets none begin, and comes again.
    [early] = jobs()
    run_job(early)
    assert states(ctx).held == 241
    assert [_again] = jobs()

    began =
      Enum.flat_map(1..5, fn minute ->
        next_minute(ctx)
        began = began(ctx, ref)
        assert Enum.count(began) == if(minute == 5, do: 1, else: 60)
        began
      end)

    assert began == Enum.to_list(61..301)
    refute Map.has_key?(states(ctx), :held)
    assert jobs() == [], "no job while nothing waits"
    assert said(ctx) == []
  end

  test "past the starts that may wait an order is turned away: no run, no signal, counted", ctx do
    set(ctx, %{starts_wait_most: 100})
    ref = watch_telemetry([TurnedAway.turned_away_event()])

    assert orders(ctx, 1..165) == %{started: 60, queued: 100, turned_away: 5}
    assert Enum.count(runs(ctx)) == 160
    assert [_ | _] = signals = Ash.read!(Signal, authorize?: false, tenant: ctx.site.id)
    assert Enum.count(signals) == 160
    assert unmarked(order(ctx, 166).note) == "Turned away: 100 starts already wait."

    # The next caller is stopped before any row is read; no more than one a second asks again.
    assert {true, []} = queries(fn -> TurnedAway.full?(ctx.workflow.id) end)

    TurnedAway.flush()
    assert counted(ctx) == {6, 0, 0}
    row = ctx.row.id
    assert_received {_event, ^ref, %{count: 6}, %{trigger_id: ^row}}

    assert [waits, away] = said(ctx)
    assert waits =~ "100 starts wait."
    assert away == "6 calls were turned away in the last minute: 100 starts already wait."
  end

  test "the owner is told once as starts are turned away and once as that is over", ctx do
    set(ctx, %{starts_wait_most: 100})
    assert %{turned_away: 1} = orders(ctx, 1..161)
    TurnedAway.flush()

    # Told once, however long it goes on.
    order(ctx, 162)
    TurnedAway.flush()
    TurnedAway.flush()
    assert counted(ctx) == {2, 0, 0}
    assert [%{title: title, body: body}] = bells(ctx)
    assert unmarked(title) == "Starts are turned away"
    assert unmarked(body) =~ "100 starts of \"Nightly check\" already wait, as many as may."

    # As some begin, this node hears of it at once, and the next order waits again.
    ended(ctx)
    [job] = jobs()
    run_job(job)
    refute TurnedAway.full?(ctx.workflow.id)
    assert order(ctx, 163).outcome == :queued

    # The spell is over once nothing was turned away for a while: told once, with its total.
    for {table, column} <- [
          {"mishka_automation_start_counts", "minute"},
          {"mishka_automation_workflows", "turning_away_since"}
        ],
        do: back(table, column, ctx, "5 minutes")

    :ok = Waiting.sweep(ctx.site.id)
    :ok = Waiting.sweep(ctx.site.id)
    assert [_began, %{body: over}] = bells(ctx)
    assert unmarked(over) =~ "while too many starts waited: 2."
    assert workflow(ctx).turning_away_since == nil

    # The Control room has one line for the minute.
    assert [line | _next_minute] =
             MishkaAutomation.RunEvent
             |> Ash.Query.filter(kind == "starts_turned_away")
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    assert unmarked(line.message) =~ "turned away in a minute"
  end

  test "a start that waited too long is ended with a sentence, counted, told once a day, and can be run by hand",
       ctx do
    per_minute(ctx, 1)
    by_hand = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
    assert orders(ctx, 1..4) == %{started: 1, queued: 3}
    back("mishka_automation_runs", "inserted_at", ctx, "23 hours")
    assert :ok = Waiting.settle(ctx.workflow.id, ctx.site.id)
    assert states(ctx).held == 3, "none is 24 hours old"

    set(ctx, %{max_parallel_runs: 1})
    mine = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
    back("mishka_automation_runs", "inserted_at", ctx, "90 minutes")

    [job] = jobs()
    run_job(job)

    assert [_one, _two, _three] = lost = Enum.filter(runs(ctx), &(&1.state == :cancelled))
    assert Enum.all?(lost, &(unmarked(&1.error) == "It waited 24 hours and was not started."))
    assert [2, 3, 4] = Enum.map(lost, & &1.input["order"])
    assert counted(ctx) == {0, 3, 0}

    # A person's own run waits for its slot as long as it takes.
    assert %{state: :held} = Ash.get!(Run, mine.id, opts(ctx))
    assert %{state: :queued} = Ash.get!(Run, by_hand.id, opts(ctx))

    assert ["3 starts waited too long today and were not started. " <> _by_hand] = said(ctx)
    assert [%{body: body}] = bells(ctx)
    assert unmarked(body) =~ "3 starts of \"Nightly check\" waited 24 h and were not started."

    # A fourth that day is counted and shown, and rings no second bell.
    order(ctx, 5)
    back("mishka_automation_runs", "inserted_at", ctx, "25 hours")
    :ok = Waiting.sweep(ctx.site.id)
    assert counted(ctx) == {0, 4, 0}
    assert [_one_bell] = bells(ctx)

    # A retried event of one that was lost starts nothing twice, and a person can start it.
    again =
      MishkaAutomation.start_run!(
        %{workflow_id: ctx.workflow.id, input: hd(lost).input},
        opts(ctx)
      )

    assert again.input == %{"order" => 2}
  end

  test "the same event twice is one run, whether it waits or began", ctx do
    per_minute(ctx, 1)
    assert %{outcome: :started} = order(ctx, 1)
    assert %{outcome: :queued} = order(ctx, 2)
    assert %{outcome: :repeated} = order(ctx, 2)
    assert %{outcome: :repeated} = order(ctx, 1)
    assert Enum.count(runs(ctx)) == 2
  end

  test "what starts nothing is kept as a signal 60 times a minute, and counted past that", ctx do
    # A given minute, as the clock's may turn between two calls. The node's own flush, which forgets
    # the minutes that are over, waits for the test.
    :sys.suspend(TurnedAway)
    minute = ~U[2026-12-24 07:30:00Z]
    kept = for _call <- 1..70, do: TurnedAway.logs?(ctx.row, minute)
    assert Enum.frequencies(kept) == %{true => 60, false => 10}
    assert TurnedAway.logs?(ctx.row, DateTime.shift(minute, minute: 1))
    :sys.resume(TurnedAway)

    TurnedAway.flush()
    assert counted(ctx) == {0, 0, 10}

    # An event asks the same: past the limit it is no signal and one more in the count.
    order(ctx, 1)
    assert repeated(ctx, fn -> order(ctx, 1) end) == 1
    logged = Application.get_env(:mishka_automation, TurnedAway, [])
    Application.put_env(:mishka_automation, TurnedAway, Keyword.put(logged, :logged, 0))
    on_exit(fn -> Application.put_env(:mishka_automation, TurnedAway, logged) end)
    assert repeated(ctx, fn -> order(ctx, 1) end) == 1
    TurnedAway.flush()
    assert counted(ctx) == {0, 0, 11}

    assert "11 more calls started nothing today" <> _rest =
             ctx |> workflow([:unlogged_today]) |> Words.unlogged() |> unmarked()
  end

  defp repeated(ctx, call) do
    call.()

    Signal
    |> Ash.Query.filter(outcome == :repeated)
    |> Ash.count!(authorize?: false, tenant: ctx.site.id)
  end

  test "a person's run waits for no minute, is never turned away and goes before the flood",
       ctx do
    set(ctx, %{starts_wait_most: 100})
    per_minute(ctx, 1)
    assert %{turned_away: 5} = orders(ctx, 1..106)

    assert %{state: :queued} =
             MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))

    set(ctx, %{max_parallel_runs: 1})
    mine = MishkaAutomation.start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
    assert %{state: :held, held_for: :workflow} = mine
    next_minute(ctx)
    assert %{state: :queued} = Ash.get!(Run, mine.id, opts(ctx))
  end

  describe "while 5 starts wait" do
    setup ctx do
      per_minute(ctx, 2)
      %{started: 2, queued: 5} = orders(ctx, 1..7)
      Map.put(ctx, :ref, watch_telemetry([ReleaseHeld.released_event()]))
    end

    test "a paused workflow lets none begin, loses none, and goes on once it is on again", ctx do
      paused = MishkaAutomation.pause_workflow!(workflow(ctx), %{}, opts(ctx))
      next_minute(ctx)
      AshOban.schedule(Run, :release_all_held)
      Oban.drain_queue(queue: :automation)
      assert states(ctx).held == 5
      assert jobs() == [], "a paused workflow has no job"

      MishkaAutomation.resume_workflow!(paused, %{}, opts(ctx))
      next_minute(ctx)
      assert began(ctx, ctx.ref) == [3, 4]
      assert [_the_rest] = jobs()
    end

    test "each runs with the version that was live when its order came", ctx do
      before = workflow(ctx).live_version_id

      draft =
        put_in(
          trigger_draft(%{"type" => "manual"}),
          ["steps", Access.at(0), "name"],
          "Wait longer"
        )

      ctx
      |> workflow()
      |> MishkaAutomation.save_draft!(draft, opts(ctx))
      |> MishkaAutomation.publish_workflow!(%{}, opts(ctx))

      assert workflow(ctx).live_version_id != before
      order(ctx, 8)
      next_minute(ctx)
      assert began(ctx, ctx.ref) == [3, 4]
      versions = Map.new(runs(ctx), &{&1.input["order"], &1.version_id})
      assert Enum.all?(3..7, &(versions[&1] == before))
      assert versions[8] == workflow(ctx).live_version_id
    end

    test "a workflow that skips its runs keeps them waiting until its connection works", ctx do
      connection =
        MishkaAutomation.create_connection!(
          %{
            name: "Warehouse API",
            kind: "api_key",
            base_url: "https://a.example.com",
            secret: "wh-9f3c-secret"
          },
          opts(ctx)
        )

      Ash.Seed.update!(workflow(ctx), %{
        skipping_connection_id: connection.id,
        skipping_name: connection.name,
        skipping_count: 3,
        skipping_since: DateTime.utc_now()
      })

      next_minute(ctx)
      assert states(ctx).held == 5

      ctx
      |> workflow()
      |> Ash.Changeset.for_update(:stop_skipping, %{}, authorize?: false)
      |> Ash.update!()

      next_minute(ctx)
      assert began(ctx, ctx.ref) == [3, 4]
    end

    test "an archived workflow's are cancelled with a sentence", ctx do
      MishkaAutomation.archive_workflow!(workflow(ctx), %{reason: "Done"}, opts(ctx))
      next_minute(ctx)
      assert states(ctx).held == 5

      ctx |> workflow() |> MishkaAutomation.Test.Later.minute_later()
      refute Map.has_key?(states(ctx), :held)
      assert Enum.count(runs(ctx), &(&1.state == :cancelled)) == 5
      assert jobs() == []
    end

    test "the trigger that is off or removed meanwhile changes nothing for what came before",
         ctx do
      ctx.row
      |> Ash.reload!(authorize?: false)
      |> MishkaAutomation.switch_trigger!(false, opts(ctx))

      next_minute(ctx)
      assert began(ctx, ctx.ref) == [3, 4]
    end

    test "a lost job is made again by the sweep", ctx do
      [job] = jobs()
      Repo.delete!(job)
      ended(ctx)
      :ok = ReleaseHeld.release(ctx.site.id, net?: true)
      assert began(ctx, ctx.ref) == [3, 4]
      assert [_again] = jobs()
    end
  end

  test "another workflow of the site is not held by a flood of this one", ctx do
    per_minute(ctx, 1)
    orders(ctx, 1..5)
    other = live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin).workflow
    [row] = MishkaAutomation.list_triggers!(other.id, opts(ctx))

    assert {:ok, %{outcome: :started}} =
             MishkaAutomation.fire_trigger(row, %{}, tenant: ctx.site.id, context: @engine)
  end

  test "an order over the minute reads no more than one under it, and one turned away stores nothing",
       ctx do
    set(ctx, %{starts_wait_most: 100})
    per_minute(ctx, 1)
    order(ctx, 0)
    {%{outcome: :queued}, _first} = queries(fn -> order(ctx, 1) end)
    {%{outcome: :queued}, waits} = queries(fn -> order(ctx, 2) end)
    orders(ctx, 3..100)
    {%{outcome: :turned_away}, away} = queries(fn -> order(ctx, 101) end)

    # Its workflow with its owner, whether it is repeated, the starts of the minute, what waits.
    assert Enum.reject(away, &is_nil/1) == [
             "mishka_automation_workflows",
             "users",
             "mishka_automation_signals",
             "mishka_automation_runs",
             "mishka_automation_runs"
           ]

    # The run and its signal are what a start that waits adds.
    assert Enum.take(waits, 7) == Enum.take(away, 7)
  end

  test "a CMS event for a full workflow gets no job, and is counted", ctx do
    TurnedAway.full(ctx.workflow.id)

    event =
      MishkaAutomation.add_trigger!(
        %{workflow_id: ctx.workflow.id, type: "signal", settings: %{"name" => "order.paid"}},
        opts(ctx)
      )

    MishkaAutomation.signal_triggers!("order.paid", %{payload: %{"order" => 1}},
      tenant: ctx.site.id,
      context: @engine
    )

    Oban.drain_queue(queue: :automation)

    refute Repo.exists?(
             from(job in Oban.Job,
               where: like(job.worker, "%Hear%") and job.state in ["available", "executing"]
             )
           )

    TurnedAway.flush()

    assert %{turned_away: 1} =
             StartCount
             |> Ash.Query.filter(trigger_id == ^event.id)
             |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)

    TurnedAway.room(ctx.workflow.id)
  end

  test "a site's counts are one write, and a trigger deleted since takes only its own along",
       ctx do
    rows = [gone | kept] = for _row <- 1..9, do: webhook(ctx)
    Enum.each(rows, &TurnedAway.count(&1, :turned_away))
    Enum.each(kept, &TurnedAway.count(&1, :unlogged))

    Repo.query!("DELETE FROM mishka_automation_triggers WHERE id = $1", [Ecto.UUID.dump!(gone.id)])

    ref = watch_telemetry([TurnedAway.turned_away_event()])
    TurnedAway.flush()
    assert counted(ctx) == {8, 0, 8}

    for %{id: id} <- kept do
      assert_received {_event, ^ref, %{count: 1}, %{trigger_id: ^id}}
    end

    refute_received {_event, ^ref, _count, _named}

    # None deleted: one statement for the eight, and one read of their workflow, already told.
    Enum.each(kept, &TurnedAway.count(&1, :turned_away))
    {:ok, asked} = queries(&TurnedAway.flush/0)

    assert Enum.reject(asked, &is_nil/1) == [
             "mishka_automation_start_counts",
             "mishka_automation_workflows"
           ]

    assert counted(ctx) == {16, 0, 8}
  end

  test "counts the database does not take are kept, and written once with the next ones", ctx do
    renamed = fn from, to -> Repo.query!("ALTER TABLE #{from} RENAME TO #{to}") end
    for _call <- 1..3, do: TurnedAway.count(ctx.row, :turned_away)

    renamed.("mishka_automation_start_counts", "mishka_automation_start_counts_gone")
    assert capture_log(&TurnedAway.flush/0) =~ "tries again"
    renamed.("mishka_automation_start_counts_gone", "mishka_automation_start_counts")
    assert counted(ctx) == {0, 0, 0}

    for _call <- 1..2, do: TurnedAway.count(ctx.row, :turned_away)
    TurnedAway.flush()
    TurnedAway.flush()
    assert counted(ctx) == {5, 0, 0}
  end

  test "the counts go with the signals, after the days the site keeps them", ctx do
    TurnedAway.count(ctx.row, :turned_away)
    TurnedAway.flush()
    back("mishka_automation_start_counts", "minute", ctx, "400 days")
    AshOban.schedule(Signal, :trim)
    Engine.drain()
    assert Ash.read!(StartCount, authorize?: false, tenant: ctx.site.id) == []
  end

  test "a workflow's own limits count only under its site's", ctx do
    Settings.put("automation.triggers.starts_wait_most", 1_000, site_id: ctx.site.id)
    set(ctx, %{starts_wait_most: 5_000, starts_wait_hours: 4})
    assert %{per_minute: 60, most: 1_000, hours: 4} = Waiting.limits(workflow(ctx))
  end

  test "the held event names the limit", ctx do
    per_minute(ctx, 1)
    ref = watch_telemetry([Fire.held_event()])
    orders(ctx, 1..2)
    assert_received {_held, ^ref, _n, %{held_for: :per_minute}}
    assert %Trigger{} = ctx.row
  end
end
