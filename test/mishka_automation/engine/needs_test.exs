# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.NeedsTest do
  @moduledoc """
  A tool a live workflow needs is turned off (#348): its new starts wait instead of failing halfway,
  a run on its way waits at the step, and each goes on in order when the tool is back. A person reads
  why, by whom, and hears of it once.
  """
  # The site's switches and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.NeededTool

  require Ash.Query

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Engine.Needs.Waiters
  alias MishkaAutomation.{Project, Repo, Run, Signal, Version, Wait, Workflow}
  alias MishkaAutomation.Resources.Actions.ReleaseHeld
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Settings

  @need "tool:automation_test:project:create"

  setup :automation_site

  setup :needed_tool

  defp run(ctx, %{run_id: id}), do: Ash.get!(Run, id, opts(ctx))
  defp run(ctx, %Run{id: id}), do: Ash.get!(Run, id, opts(ctx))

  defp runs(ctx),
    do: Run |> Ash.Query.sort(id: :asc) |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  defp states(ctx), do: ctx |> runs() |> Enum.frequencies_by(&{&1.state, &1.held_for})

  # The last call of each step, in the order they began.
  defp steps(ctx, run) do
    run
    |> step_runs(opts(ctx))
    |> Enum.reduce([], &List.keystore(&2, &1.step_id, 0, {&1.step_id, &1.state}))
  end

  defp projects(ctx) do
    Project
    |> Ash.Query.filter(contains(name, "Order"))
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(opts(ctx))
    |> Enum.map(& &1.name)
  end

  defp bells(ctx) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    |> Enum.filter(&String.starts_with?(&1.type, "automation:"))
    |> Enum.map(&{&1.type, unmarked(&1.body)})
  end

  defp workflow(ctx, load \\ []),
    do: Ash.get!(Workflow, ctx.workflow.id, authorize?: false, tenant: ctx.site.id, load: load)

  # Every row of the site's runs and waits is that much older.
  defp later(ctx, hours) do
    for {table, column} <- [
          {"mishka_automation_runs", "inserted_at"},
          {"mishka_automation_waits", "until"}
        ] do
      Repo.query!(
        "UPDATE #{table} SET #{column} = #{column} - interval '#{hours} hours' WHERE site_id = $1",
        [Ecto.UUID.dump!(ctx.site.id)]
      )
    end
  end

  describe "a tool every way needs" do
    setup ctx, do: workflow!(ctx, in_a_row())

    test "three starts wait and run nothing; the owner hears once; they go on in order", ctx do
      off!(ctx)
      ref = watch_telemetry([Needs.waiting_event(), Needs.back_event()])

      signals = for number <- 1..3, do: order(ctx, number)
      drain()

      assert Enum.map(signals, & &1.outcome) == [:queued, :queued, :queued]
      assert unmarked(hd(signals).note) == ~s(It waits: "Create a project" is off.)
      assert states(ctx) == %{{:held, :needs} => 3}
      assert Enum.flat_map(runs(ctx), &steps(ctx, &1)) == []

      assert_received {[_, _, :waiting], ^ref, _measured, %{needs: [@need]}}
      refute_received {[_, _, :waiting], ^ref, _measured, _again}

      assert [{"automation:starts:needs", said}] = bells(ctx)
      assert said =~ ~s(New starts of "Orders" wait. "Create a project" is off)
      assert said =~ "Wrong projects were made"
      assert said =~ "after 24 h"

      on!(ctx)
      drain()

      assert_received {[_, _, :back], ^ref, %{workflows: 1}, %{needs: [@need]}}
      assert states(ctx) == %{{:succeeded, nil} => 3}
      assert projects(ctx) == ["Order 1", "Order 2", "Order 3"]
      assert %{waits_for: []} = workflow(ctx)
      assert length(bells(ctx)) == 1
    end

    test "each time it is off tells once", ctx do
      off!(ctx)
      order(ctx, 1)
      on!(ctx)
      drain()
      off!(ctx, "Once more.")
      order(ctx, 2)

      assert [_first, {"automation:starts:needs", second}] = bells(ctx)
      assert second =~ "Once more"
    end

    test "a start held for it as it came back is found all the same, and goes on", ctx do
      off!(ctx)
      order(ctx, 1)
      # As a pass leaves it that let the ones before it go.
      ctx |> workflow() |> Ash.Seed.update!(%{waits_for: []})
      on!(ctx)

      assert order(ctx, 2).outcome == :queued
      assert states(ctx) == %{{:held, :needs} => 2}
      assert workflow(ctx).waits_for == [@need]
      drain()

      assert states(ctx) == %{{:succeeded, nil} => 2}
      assert projects(ctx) == ["Order 1", "Order 2"]
      assert [_told_once] = bells(ctx)
    end

    test "they go on within the starts a minute", ctx do
      Settings.put("automation.triggers.per_minute", 2, site_id: ctx.site.id)
      off!(ctx)
      for number <- 1..5, do: order(ctx, number)
      on!(ctx)
      drain()

      assert states(ctx) == %{{:succeeded, nil} => 2, {:held, :per_minute} => 3}
      assert projects(ctx) == ["Order 1", "Order 2"]
    end

    test "as many wait as may, then calls are turned away", ctx do
      MishkaAutomation.update_workflow_settings!(
        workflow(ctx),
        %{starts_wait_most: 100},
        opts(ctx)
      )

      off!(ctx)
      outcomes = Enum.frequencies_by(1..101, &order(ctx, &1).outcome)
      assert outcomes == %{queued: 100, turned_away: 1}
    end

    test "a start by hand waits too, and one in the sandbox does not", ctx do
      off!(ctx)
      by_hand = start_run!(%{workflow_id: ctx.workflow.id, input: %{"order" => 1}}, opts(ctx))
      tried = start_run!(%{workflow_id: ctx.workflow.id, sandbox: true, input: %{}}, opts(ctx))
      drain()

      assert %{state: :held, held_for: :needs, needs: [@need]} = run(ctx, by_hand)
      assert run(ctx, tried).state == :succeeded

      on!(ctx)
      drain()
      assert %{state: :succeeded, needs: []} = run(ctx, by_hand)
    end

    test "a start that waits for its minute waits for the tool once that is off", ctx do
      Settings.put("automation.triggers.per_minute", 1, site_id: ctx.site.id)
      order(ctx, 1)
      assert order(ctx, 2).outcome == :queued
      drain()
      off!(ctx)

      Repo.query!(
        "UPDATE mishka_automation_runs SET started_at = started_at - interval '61 seconds' WHERE site_id = $1",
        [Ecto.UUID.dump!(ctx.site.id)]
      )

      :ok = ReleaseHeld.release(ctx.site.id)
      assert states(ctx) == %{{:succeeded, nil} => 1, {:held, :needs} => 1}
      assert [{"automation:run:held", _minute}, {"automation:starts:needs", _said}] = bells(ctx)
    end

    test "after 24 hours they end with the reason, told once", ctx do
      off!(ctx)
      for number <- 1..3, do: order(ctx, number)
      start_run!(%{workflow_id: ctx.workflow.id, input: %{"order" => 4}}, opts(ctx))

      later(ctx, 25)
      MishkaAutomation.Triggers.Waiting.sweep(ctx.site.id)
      MishkaAutomation.Triggers.Waiting.sweep(ctx.site.id)

      assert [%{state: :cancelled, error: error} | _more] = runs = runs(ctx)
      assert Enum.map(runs, & &1.state) == List.duplicate(:cancelled, 4)

      assert unmarked(error) ==
               ~s(It waited 24 hours and was not started: "Create a project" is off.)

      assert [_waits, {"automation:starts:too_old", told}] = bells(ctx)
      assert told =~ ~s(4 starts of "Orders" waited 24 h)
      assert told =~ ~s("Create a project" is off)

      on!(ctx)
      drain()
      assert projects(ctx) == []
    end

    test "a version without the tool starts at once; what waited keeps its version", ctx do
      off!(ctx)
      waited = order(ctx, 1)

      ctx.workflow
      |> Ash.reload!(opts(ctx))
      |> MishkaAutomation.save_draft!(draft(["log"], []), opts(ctx))
      |> MishkaAutomation.publish_workflow!(%{}, opts(ctx))

      now = order(ctx, 2)
      drain()

      assert now.outcome == :started
      assert run(ctx, now).state == :succeeded
      assert %{state: :held, held_for: :needs} = run(ctx, waited)

      on!(ctx)
      drain()
      assert projects(ctx) == ["Order 1"]
    end

    test "its caller waits for the answer: refused at once, nothing started, and counted", ctx do
      ctx = workflow!(ctx, in_a_row(), %{"respond" => "output"})
      off!(ctx)

      assert %{outcome: :skipped, note: note} = order(ctx, 1)
      assert unmarked(note) =~ ~s(It can't run now: "Create a project" is off.)
      assert runs(ctx) == []
      assert [%{outcome: :skipped}] = Ash.read!(Signal, authorize?: false, tenant: ctx.site.id)
      assert bells(ctx) == []
    end
  end

  describe "a tool on one way" do
    setup ctx, do: workflow!(ctx, on_one_way())

    test "the other way finishes; the way that needs it waits at the step", ctx do
      off!(ctx)
      other = order(ctx, 1)
      spam = order(ctx, 2, %{"spam" => "yes"})
      drain()

      assert run(ctx, other).state == :succeeded
      waiting = run(ctx, spam)
      assert waiting.state == :waiting
      assert steps(ctx, waiting) |> List.last() == {"make", :waiting}

      assert [%{purpose: :needs, needs: [@need], state: :open}] =
               Ash.read!(Wait, authorize?: false, tenant: ctx.site.id)

      assert [{"automation:starts:needs", said}] = bells(ctx)
      assert said =~ ~s(A run of "Orders" waits at a step. "Create a project" is off)

      on!(ctx)
      drain()
      assert run(ctx, spam).state == :succeeded
      assert projects(ctx) == ["Order 2"]
    end

    test "after 24 hours the step fails with the reason", ctx do
      off!(ctx)
      spam = order(ctx, 1, %{"spam" => "yes"})
      drain()
      later(ctx, 25)

      Wait
      |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)
      |> Ash.Changeset.for_update(:expire, %{}, authorize?: false, tenant: ctx.site.id)
      |> Ash.update!()

      drain()
      assert %{state: :failed, error: error} = run(ctx, spam)
      assert unmarked(error) =~ ~s(It waited 24 h and did not run: "Create a project" is off.)
      assert projects(ctx) == []
    end
  end

  test "turned off under a run: it waits at the step and no step before runs again", ctx do
    ask = step("ask", "approval", %{"prompt" => "Go?", "answered_by" => ["role:editor"]})

    draft =
      in_a_row()
      |> Map.update!("groups", &(&1 ++ [%{"key" => "ask", "name" => "ask"}]))
      |> Map.update!("steps", &(&1 ++ [ask]))
      |> Map.put("pipes", [
        %{"from" => "log", "to" => "ask"},
        %{"from" => "ask", "to" => "make", "on" => "approved"}
      ])

    ctx = workflow!(ctx, draft)
    signal = order(ctx, 1)
    drain()

    off!(ctx)
    [card] = Ash.read!(Wait, authorize?: false, tenant: ctx.site.id)
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()

    assert run(ctx, signal).state == :waiting
    before = steps(ctx, run(ctx, signal))
    assert before == [{"log", :succeeded}, {"ask", :succeeded}, {"make", :waiting}]

    on!(ctx)
    drain()
    assert run(ctx, signal).state == :succeeded

    assert steps(ctx, run(ctx, signal)) == [
             {"log", :succeeded},
             {"ask", :succeeded},
             {"make", :succeeded}
           ]

    assert projects(ctx) == ["Order 1"]
  end

  test "the tool's page counts the starts and the runs of each workflow, a run of two waits once",
       ctx do
    make = step("make", "cms.tool_call", %{"tool" => tool_name(), "args" => %{"name" => "One"}})

    both = %{
      on_one_way()
      | "groups" => [
          %{"key" => "first", "name" => "First"},
          %{"key" => "make", "name" => "Make", "mode" => "together"},
          %{"key" => "log", "name" => "Log"}
        ],
        "steps" => [
          step("first", "flow.log", %{"message" => "In"}),
          make,
          %{make | "id" => "again"},
          step("log", "flow.log", %{"message" => "Out"})
        ]
    }

    ways = workflow!(ctx, both, %{}, "Both at once")
    starts = workflow!(ctx, in_a_row(), %{}, "Every way")
    off!(ctx)

    for number <- 1..3, do: order(ways, number, %{"spam" => "yes"})
    for number <- 1..2, do: order(starts, number)
    drain()

    assert Wait |> Ash.count!(authorize?: false, tenant: ctx.site.id) == 6

    assert %{live: 1, waiting: 2, starts: 2, runs: 3, workflows: rows} =
             Waiters.of(@need, ctx.site.id)

    assert [
             %{name: "Both at once", starts: 0, runs: 3},
             %{name: "Every way", starts: 2, runs: 0}
           ] = rows
  end

  test "a workflow another one runs waits as any start, and its parent goes on with it", ctx do
    child = workflow!(ctx, in_a_row(), %{}, "Child")
    settings = %{"workflow_id" => child.workflow.id, "input" => %{"order" => "{{input.order}}"}}

    parent =
      ["log"]
      |> draft([])
      |> Map.update!("groups", &(&1 ++ [%{"key" => "sub", "name" => "sub"}]))
      |> Map.update!("steps", &(&1 ++ [step("sub", "flow.subflow", settings)]))
      |> Map.put("pipes", [%{"from" => "log", "to" => "sub"}])

    ctx = workflow!(ctx, parent, %{}, "Parent")
    off!(ctx)
    signal = order(ctx, 5)
    drain()

    assert run(ctx, signal).state == :waiting
    assert %{{:held, :needs} => 1} = states(ctx)

    on!(ctx)
    drain()
    assert run(ctx, signal).state == :succeeded
    assert projects(ctx) == ["Order 5"]
  end

  test "nothing waits for a tool that no setting opens to a run", ctx do
    needs = ["tool:notify:notification:read", "tool:gone:for:good"]
    assert needs |> Needs.missing(ctx.site.id) |> Map.keys() == ["tool:gone:for:good"]
  end

  describe "how many queries" do
    test "a start of a workflow without tool steps makes as many as before", ctx do
      ctx = workflow!(ctx, draft(["log"], []))
      order(ctx, 1)
      {_signal, tables} = queries(fn -> order(ctx, 2) end)

      ctx = workflow!(ctx, in_a_row())
      order(ctx, 3)
      {_signal, with_tool} = queries(fn -> order(ctx, 4) end)

      assert with_tool == tables
    end

    test "with nothing waiting a change reads twice and writes nothing", ctx do
      ctx = workflow!(ctx, in_a_row())
      off!(ctx)

      {0, tables} = queries(fn -> Needs.Wake.run() end)
      assert tables == ["mishka_automation_workflows", "mishka_automation_waits"]
      assert %{waits_for: []} = workflow(ctx)
    end
  end

  test "a version published before there were needs is asked once, and keeps the answer", ctx do
    ctx = workflow!(ctx, in_a_row())

    Repo.query!("UPDATE mishka_automation_versions SET needs = NULL WHERE site_id = $1", [
      Ecto.UUID.dump!(ctx.site.id)
    ])

    off!(ctx)
    assert order(ctx, 1).outcome == :queued

    assert %{needs: %{"starts" => %{"trigger" => [@need]}}} =
             Ash.read_one!(Version, authorize?: false, tenant: ctx.site.id)
  end
end
