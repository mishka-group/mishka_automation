# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BulkTest do
  @moduledoc """
  A bulk action over many workflows in the background (#143): every row ends done or left with its
  reason, as the person who asked with the rights they hold at that row; Stop, a job that dies in
  the middle and Undo each touch only what they should.
  """
  # The job runs in processes of its own, and one test follows the person's messages.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Memory, only: [queries_anywhere: 1]

  require Ash.Query

  alias MishkaAutomation.{Bulk, BulkRow, BulkWork, Run, Topics, Workflow}
  alias MishkaAutomation.Bulk.{Walk, Words}
  alias MishkaAutomation.Workflow.PutBack
  alias MishkaCmsCore.Notify.Notification

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a bit",
        "settings" => %{"seconds" => 5}
      }
    ]
  }
  @area ["admin:dashboard:automation:*"]

  setup do
    site = create_site!(name: "site")
    admin = create_user_with_permissions!(@area, site_id: site.id)
    ctx = %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
    Map.put(ctx, :project, create_project!(%{name: "Content"}, ctx.opts))
  end

  defp workflows(ctx, count), do: for(n <- 1..count, do: workflow(ctx, "Lane #{n}"))

  defp workflow(ctx, name, publish? \\ true) do
    draft = Map.put(@draft, "meta", %{"name" => name})
    attrs = %{project_id: ctx.project.id, draft: draft}

    if publish?,
      do: published_workflow!(attrs, ctx.opts),
      else: create_workflow!(attrs, ctx.opts)
  end

  defp start!(ctx, kind, workflows, params \\ %{}, user \\ nil) do
    ids = Enum.map(workflows, & &1.id)
    {:ok, work} = Bulk.start(kind, ids, params, user || ctx.admin)
    work
  end

  defp go, do: Oban.drain_queue(queue: :automation, with_recursion: true)

  defp again(work), do: Ash.get!(BulkWork, work.id, authorize?: false)

  defp rows(work) do
    BulkRow
    |> Ash.Query.filter(work_id == ^work.id)
    |> Ash.Query.sort(position: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.map(&{to_string(&1.name), &1.state, &1.why && to_string(&1.why)})
  end

  defp states(ctx),
    do: Workflow |> Ash.read!(ctx.opts) |> Map.new(&{&1.name, &1.state})

  # Calls `fun` with the count of rows so far as each row ends, in the job's own process.
  defp each_row(fun) do
    counter = :counters.new(1, [])
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        Walk.events().row,
        fn _event, _measured, meta, _config ->
          :counters.add(counter, 1, 1)
          fun.(:counters.get(counter, 1), meta)
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  test "each workflow is changed once, and what refuses is left with its reason", ctx do
    lanes = workflows(ctx, 2)
    draft = workflow(ctx, "Only a draft", false)
    paused = ctx |> workflow("Paused") |> MishkaAutomation.pause_workflow!(%{}, ctx.opts)
    gone = workflow(ctx, "Gone")

    work = start!(ctx, :pause, lanes ++ [draft, paused, gone])
    assert %{state: :working, total: 5, done: 0} = work

    Ecto.Adapters.SQL.query!(
      repo(),
      "DELETE FROM mishka_automation_workflows WHERE name = 'Gone'"
    )

    ref = watch_telemetry([Walk.events().finished])
    go()

    assert %{state: :done, total: 5, done: 2, left: 3, finished_at: %DateTime{}} = again(work)

    assert_received {_finished, ^ref, %{total: 5, done: 2, left: 3},
                     %{kind: :pause, state: :done}}

    assert [
             {"Lane 1", :done, nil},
             {"Lane 2", :done, nil},
             {"Only a draft", :left, "It is a draft, so it can't be paused."},
             {"Paused", :left, "It is paused already. Nothing was changed."},
             {"Gone", :left, "It is not here any more, or you may not open it."}
           ] =
             work
             |> rows()
             |> Enum.map(fn {name, state, why} -> {name, state, why && unmarked(why)} end)

    assert [%{title: title, body: body}] =
             Notification
             |> Ash.Query.filter(user_id == ^ctx.admin.id)
             |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    assert unmarked(title) == "2 workflows are paused."
    assert unmarked(body) == "3 workflows were left as they were."
  end

  test "every kind does what the page's own action does", ctx do
    other = create_project!(%{name: "Ops"}, ctx.opts)
    [one, two] = workflows(ctx, 2)
    MishkaAutomation.pause_workflow!(two, %{}, ctx.opts)
    MishkaAutomation.Scope.update(two, :lower_level, %{level: 1, reason: "Quiet"}, ctx.admin)

    run_now = start!(ctx, :run_now, [one, two])
    go()
    assert %{done: 1, left: 1} = again(run_now)

    assert [
             {_one, :done, nil},
             {_two, :left, "A paused workflow starts nothing. Turn it on first."}
           ] =
             rows(run_now)

    assert [%{workflow_id: id, started_by_id: by}] = Ash.read!(Run, ctx.opts)
    assert {id, by} == {one.id, ctx.admin.id}

    resume = start!(ctx, :resume, [one, two])
    move = start!(ctx, :move, [one, two], %{"project_id" => other.id, "project" => "Ops"})
    lower = start!(ctx, :lower_level, [one, two], %{"level" => 1, "reason" => "Holiday"})
    archive = start!(ctx, :archive, [one, two], %{"reason" => "Done"})
    go()

    assert %{done: 1, left: 1} = again(resume)
    assert %{done: 2, left: 0} = again(move)
    assert [{_, :done, nil}, {_, :left, already}] = rows(lower)
    assert unmarked(already) == "It is at level 1 already. Nothing was changed."
    assert %{done: 2, left: 0} = again(archive)

    for workflow <- Ash.read!(Workflow, ctx.opts) do
      assert %{state: :archived, level: 1, archived_reason: "Done", project_id: project} =
               workflow

      assert project == other.id
    end
  end

  test "the rights are read again for each row", ctx do
    lanes = workflows(ctx, 4)
    work = start!(ctx, :archive, lanes, %{"reason" => "Done"})

    each_row(fn
      2, _meta -> take_rights(ctx.admin)
      _row, _meta -> :ok
    end)

    go()

    assert %{state: :done, done: 2, left: 2} = again(work)
    assert [{_, :done, _}, {_, :done, _}, {_, :left, why}, {_, :left, why}] = rows(work)
    assert why == "It is not here any more, or you may not open it."

    archived =
      Workflow
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      |> Enum.count(&(&1.state == :archived))

    assert archived == 2
  end

  defp take_rights(user) do
    user
    |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: []},
      authorize?: false,
      tenant: user.site_id
    )
    |> Ash.update!()
  end

  test "Stop ends it after the row it is at, and says so of the rest", ctx do
    work = start!(ctx, :pause, workflows(ctx, 5))

    each_row(fn
      2, _meta -> {:ok, _stopped} = Bulk.stop(again(work), ctx.admin)
      _row, _meta -> :ok
    end)

    go()

    assert %{state: :stopped, done: 2, left: 3} = again(work)
    assert [_done, _too, {_, :not_reached, why}, {_, _, why}, {_, _, why}] = rows(work)
    assert why == "It was stopped before its turn."
    assert ctx |> states() |> Enum.count(fn {_name, state} -> state == :paused end) == 2

    # Stopped already: the second press changes nothing.
    assert {:error, _stale} = Bulk.stop(again(work), ctx.admin)
  end

  test "a stopped work goes on with exactly the rows its stop came before", ctx do
    [one, two, three, four] = workflows(ctx, 4)
    draft = workflow(ctx, "Only a draft", false)
    work = start!(ctx, :pause, [draft, one, two, three, four])
    stop_after(work, 3, ctx)
    go()

    assert %{state: :stopped, done: 2, left: 3} = stopped = again(work)
    assert [%{not_reached: 2} = shown] = Bulk.open(ctx.admin)
    assert Bulk.go_on?(shown)

    assert {:ok, %{state: :working, done: 2, left: 1, finished_at: nil}} =
             Bulk.go_on(stopped, ctx.admin)

    assert {:error, _works_again} = Bulk.go_on(stopped, ctx.admin)
    refute Bulk.go_on?(shown |> again() |> Ash.load!(:not_reached, authorize?: false))
    go()

    assert %{state: :done, done: 4, left: 1} = again(work)
    assert [{"Only a draft", :left, _why} | rest] = rows(work)
    assert Enum.all?(rest, &match?({_name, :done, nil}, &1))
    assert {:error, _done} = Bulk.go_on(again(work), ctx.admin)
  end

  test "an undo that was stopped goes on until every row it was for is back", ctx do
    lanes = workflows(ctx, 5)
    mine = workflow(ctx, "Archived by hand")
    MishkaAutomation.archive_workflow!(mine, %{reason: "Mine"}, ctx.opts)
    work = start!(ctx, :archive, lanes, %{"reason" => "Done"})
    go()

    {:ok, back} = Bulk.undo(again(work), ctx.admin)
    stop_after(back, 2, ctx)
    go()
    assert %{state: :stopped, done: 2, left: 3} = again(back)

    # What its person brings back by hand meanwhile is left alone, and says so.
    three = Ash.get!(Workflow, Enum.at(lanes, 2).id, ctx.opts)
    MishkaAutomation.unarchive_workflow!(three, %{}, ctx.opts)
    {:ok, _working} = Bulk.go_on(again(back), ctx.admin)
    go()

    assert %{state: :done, done: 4, left: 1} = again(back)
    assert [{"Lane 3", :left, why}] = back |> rows() |> Enum.filter(&(elem(&1, 1) == :left))
    assert why == "It is in the list already, paused. Turn it on there if it should run."

    assert [%{name: name}] =
             Workflow |> Ash.read!(ctx.opts) |> Enum.filter(&(&1.state == :archived))

    assert to_string(name) == "Archived by hand"
  end

  test "the Undo of an archive puts each back as it was, live again too, over a Stop", ctx do
    live = workflows(ctx, 3)
    draft = workflow(ctx, "Only a draft", false)

    paused =
      ctx
      |> workflow("Paused")
      |> MishkaAutomation.pause_workflow!(%{reason: "Holiday"}, ctx.opts)

    before = looks(ctx)

    work = start!(ctx, :archive, live ++ [draft, paused], %{"reason" => "Done"})
    go()
    {:ok, back} = Bulk.undo(again(work), ctx.admin)
    stop_after(back, 2, ctx)
    go()
    {:ok, _working} = Bulk.go_on(again(back), ctx.admin)
    go()

    assert looks(ctx) == before
    assert [%{state: :done, done: 5, left: 0} = shown] = Bulk.open(ctx.admin)
    assert %{live_again: 3, stays_paused: 0} = shown

    assert said(Words.done(shown)) ==
             "5 workflows are back in the list. 3 are live again, as before."

    assert Words.left(shown) == nil
    assert [%{title: title}] = bells("back in the list")
    assert title =~ "live again"
  end

  test "one that can't go live again comes back paused and is named with its reason", ctx do
    lanes = workflows(ctx, 2)
    work = start!(ctx, :archive, lanes, %{"reason" => "Done"})
    go()

    # The database refuses to have this one live.
    Ecto.Adapters.SQL.query!(
      repo(),
      "ALTER TABLE mishka_automation_workflows ADD CONSTRAINT not_live CHECK (name <> 'Lane 2' OR state <> 'active') NOT VALID"
    )

    {:ok, back} = Bulk.undo(again(work), ctx.admin)
    log = ExUnit.CaptureLog.capture_log(&go/0)
    assert log =~ "could not change a workflow: Ecto.ConstraintError"
    refute log =~ "not_live"

    assert %{"Lane 1" => :active, "Lane 2" => :paused} = states(ctx)
    assert [%{done: 2, left: 0, live_again: 1, stays_paused: 1} = shown] = Bulk.open(ctx.admin)
    assert [{"Lane 1", :done, nil}, {"Lane 2", :done, why}] = rows(back)
    assert why =~ "Something went wrong on the server"
    assert said(Words.left(shown)) == "1 stays paused, as it could not go live again."

    named =
      BulkRow
      |> Ash.Query.for_read(:left_of, %{work_id: back.id}, ctx.opts)
      |> Ash.read!()

    assert [%{name: name}] = named
    assert to_string(name) == "Lane 2"

    # The Undo of a toast, for one workflow, says the same.
    two = Workflow |> Ash.read!(ctx.opts) |> Enum.find(&(&1.name == "Lane 2"))
    now = DateTime.utc_now()
    was = %{state: :archived, archived_at: now, archived_from: :active}
    archived = Ash.Seed.update!(two, was)

    ExUnit.CaptureLog.capture_log(fn ->
      assert {:paused, %{state: :paused}, ^why} = PutBack.put_back(archived, ctx.admin)
    end)
  end

  # What a person sees of each workflow, and the runs' own switch.
  defp looks(ctx) do
    Workflow
    |> Ash.read!(ctx.opts)
    |> Map.new(
      &{&1.name, Map.take(&1, [:state, :paused_at, :paused_by_id, :paused_reason, :archived_at])}
    )
  end

  defp said(text), do: String.replace(text, ~r/[\x{2068}\x{2069}]/u, "")

  defp bells(text) do
    Notification
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(to_string(&1.title) =~ text))
  end

  # Once: a work that goes on is not stopped again.
  defp stop_after(work, row, ctx) do
    each_row(fn
      ^row, _meta -> {:ok, _stopped} = Bulk.stop(again(work), ctx.admin)
      _row, _meta -> :ok
    end)
  end

  test "a job that dies in the middle loses and doubles nothing: the next one goes on", ctx do
    work = start!(ctx, :run_now, workflows(ctx, 5))
    parent = self()

    each_row(fn
      3, _meta ->
        send(parent, {:third, self()})

        receive do
          :never -> :ok
        end

      _row, _meta ->
        :ok
    end)

    job = spawn(fn -> go() end)
    assert_receive {:third, walker}
    gone = Process.monitor(walker)
    Process.exit(walker, :kill)
    assert_receive {:DOWN, ^gone, :process, ^walker, :killed}
    Process.exit(job, :kill)

    assert %{state: :working, done: 3, left: 0} = held = again(work)

    # The job that held it is held to be alive for two minutes: nobody works on it beside it.
    AshOban.Test.schedule_and_run_triggers({BulkWork, :go})
    assert %{state: :working, done: 3} = again(work)

    Ash.Seed.update!(held, %{beat_at: DateTime.add(DateTime.utc_now(), -3, :minute)})
    AshOban.Test.schedule_and_run_triggers({BulkWork, :go})

    assert %{state: :done, done: 5, left: 0} = again(work)
    started = Run |> Ash.read!(ctx.opts) |> Enum.map(& &1.workflow_id)
    assert Enum.sort(started) == started |> Enum.uniq() |> Enum.sort()
    assert Enum.count(started) == 5
  end

  test "a row that ends its job three times is left out, and the rest goes on", ctx do
    work = start!(ctx, :pause, workflows(ctx, 3))
    Ash.Seed.update!(work, %{tries: 3})
    go()

    assert %{state: :done, done: 2, left: 1} = again(work)
    assert [{"Lane 1", :left, "It broke three times, so it was left out."} | _rest] = rows(work)
  end

  test "a slice that is over hands the work on", ctx do
    lanes = workflows(ctx, 3)
    # The jobs that making them left behind are not of this work.
    go()
    work = start!(ctx, :pause, lanes)
    before = Application.get_env(:mishka_automation, :engine, [])
    Application.put_env(:mishka_automation, :engine, slice_seconds: 0)
    on_exit(fn -> Application.put_env(:mishka_automation, :engine, before) end)

    # A job for each row, and one that finds none waits.
    assert %{success: 4} = go()
    assert %{state: :done, done: 3} = again(work)
  end

  test "Undo takes back only the rows it changed, once", ctx do
    lanes = workflows(ctx, 2)
    mine = ctx |> workflow("Paused by hand") |> MishkaAutomation.pause_workflow!(%{}, ctx.opts)
    work = start!(ctx, :pause, lanes ++ [mine])

    assert {:error, _works_still} = Bulk.undo(work, ctx.admin)
    go()

    work = again(work)
    assert {:ok, %{kind: :resume, total: 2} = back} = Bulk.undo(work, ctx.admin)
    assert {:error, _once} = Bulk.undo(work, ctx.admin)
    go()

    assert %{state: :done, done: 2} = again(back)
    assert states(ctx) == %{"Lane 1" => :active, "Lane 2" => :active, "Paused by hand" => :paused}
    assert %{closed_at: %DateTime{}} = again(work)
    refute Bulk.undo?(again(back))
  end

  describe "two sites" do
    setup do
      shop = create_site!(name: "shop")
      seller = create_user_with_permissions!(@area, site_id: shop.id)
      opts = [actor: seller, tenant: shop.id]
      project = create_project!(%{name: "Shop"}, opts)
      theirs = workflow(%{project: project, opts: opts}, "Shop lane")
      %{shop: shop, seller: seller, theirs: theirs}
    end

    test "a site's admin reaches no workflow, work or row of another site", ctx do
      mine = workflow(ctx, "Lane 1")
      work = start!(ctx, :pause, [mine, ctx.theirs])
      assert %{total: 1} = work
      assert {:error, _nothing} = Bulk.start(:pause, [ctx.theirs.id], %{}, ctx.admin)
      go()

      assert %{state: :active} =
               Ash.get!(Workflow, ctx.theirs.id, authorize?: false, tenant: ctx.shop.id)

      assert [] = Bulk.open(ctx.seller)
      assert {:error, _not_theirs} = Bulk.undo(again(work), ctx.seller)
      assert {:error, _not_theirs} = Bulk.stop(again(work), ctx.seller)
      stopped = Ash.Seed.update!(again(work), %{state: :stopped})
      assert {:error, _not_theirs} = Bulk.go_on(stopped, ctx.seller)
      assert [] = Ash.read!(BulkRow, actor: ctx.seller, tenant: ctx.shop.id)
      assert [] = Ash.read!(BulkRow, actor: ctx.seller, tenant: ctx.site.id)
    end

    test "a master changes the workflows of every site, each as its own site's", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      mine = workflow(ctx, "Lane 1")
      work = start!(ctx, :archive, [mine, ctx.theirs], %{"reason" => "Done"}, master)
      assert %{site_id: nil, total: 2} = work
      go()

      assert %{state: :done, done: 2} = again(work)

      for {workflow, site} <- [{mine, ctx.site}, {ctx.theirs, ctx.shop}] do
        assert %{state: :archived, archived_by_id: by} =
                 Ash.get!(Workflow, workflow.id, authorize?: false, tenant: site.id)

        assert by == master.id
      end

      # A site's admin does not read the master's work.
      assert [] = Bulk.open(ctx.admin)
    end
  end

  test "whoever follows the person hears it, and it is read with one query", ctx do
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, Topics.bulk(ctx.admin.id))
    work = start!(ctx, :pause, workflows(ctx, 1))
    id = work.id
    assert_received {:bulk_moved, ^id}
    go()
    assert_received {:bulk_moved, ^id}

    assert {[%{id: ^id}], [_one]} = queries_anywhere(fn -> Bulk.open(ctx.admin) end)
    {:ok, _closed} = Bulk.close(again(work), ctx.admin)
    assert [] = Bulk.open(ctx.admin)
  end

  test "a work is kept seven days", ctx do
    kept = start!(ctx, :pause, workflows(ctx, 1))
    old = start!(ctx, :resume, [workflow(ctx, "Lane 2")])
    Ash.Seed.update!(old, %{inserted_at: DateTime.add(DateTime.utc_now(), -8, :day)})

    AshOban.Test.schedule_and_run_triggers({BulkWork, :sweep})

    assert [%{id: id}] = Ash.read!(BulkWork, authorize?: false)
    assert id == kept.id
    assert [_row] = Ash.read!(BulkRow, authorize?: false)
  end

  defp repo, do: Application.fetch_env!(:mishka_cms_core, :repo)
end
