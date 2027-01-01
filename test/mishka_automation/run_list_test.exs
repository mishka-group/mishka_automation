# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunListTest do
  @moduledoc """
  The Runs page's read (#29): its filters add up, a run number is found with or without its
  thousands comma, the list keeps #29's order, another site's runs are never read, and the rows,
  their loads and the tiles cost a fixed number of queries whatever the number of runs.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Run
  alias MishkaAutomation.Run.List, as: RunList

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}]
  }

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    content = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    ops = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    ctx = %{site: site, admin: admin}

    %{
      site: site,
      admin: admin,
      digest: workflow(ctx, "Weekly digest", content),
      restock: workflow(ctx, "Restock shelves", ops),
      ops: ops
    }
  end

  defp workflow(ctx, name, project) do
    draft = Map.put(@draft, "meta", %{"name" => name})

    %{project_id: project.id, draft: draft}
    |> published_workflow!(opts(ctx))
  end

  defp run(ctx, workflow, changes \\ %{}) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Ash.Seed.update!(run, Map.merge(%{state: :succeeded, steps_total: 1, steps_done: 1}, changes))
  end

  defp list(ctx, args) do
    Run
    |> Ash.Query.for_read(:list, args, opts(ctx))
    |> Ash.read!()
    |> Enum.map(& &1.number)
  end

  test "the filters add up", ctx do
    one = run(ctx, ctx.digest)
    two = run(ctx, ctx.restock, %{state: :failed})
    three = run(ctx, ctx.restock)
    four = run(ctx, ctx.restock, %{started_by_kind: :schedule})

    assert Enum.sort(list(ctx, %{project_id: ctx.ops.id})) ==
             Enum.sort([two.number, three.number, four.number])

    assert list(ctx, %{project_id: ctx.ops.id, state: "failed"}) == [two.number]
    assert list(ctx, %{project_id: ctx.ops.id, state: "finished", by: "hand"}) == [three.number]
    assert list(ctx, %{q: "digest", by: "hand"}) == [one.number]
    assert list(ctx, %{q: "ops restock", state: "failed"}) == [two.number]
    assert list(ctx, %{workflow_id: ctx.digest.id}) == [one.number]
    assert list(ctx, %{by: "schedule"}) == [four.number]
  end

  test "a sandbox run that ended is counted under Sandbox alone, however it ended", ctx do
    run(ctx, ctx.digest)
    failed = run(ctx, ctx.digest, %{state: :failed})

    tried =
      for changes <- [
            %{},
            %{state: :failed},
            %{warned: true},
            %{state: :cancelled},
            %{state: :skipped}
          ],
          do: run(ctx, ctx.restock, Map.put(changes, :sandbox, true)).number

    going = run(ctx, ctx.restock, %{state: :running, sandbox: true})

    assert Enum.sort(list(ctx, %{state: "sandbox"})) == Enum.sort([going.number | tried])
    assert list(ctx, %{state: "failed"}) == [failed.number]

    for word <- ~w(warned stopped skipped asked),
        do: assert(list(ctx, %{state: word}) == [], word)

    assert list(ctx, %{state: "running"}) == [going.number]

    assert %{well: 1, failed: 1, failed_workflows: 1, sandbox: 6, running: 1, total: 8} =
             RunList.tiles(ctx.admin)

    assert %{well: 1, failed: 1, failed_workflows: 1, sandbox: 6, running: 1, total: 8} =
             RunList.run_counts(ctx.admin, "today")
  end

  test "a word of the starter's address finds the run, a master's only for a master", ctx do
    lena =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: ctx.site.id,
        email: "lena.k@site.test"
      )

    hers =
      start_run!(%{workflow_id: ctx.digest.id}, actor: lena, tenant: ctx.site.id)

    run(ctx, ctx.digest)

    master = create_user_with_permissions!(["*"], email: "boss.m@example.com")

    masters =
      start_run!(%{workflow_id: ctx.digest.id},
        actor: master,
        tenant: ctx.site.id
      )

    assert list(ctx, %{q: "lena.k"}) == [hers.number]
    assert list(ctx, %{q: "site.test lena"}) == [hers.number]
    assert list(ctx, %{q: "boss.m"}) == []

    across =
      Run
      |> Ash.Query.for_read(:master_list, %{q: "boss.m"}, actor: master)
      |> Ash.read!()

    assert Enum.map(across, & &1.number) == [masters.number]
  end

  test "a run number is found with or without its comma", ctx do
    run(ctx, ctx.digest)
    big = run(ctx, ctx.restock, %{number: 48_214})

    assert list(ctx, %{q: "48214"}) == [big.number]
    assert list(ctx, %{q: "48,214"}) == [big.number]
    assert list(ctx, %{q: "#48,214"}) == [big.number]
  end

  test "the range keeps the runs it covers", ctx do
    today = run(ctx, ctx.digest)
    week = run(ctx, ctx.digest, %{inserted_at: DateTime.add(DateTime.utc_now(), -3, :day)})
    month = run(ctx, ctx.digest, %{inserted_at: DateTime.add(DateTime.utc_now(), -20, :day)})

    assert list(ctx, %{range: "today"}) == [today.number]
    assert list(ctx, %{range: "week"}) == [today.number, week.number]
    assert list(ctx, %{range: "month"}) == [today.number, week.number, month.number]
  end

  test "today starts at midnight in the site's time zone", ctx do
    now = ~U[2026-12-02 22:30:00Z]
    assert RunList.since("today", now) == ~U[2026-12-02 00:00:00.000000Z]
    assert RunList.since("today", now, "Asia/Kolkata") == ~U[2026-12-02 18:30:00.000000Z]
    assert RunList.since("today", now, "America/New_York") == ~U[2026-12-02 05:00:00.000000Z]
    assert RunList.since("week", now, "Asia/Kolkata") == DateTime.add(now, -7, :day)

    assert RunList.zone(ctx.site.id) == "Etc/UTC"

    site_zone!(ctx, "Asia/Kolkata")

    assert RunList.zone(ctx.site.id) == "Asia/Kolkata"

    start = RunList.since("today", DateTime.utc_now(), "Asia/Kolkata")
    today = run(ctx, ctx.digest, %{inserted_at: start})
    run(ctx, ctx.digest, %{inserted_at: DateTime.add(start, -1, :minute)})

    assert list(ctx, %{range: "today"}) == [today.number]
    assert RunList.tiles(ctx.admin, range: "today").total == 1
  end

  test "the last 24 hours start at the clock hour of the pulse's first bar", ctx do
    now = ~U[2026-12-02 22:30:15Z]
    assert RunList.range("24h") == "24h"
    assert RunList.since("24h", now) == ~U[2026-12-01 23:00:00.000000Z]
    assert RunList.since("24h", now, "Asia/Kolkata") == ~U[2026-12-01 23:30:00.000000Z]

    start = RunList.since("24h", DateTime.utc_now(), RunList.zone(ctx.site.id))
    inside = run(ctx, ctx.digest, %{state: :failed, inserted_at: start})
    run(ctx, ctx.digest, %{state: :failed, inserted_at: DateTime.add(start, -1, :minute)})

    assert list(ctx, %{range: "24h"}) == [inside.number]
    assert %{failed: 1, total: 1} = RunList.tiles(ctx.admin, range: "24h")
  end

  test "the list keeps #29's order: the reader's own just started, failed, waiting for a person, running, then the newest",
       ctx do
    ago = fn minutes -> DateTime.add(DateTime.utc_now(), -minutes, :minute) end
    old_live = run(ctx, ctx.digest, %{state: :waiting, inserted_at: ago.(120)})
    asks = run(ctx, ctx.digest, %{state: :waiting, inserted_at: ago.(180)})
    wait!(ctx, asks, :decision)
    failed = run(ctx, ctx.digest, %{state: :failed, inserted_at: ago.(240)})
    old_failed = run(ctx, ctx.digest, %{state: :failed, inserted_at: ago.(3 * 24 * 60)})
    finished = run(ctx, ctx.digest, %{inserted_at: ago.(5)})
    mine = start_run!(%{workflow_id: ctx.digest.id}, opts(ctx))

    assert list(ctx, %{}) == [
             mine.number,
             failed.number,
             asks.number,
             old_live.number,
             finished.number,
             old_failed.number
           ]
  end

  test "another site's runs are never read", ctx do
    run(ctx, ctx.digest)
    other = create_site!(name: "shop")

    shop_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert [] ==
             Run
             |> Ash.Query.for_read(:list, %{}, actor: shop_admin, tenant: other.id)
             |> Ash.read!()

    assert_raise Ash.Error.Invalid, fn ->
      Run
      |> Ash.Query.for_read(:master_list, %{}, actor: shop_admin)
      |> Ash.read!()
    end

    master = create_user_with_permissions!(["*"])
    assert [_one] = Run |> Ash.Query.for_read(:master_list, %{}, actor: master) |> Ash.read!()
  end

  defp wait!(ctx, run, kind, seconds \\ 600) do
    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open,
      %{
        run_id: run.id,
        step_id: "wait",
        visit: 1,
        kind: kind,
        until: DateTime.add(DateTime.utc_now(), seconds, :second)
      },
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.create!()
  end

  test "a run waiting on its timer counts as running, apart from one waiting for a person", ctx do
    timer = run(ctx, ctx.digest, %{state: :waiting})
    wait!(ctx, timer, :timer)
    person = run(ctx, ctx.restock, %{state: :waiting})
    wait!(ctx, person, :decision)
    going = run(ctx, ctx.restock, %{state: :running})

    assert list(ctx, %{state: "waiting"}) == [person.number]
    assert Enum.sort(list(ctx, %{state: "running"})) == Enum.sort([timer.number, going.number])
    refute "timer" in RunList.states()

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

    for project <- [ctx.digest.project_id, ctx.restock.project_id] do
      MishkaAutomation.add_member!(%{project_id: project, user_id: viewer.id, role: :viewer},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
    end

    refute Ash.read!(MishkaAutomation.Wait, actor: viewer, tenant: ctx.site.id) |> Enum.any?()

    shown =
      Run
      |> Ash.Query.for_read(:list, %{}, actor: viewer, tenant: ctx.site.id)
      |> Ash.Query.load(:shown_state)
      |> Ash.read!()
      |> Map.new(&{&1.number, &1.shown_state})

    assert shown[timer.number] == :timer
    assert shown[person.number] == :wait

    master = create_user_with_permissions!(["*"])

    across =
      Run
      |> Ash.Query.for_read(:master_list, %{state: "running"}, actor: master)
      |> Ash.read!()

    assert Enum.sort(Enum.map(across, & &1.number)) == Enum.sort([timer.number, going.number])
    assert %{running: 2} = RunList.tiles(ctx.admin, range: "today")
  end

  test "the tiles count each state, the cards that wait and the workflows in view", ctx do
    run(ctx, ctx.digest, %{state: :running})
    run(ctx, ctx.digest, %{state: :failed})
    run(ctx, ctx.restock, %{state: :failed})
    run(ctx, ctx.restock)
    run(ctx, ctx.restock, %{sandbox: true})
    run(ctx, ctx.restock, %{sandbox: true, state: :failed})

    ref = watch_telemetry([RunList.tiles_event()])
    tiles = RunList.tiles(ctx.admin, range: "today")

    assert %{running: 1, failed: 2, failed_workflows: 2, well: 1, sandbox: 2, total: 6} = tiles
    assert %{waiting: 0, workflows: 2} = tiles
    # One of the three real runs that ended; the one that runs and the two tries are left out.
    assert_in_delta tiles.well_share, 1 / 3, 0.001
    assert_in_delta RunList.run_counts(ctx.admin, "today").well_share, 1 / 3, 0.001

    assert_received {[:mishka_cms, :automation_runs, :tiles], ^ref, %{total: 6},
                     %{range: "today"}}
  end

  test "a run that goes on is counted and listed whatever the range, one that ended within it",
       ctx do
    long_ago = DateTime.add(DateTime.utc_now(), -40, :day)
    going = run(ctx, ctx.digest, %{state: :running, inserted_at: long_ago})
    run(ctx, ctx.restock, %{state: :failed, inserted_at: long_ago})

    for range <- RunList.ranges() do
      assert list(ctx, %{state: "running", range: range}) == [going.number]

      assert %{running: 1, failed: 0, total: 0} =
               tiles = RunList.tiles(ctx.admin, range: range)

      assert RunList.run_counts(ctx.admin, range).running == tiles.running
    end

    assert %{running: 0} = RunList.tiles(ctx.admin, workflow_id: ctx.restock.id)
  end

  test "the waiting tile counts every run that waits for a person, as its list does",
       ctx do
    today = run(ctx, ctx.digest, %{state: :waiting})
    today_card = wait!(ctx, today, :decision, 900)

    old =
      run(ctx, ctx.restock, %{
        state: :waiting,
        inserted_at: DateTime.add(DateTime.utc_now(), -3, :day)
      })

    wait!(ctx, old, :decision, 60)

    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open_level,
      %{workflow_id: ctx.digest.id, decision: %{"kind" => "approval"}, title: "Raise it"},
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()

    tiles = RunList.tiles(ctx.admin, range: "today")
    assert tiles.waiting == length(list(ctx, %{state: "waiting", range: "today"}))
    assert tiles.waiting == 2
    assert RunList.run_counts(ctx.admin, "today").waiting == 2
    assert DateTime.compare(tiles.soonest_until, today_card.until) == :lt

    digest = RunList.tiles(ctx.admin, range: "today", workflow_id: ctx.digest.id)
    assert {digest.waiting, digest.soonest_until} == {1, today_card.until}
  end

  test "rows and their loads cost the same few queries for 3 runs or 12", ctx do
    for _ <- 1..3, do: run(ctx, ctx.digest)
    few = query_count(fn -> list(ctx, %{range: "today"}) end)

    for _ <- 1..9, do: run(ctx, ctx.restock)
    many = query_count(fn -> list(ctx, %{range: "today"}) end)
    tiles = query_count(fn -> RunList.tiles(ctx.admin, range: "today") end)

    assert few == many
    assert tiles == 2
  end

  defp query_count(fun) do
    {_result, sources} = queries(fun)
    length(sources)
  end
end
