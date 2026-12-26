# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.OpenTest do
  @moduledoc """
  The hours of a machine on its site's clock, and how long a step waits for a machine that is off:
  every moment is given, so none of it depends on when the test runs.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]

  alias MishkaAutomation.Coding.Machines.Open
  alias MishkaAutomation.{CodingMachine, CodingTask}
  alias MishkaAutomation.Triggers.Defaults

  doctest Open

  setup :automation_site

  # 1 June 2026 is a Monday, and Berlin is two hours before UTC.
  @morning ~U[2026-06-01 08:00:00Z]
  @evening ~U[2026-06-01 16:30:00Z]

  setup ctx do
    zone!(ctx, "Europe/Berlin")
    project = create_project!([name: "Shop"], actor: ctx.admin, tenant: ctx.site.id)
    Map.put(ctx, :project, project)
  end

  defp zone!(ctx, zone) do
    MishkaCmsCore.Settings.put(Defaults.key("timezone"), zone, site_id: ctx.site.id)
    assert Defaults.get("timezone", ctx.site.id) == zone
  end

  defp hours(ctx, hours), do: %CodingMachine{hours: hours, site_id: ctx.site.id}

  # A paired machine, last heard at `:seen`.
  defp machine!(ctx, opts) do
    {seen, opts} = Keyword.pop(opts, :seen)

    [kind: :runner, project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(opts)
    |> coding_machine()
    |> generate()
    |> Ash.Seed.update!(%{paired_at: ~U[2026-05-01 00:00:00.000000Z], last_seen_at: seen})
  end

  defp task(ctx, asked, more \\ []) do
    struct!(
      %CodingTask{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        state: :ready,
        asked_at: asked,
        outside: false,
        given_back_by: []
      },
      more
    )
  end

  describe "opens/2" do
    test "is now inside the hours, and their next begin outside them", ctx do
      day = hours(ctx, :day)
      assert Open.opens(day, @morning) == @morning
      assert Open.opens(day, ~U[2026-06-01 05:59:59Z]) == ~U[2026-06-01 06:00:00Z]
      assert Open.opens(day, ~U[2026-06-01 16:00:00Z]) == ~U[2026-06-02 06:00:00Z]
      assert Open.opens(hours(ctx, :any), @evening) == @evening
    end

    test "nights go on after midnight, and end at six", ctx do
      night = hours(ctx, :night)
      assert Open.opens(night, ~U[2026-06-01 21:59:00Z]) == ~U[2026-06-01 21:59:00Z]
      assert Open.opens(night, ~U[2026-06-01 22:01:00Z]) == ~U[2026-06-01 22:01:00Z]
      assert Open.opens(night, ~U[2026-06-02 04:00:00Z]) == ~U[2026-06-02 18:00:00Z]
    end

    test "follows the clock of the site when it changes in the night", ctx do
      day = hours(ctx, :day)

      # Forward on 29 March and back on 25 October: eight o'clock comes 13 and 15 hours after 18:00.
      assert Open.opens(day, ~U[2026-03-28 17:00:00Z]) == ~U[2026-03-29 06:00:00Z]
      assert Open.opens(day, ~U[2026-10-24 16:00:00Z]) == ~U[2026-10-25 07:00:00Z]
      night = hours(ctx, :night)

      assert Enum.all?(
               0..2,
               &Open.now?(night, ~U[2026-10-25 00:30:00Z] |> DateTime.add(&1, :hour))
             )
    end

    test "is each site's own clock", ctx do
      assert Open.now?(hours(ctx, :day), @morning)
      zone!(ctx, "Asia/Tokyo")
      assert Open.now?(hours(ctx, :day), ~U[2026-06-01 08:59:00Z])
      refute Open.now?(hours(ctx, :day), ~U[2026-06-01 09:00:00Z])
    end
  end

  describe "ends/3" do
    test "counts the machine's hours from when the task was ready", ctx do
      machine!(ctx, wait_hours: 5)
      assert Open.ends(task(ctx, @morning), nil, @morning) == DateTime.add(@morning, 5, :hour)
    end

    test "given outside the hours, or too near their end, it begins when the machine opens",
         ctx do
      machine!(ctx, hours: :day, wait_hours: 2)

      for asked <- [@evening, ~U[2026-06-01 15:50:00Z]] do
        assert Open.ends(task(ctx, asked), nil, asked) == ~U[2026-06-02 08:00:00Z]
      end

      assert Open.ends(task(ctx, ~U[2026-06-01 14:00:00Z]), nil, @morning) ==
               ~U[2026-06-01 16:00:00Z]
    end

    test "with 0 it waits for no machine that is off, and for a busy one as the site says", ctx do
      machine = machine!(ctx, wait_hours: 0)
      now = DateTime.utc_now()
      assert Open.ends(task(ctx, now), nil, now) == now

      Ash.Seed.update!(machine, %{last_seen_at: now})
      assert Open.ends(task(ctx, now), nil, now) == DateTime.add(now, 2, :hour)

      Ash.Seed.update!(machine, %{paused_at: now})
      assert Open.ends(task(ctx, now), nil, now) == now
    end

    test "the hours of the step's author come first, whatever the machine says", ctx do
      machine!(ctx, hours: :day, wait_hours: 72)
      assert Open.ends(task(ctx, @evening), 1, @evening) == DateTime.add(@evening, 1, :hour)
    end

    test "a task its machine fell silent on counts from its last call", ctx do
      machine!(ctx, wait_hours: 3)
      called = DateTime.add(@morning, 1, :hour)

      assert Open.ends(task(ctx, @morning, last_call_at: called), nil, called) ==
               DateTime.add(called, 3, :hour)
    end

    test "of several machines the most patient one that may take it counts, and its word on what comes then",
         ctx do
      machine!(ctx, wait_hours: 1, when_off: :stop)
      task = task(ctx, @morning)
      refute Open.model?(task, @morning)

      patient = machine!(ctx, wait_hours: 4, when_off: :api)
      other = create_project!([name: "Other"], actor: ctx.admin, tenant: ctx.site.id)
      machine!(ctx, wait_hours: 9, when_off: :stop, project_ids: [other.id])
      assert Open.ends(task, nil, @morning) == DateTime.add(@morning, 4, :hour)
      assert Open.model?(task, @morning)

      back = %{task | given_back_by: [patient.id]}
      assert Open.ends(back, nil, @morning) == DateTime.add(@morning, 1, :hour)
    end

    test "with no machine that may take it, the site's hours count and its model may do it",
         ctx do
      task = task(ctx, @morning)
      assert Open.ends(task, nil, @morning) == DateTime.add(@morning, 2, :hour)
      assert Open.model?(task, @morning)
    end
  end

  test "held/2 names the machine that opens first, and no task while one of its machines is open",
       ctx do
    machine!(ctx, hours: :night)
    day = machine!(ctx, hours: :day)
    at = ~U[2026-06-01 05:00:00Z]
    task = task(ctx, at, id: Ash.UUIDv7.generate())
    day_id = day.id

    assert %{task.id => {:closed, {~U[2026-06-01 06:00:00Z], day_id}}} ==
             [task]
             |> Open.held(now: at)
             |> Map.new(fn {id, {:closed, {opens, machine}}} ->
               {id, {:closed, {opens, machine.id}}}
             end)

    assert Open.held([task], now: @morning) == %{}
    assert Open.held([]) == %{}
  end

  test "held/2 says the first thing no machine is: there, of its agent, its kind, its project, not given back",
       ctx do
    task = task(ctx, @morning, id: Ash.UUIDv7.generate(), agent: nil, runs_on: nil)
    why = fn task -> [task] |> Open.held(now: @morning) |> Map.get(task.id) end
    assert {:nobody, %{why: :none}} = why.(task)

    desk = machine!(ctx, [])
    assert nil == why.(task)
    assert {:nobody, %{why: :agent}} = why.(%{task | agent: "codex"})
    assert {:nobody, %{why: :kind}} = why.(%{task | runs_on: :server})
    assert {:nobody, %{why: :given_back}} = why.(%{task | given_back_by: [desk.id]})

    {:ok, _paused} = CodingMachine.change(desk, :pause, %{}, ctx.admin)
    assert {:nobody, %{why: :paused}} = why.(task)
    assert nil == why.(%{task | machine_id: desk.id})

    commerce = create_project!([name: "Commerce"], actor: ctx.admin, tenant: ctx.site.id)
    elsewhere = %{task | project_id: commerce.id}

    assert {:nobody, %{why: :project, project: "Commerce", named?: false, machines: [%{id: id}]}} =
             why.(elsewhere)

    assert id == desk.id
    assert {:nobody, %{why: :project, named?: true}} = why.(%{elsewhere | machine_id: desk.id})
  end
end
