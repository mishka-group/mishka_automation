# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Triggers.GatherTest do
  @moduledoc """
  A trigger that gathers its events (#344): 5,000 products saved by one import start 5 runs of
  1,000, in the order they came, each event in one run and none twice; an event is one row and one
  statement; what cannot start waits, and what never will is kept as a cancelled run, said and
  counted.

  A trigger's job is run by hand (`job!/1`), as Oban would when its time has come.
  """

  # The inbox's room, the jobs a node knows of and the settings cache are every test's.
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query, only: [from: 2]

  require Ash.Query

  alias MishkaAutomation.{GatheredEvent, Repo, Run, Signal, StartCount, Trigger, Workflow}
  alias MishkaAutomation.Resources.Fragments.WorkflowStarts
  alias MishkaAutomation.Settings.{Defaults, Switch}
  alias MishkaAutomation.Test.Engine
  alias MishkaAutomation.Triggers.{Gather, TurnedAway}
  alias MishkaAutomation.Triggers.Workers.Gather, as: Worker
  alias MishkaCmsCore.Settings

  @engine %{private: %{ash_oban?: true}}
  @event "shop:product:updated"

  setup do
    forget()

    on_exit(fn ->
      forget()
      :ets.delete_all_objects(TurnedAway)
    end)

    site = create_site!()
    Settings.put(Defaults.setting_keys().at_once, 500, site_id: site.id)
    %{site: site}
  end

  # What this node remembers of the inboxes and their jobs, as another node would not.
  defp forget, do: :ets.delete_all_objects(Gather)

  defp live(ctx, gather \\ %{}) do
    settings = Map.merge(%{"event" => @event, "gather" => true}, gather)
    trigger = %{"type" => "event", "settings" => settings}
    live = live_workflow(trigger, site: ctx.site) |> row()

    MishkaAutomation.update_workflow_settings!(
      live.workflow,
      %{max_parallel_runs: 100},
      opts(live)
    )

    live
  end

  defp row(live) do
    row =
      Trigger
      |> Ash.Query.filter(workflow_id == ^live.workflow.id and type == "event")
      |> Ash.read_one!(authorize?: false, tenant: live.site.id)

    Map.put(live, :row, row)
  end

  defp save(live, number, given \\ %{}) do
    MishkaAutomation.signal_triggers!(
      @event,
      Map.merge(
        %{type: "event", payload: %{"product" => number}, event_id: "product-#{number}"},
        given
      ),
      tenant: live.site.id,
      context: @engine
    )
  end

  defp import!(live, numbers), do: Enum.each(numbers, &save(live, &1))

  defp all(resource, live) do
    resource
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(authorize?: false, tenant: live.site.id)
  end

  defp waiting(live), do: live |> workflow() |> Map.fetch!(:gathering_events)

  defp workflow(live),
    do:
      Ash.get!(Workflow, live.workflow.id,
        authorize?: false,
        tenant: live.site.id,
        load: WorkflowStarts.shown()
      )

  defp jobs(live) do
    worker = Worker |> Module.split() |> Enum.join(".")
    waits = ["available", "scheduled"]

    from(job in Oban.Job, where: job.worker == ^worker and job.state in ^waits)
    |> Repo.all()
    |> Enum.filter(&(&1.args["primary_key"]["id"] == live.row.id))
  end

  # The one job there is comes, as it would at its time.
  defp job!(live) do
    assert [job] = jobs(live)
    Repo.delete!(job)
    assert {:ok, _trigger} = Worker.perform(job)
    :ok
  end

  defp products(run), do: Enum.map(run.input["items"], & &1["product"])

  defp set(live, attributes),
    do:
      Trigger
      |> Ash.get!(live.row.id, authorize?: false, tenant: live.site.id)
      |> Ash.Seed.update!(attributes)

  defp back(live, interval) do
    Repo.query!(
      "UPDATE mishka_automation_gathered_events SET heard_at = heard_at - interval '#{interval}' WHERE site_id = $1",
      [Ecto.UUID.dump!(live.site.id)]
    )
  end

  test "an import of 5,000 products starts 5 runs of 1,000, in order, none twice or lost", ctx do
    live = live(ctx)
    ref = watch_telemetry([Gather.gathered_event(), Gather.drained_event()])
    import!(live, 1..5_000)

    assert waiting(live) == 5_000
    assert all(Run, live) == []
    assert all(Signal, live) == []

    # A full batch brought the one job forward: it waits for no ten seconds.
    assert [%{scheduled_at: at}] = jobs(live)
    assert DateTime.compare(at, DateTime.utc_now()) == :lt

    job!(live)
    assert_received {[:mishka_cms, :automation_trigger, :drained], ^ref, %{runs: 5}, _meta}
    assert_received {[:mishka_cms, :automation_trigger, :gathered], ^ref, %{count: 1_000}, _meta}

    runs = all(Run, live)
    assert Enum.map(runs, &Enum.count(products(&1))) == [1_000, 1_000, 1_000, 1_000, 1_000]
    assert Enum.flat_map(runs, &products/1) == Enum.to_list(1..5_000)
    assert Enum.all?(runs, &(&1.state == :queued))
    assert waiting(live) == 0
    assert unmarked(hd(runs).started_by_label) =~ "1,000 events"

    # One signal for a run, with how many events and not the events.
    assert [%{outcome: :started, payload: %{"events" => 1_000}} | _] = signals = all(Signal, live)
    assert Enum.count(signals) == 5

    # One last look for another node's late event, and then no job while nothing comes.
    job!(live)
    assert jobs(live) == []
  end

  test "hearing an event is one statement that writes one row", ctx do
    live = live(ctx)
    save(live, 1)

    {_heard, queries} = queries(fn -> save(live, 2) end)
    mine = for query <- queries, query && (query =~ "automation" or query =~ "oban"), do: query
    assert mine == ["mishka_automation_gathered_events"]
  end

  test "fewer events than a batch wait for the seconds and start one run", ctx do
    live = live(ctx, %{"gather_most" => 50, "gather_seconds" => 30})
    import!(live, 1..3)

    assert [%{scheduled_at: at}] = jobs(live)
    assert DateTime.diff(at, DateTime.utc_now()) in 25..30

    job!(live)
    assert [run] = all(Run, live)
    assert products(run) == [1, 2, 3]

    assert %{last_fired_at: %DateTime{}} =
             Ash.get!(Trigger, live.row.id, authorize?: false, tenant: live.site.id)
  end

  test "a full batch goes at once, and what is left waits for others", ctx do
    live = live(ctx, %{"gather_most" => 10})
    import!(live, 1..25)
    job!(live)

    assert Enum.map(all(Run, live), &products/1) ==
             [Enum.to_list(1..10), Enum.to_list(11..20)]

    assert waiting(live) == 5
    import!(live, 26..27)
    job!(live)
    assert live |> then(&all(Run, &1)) |> List.last() |> products() == Enum.to_list(21..27)
  end

  test "the same event twice is one, while it waits and after its run", ctx do
    live = live(ctx)
    import!(live, [1, 2, 1])
    assert waiting(live) == 2
    job!(live)
    import!(live, [2, 3])
    assert waiting(live) == 1

    assert ["The same event arrived before, so it started nothing.", _again] =
             for(%{outcome: :repeated, note: note} <- all(Signal, live), do: unmarked(note))

    # Its row keeps the key alone, and is gone once the event may come again.
    assert [%{payload: %{} = none, run_id: run_id, gathered_at: %DateTime{}} | _] =
             all(GatheredEvent, live)

    assert none == %{}
    assert [%{id: ^run_id}] = all(Run, live)

    back(live, "25 hours")
    save(live, 2)
    assert waiting(live) == 2

    Ash.run_action!(Ash.ActionInput.for_action(Signal, :trim, %{}, tenant: live.site.id),
      authorize?: false
    )

    assert Enum.count(all(GatheredEvent, live)) == 2

    # A trigger that takes repeats takes them all, and its rows are deleted.
    set(live, %{dedupe: false})
    forget()
    MishkaAutomation.Memory.Triggers.forget(live.workflow.id, live.site.id)
    import!(live, [9, 9])
    assert waiting(live) == 4
    job!(live)
    assert Enum.all?(all(GatheredEvent, live), &is_binary(&1.key))
  end

  test "past ten times the starts that may wait an event is turned away and counted", ctx do
    live = live(ctx)

    MishkaAutomation.update_workflow_settings!(
      workflow(live),
      %{starts_wait_most: 100},
      opts(live)
    )

    Settings.put("automation.triggers.starts_wait_most", 100, site_id: live.site.id)
    import!(live, 1..1_010)

    assert waiting(live) == 1_000
    assert all(Signal, live) == []

    # The next one asks nobody.
    {_heard, queries} = queries(fn -> save(live, 1_011) end)
    refute Enum.any?(queries, &(&1 && &1 =~ "automation"))

    TurnedAway.flush()
    assert [%{turned_away: 11}] = all(StartCount, live)

    # A few large events take the room of many.
    assert %{weight: 1, bytes: bytes} = live |> then(&all(GatheredEvent, &1)) |> hd()
    assert bytes < 100
    job!(live)
    save(live, 2_000, %{payload: %{"body" => String.duplicate("a", 50_000)}})
    assert %{weight: 5} = live |> then(&all(GatheredEvent, &1)) |> List.last()
  end

  test "a pause keeps the events, and they go on after it", ctx do
    live = live(ctx)
    import!(live, 1..3)
    paused = MishkaAutomation.pause_workflow!(workflow(live), opts(live))
    job!(live)
    assert waiting(live) == 3
    assert jobs(live) == []
    assert all(Run, live) == []

    MishkaAutomation.resume_workflow!(paused, opts(live))
    Engine.drain(scheduled: true)
    assert [run] = all(Run, live)
    assert products(run) == [1, 2, 3]
  end

  test "the events of a trigger that was switched off are kept as a cancelled run", ctx do
    live = live(ctx)
    import!(live, 1..3)
    MishkaAutomation.switch_trigger!(live.row, false, opts(live))
    job!(live)

    assert [%{state: :cancelled} = run] = all(Run, live)
    assert unmarked(run.error) == "The trigger was switched off before it started."
    assert products(run) == [1, 2, 3]
    assert waiting(live) == 0

    assert [%{outcome: :skipped, note: note, run_id: run_id}] = all(Signal, live)
    assert run_id == run.id
    assert unmarked(note) == "3 events: The trigger was switched off before it started."
    assert jobs(live) == []
  end

  test "while Automation is off the events wait, however long", ctx do
    live = live(ctx)
    import!(live, 1..3)
    Settings.put(Switch.keys().on, false, site_id: live.site.id)
    back(live, "25 hours")
    job!(live)
    save(live, 4)
    assert waiting(live) == 3
    assert [%{outcome: :skipped}] = all(Signal, live)
    assert all(Run, live) == []
    assert jobs(live) == []
  end

  test "a test of it hands its run a list, and an event of its own run is not gathered", ctx do
    live = live(ctx)
    MishkaAutomation.send_trigger_test!(live.row, opts(live))
    assert [%{sandbox: true, input: %{"items" => [%{"test" => true}]}}] = all(Run, live)

    [run] = all(Run, live)
    origin = MishkaAutomation.Engine.Origin.of_run(run)
    save(live, 1, %{origin: origin})
    assert waiting(live) == 0
    assert %{outcome: :skipped} = live |> then(&all(Signal, &1)) |> List.last()
  end

  test "while as many starts wait as may, the events wait and the job comes again", ctx do
    live = live(ctx, %{"gather_most" => 2})
    Settings.put("automation.triggers.per_minute", 1, site_id: live.site.id)

    MishkaAutomation.update_workflow_settings!(
      workflow(live),
      %{starts_wait_most: 100},
      opts(live)
    )

    import!(live, 1..210)

    # A job starts 50 runs at most, and the next goes on at once.
    job!(live)
    assert Enum.count(all(Run, live)) == 50
    assert waiting(live) == 110
    job!(live)
    job!(live)

    assert live |> then(&all(Run, &1)) |> Enum.frequencies_by(& &1.state) == %{
             queued: 1,
             held: 100
           }

    assert waiting(live) == 8

    assert [%{scheduled_at: at}] = jobs(live)
    assert DateTime.diff(at, DateTime.utc_now()) in 110..120
  end

  test "events that waited too long are kept as a cancelled run and counted, a pause or not",
       ctx do
    live = live(ctx)
    import!(live, 1..3)
    MishkaAutomation.pause_workflow!(workflow(live), opts(live))
    back(live, "25 hours")

    # No job is left: the sweep finds them.
    Repo.delete_all(Oban.Job)

    Run
    |> Ash.ActionInput.for_action(:release_all_held, %{}, tenant: live.site.id)
    |> Ash.run_action!(authorize?: false)

    job!(live)

    assert [%{state: :cancelled} = run] = all(Run, live)
    assert unmarked(run.error) == "It waited 24 hours and was not started."
    assert products(run) == [1, 2, 3]
    assert [%{too_old: 3}] = all(StartCount, live)
    assert %{too_old_today: 3} = workflow(live)
  end

  test "a gathered run is one start of the minute, and waits for the next as any other", ctx do
    Settings.put("automation.triggers.per_minute", 2, site_id: ctx.site.id)
    live = live(ctx, %{"gather_most" => 10})
    import!(live, 1..30)
    job!(live)

    assert [%{state: :queued}, %{state: :queued}, %{state: :held, held_for: :per_minute}] =
             all(Run, live)
  end

  test "no run holds more events than the For each goes through", ctx do
    live = ctx |> live() |> each(%{"max_items" => 4})
    import!(live, 1..10)
    job!(live)
    assert [[1, 2, 3, 4], [5, 6, 7, 8]] = live |> then(&all(Run, &1)) |> Enum.map(&products/1)
  end

  test "a run holds no more than its own limit of step runs allows, so a whole import goes through",
       ctx do
    live = ctx |> live() |> each()
    assert Gather.most(live.row.settings, version(live).definition, live.site.id) == 1_000
    import!(live, 1..1_000)
    job!(live)
    assert [%{gathered: 1_000}] = all(Run, live)
    assert waiting(live) == 0

    # With a limit of its own a run makes a step run for each event, and those around the For each.
    definition = put_in(version(live).definition, ["limits", "max_steps"], 1_000)
    assert Gather.most(live.row.settings, definition, live.site.id) in 990..999
    long = Map.update!(definition, "steps", &(&1 ++ for(n <- 1..3, do: step(n))))
    assert Gather.most(live.row.settings, long, live.site.id) in 240..249
    assert Gather.most(live.row.settings, %{long | "steps" => []}, live.site.id) == 1_000
  end

  defp version(live),
    do: MishkaAutomation.get_version!(workflow(live).live_version_id, opts(live))

  defp step(number), do: %{"id" => "more#{number}", "group" => "each", "type" => "flow.log"}

  test "each event goes through the For each once, and the join hands on all of them", ctx do
    live = ctx |> live(%{"gather_most" => 5}) |> each()
    import!(live, 1..7)
    job!(live)
    job!(live)
    Engine.drain()

    assert [five, two] = all(Run, live)
    assert five.state == :succeeded
    assert two.state == :succeeded
    assert wrote(five, live) == ["Product 1", "Product 2", "Product 3", "Product 4", "Product 5"]
    assert wrote(two, live) == ["Product 6", "Product 7"]
  end

  test "a webhook that gathers has no run to answer its caller with, and keeps its limits", ctx do
    live = live(ctx)

    add = fn settings ->
      MishkaAutomation.add_trigger(
        %{workflow_id: live.workflow.id, type: "webhook", settings: settings},
        opts(live)
      )
    end

    assert {:error, error} = add.(%{"gather" => true, "respond" => "output"})
    assert Exception.message(error) =~ "answer at once, or gather nothing"
    assert {:error, _error} = add.(%{"gather" => true, "gather_most" => 1})
    assert {:error, _error} = add.(%{"gather" => true, "gather_seconds" => 301})
    assert {:ok, %{settings: settings}} = add.(%{"gather" => true, "gather_most" => 200})
    assert %{"gather" => true, "gather_most" => 200, "respond" => "started"} = settings
    assert {:ok, %{settings: plain}} = add.(%{"verify" => "address"})
    refute Map.has_key?(plain, "gather")
  end

  # The workflow with one For each group that writes a line for each event.
  defp each(live, rules \\ %{}) do
    trigger = %{"type" => "event", "settings" => live.row.settings, "entry" => "each"}

    draft = %{
      "meta" => %{"name" => "Sync the products"},
      "triggers" => [trigger],
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each product",
          "mode" => "for_each",
          "rules" => Map.put(rules, "items", "input.items")
        }
      ],
      "steps" => [
        %{
          "id" => "say",
          "group" => "each",
          "type" => "flow.log",
          "name" => "Say",
          "settings" => %{"message" => "Product {{item.product}}"}
        }
      ]
    }

    published =
      published_workflow!(%{project_id: live.project.id, draft: draft}, opts(live))

    MishkaAutomation.update_workflow_settings!(published, %{max_parallel_runs: 100}, opts(live))
    row(%{live | workflow: published})
  end

  defp wrote(run, live) do
    run
    |> Engine.step_runs(opts(live))
    |> Enum.filter(&(&1.step_id == "say"))
    |> Enum.sort_by(& &1.id)
    |> Enum.map(& &1.output["message"])
    |> Enum.sort()
  end
end
