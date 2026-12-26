# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunsPageTest do
  @moduledoc """
  The Runs page (#29): the design's rows, 14 then 8 more, the empty card's two texts, the error
  bar that keeps the rows, the tiles that filter, the filters in the address, the list that
  follows its runs live, Pause live, and a master on All sites against a site's admin.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node, and
  # one test registers a plugin on a global event.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  alias MishkaCmsCore.Test.Installer

  @path "/admin/dashboard/automation/runs"

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "delay",
        "name" => "Fetch the page",
        "settings" => %{"seconds" => 5}
      },
      %{
        "id" => "tell",
        "group" => "main",
        "type" => "delay",
        "name" => "Tell a person",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  alias MishkaAutomationWeb.Routes

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    ctx = %{site: site, admin: admin, project: project}
    %{admin: admin, project: project, digest: workflow(ctx, "Weekly digest")}
  end

  defp workflow(ctx, name) do
    draft = Map.put(@draft, "meta", %{"name" => name})

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
  end

  defp run(ctx, changes \\ %{}) do
    run = start_run!(%{workflow_id: ctx.digest.id}, opts(ctx))

    Ash.Seed.update!(
      run,
      Map.merge(%{state: :succeeded, steps_total: 2, steps_done: 2}, changes)
    )
  end

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    render_async(view)
    view
  end

  defp numbers(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=run-number]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  defp text(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> LazyHTML.text()
    |> String.trim()
  end

  defp card!(ctx, run) do
    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open,
      %{run_id: run.id, step_id: "tell", visit: 1, kind: :decision},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.create!()
  end

  test "the rows say each run's number, workflow, state, progress and starter", ctx do
    first = run(ctx)
    run(ctx, %{state: :failed, steps_done: 1, current_step_id: "tell"})
    waiting = run(ctx, %{state: :waiting, steps_done: 1, current_step_id: "tell"})
    card!(ctx, waiting)

    view = open(ctx.conn)

    assert has_element?(view, "h1", words("Runs"))
    assert numbers(view) == ["#2", "#3", "#1"]

    assert has_element?(
             view,
             "[data-state=wait] [data-testid=run-state]",
             words("Waits for a person")
           )

    assert has_element?(view, "[data-state=fail]", words(~s(failed at "Tell a person")))
    assert has_element?(view, "[data-state=ok]", words("ran to the end"))
    assert has_element?(view, "[data-testid=run-started-by]", words("by hand"))

    assert has_element?(
             view,
             "a[href='/admin/dashboard/automation/runs/#{first.id}']",
             words("#1")
           )

    assert has_element?(view, "[data-testid=run-cost]", "$0.00")
    refute has_element?(view, "[data-testid=cost-sample]")

    row = view |> element("[data-testid=run-row]", "#1") |> render()
    assert unmarked(row) =~ MishkaAutomationWeb.Components.card_mode(:row)

    for label <- ["Run", "Workflow", "State", "Progress", "Started by", "Started", "Time", "Cost"],
        do: assert(unmarked(row) =~ label)
  end

  test "a run of an archived workflow says Archived beside its workflow's name", ctx do
    run(ctx)
    other = workflow(ctx, "Nightly report")
    start_run!(%{workflow_id: other.id}, opts(ctx))
    MishkaAutomation.archive_workflow!(ctx.digest, opts(ctx))

    view = open(ctx.conn)

    assert has_element?(
             view,
             "[data-testid=run-row]:has([data-testid=run-archived])",
             "Weekly digest"
           )

    refute has_element?(
             view,
             "[data-testid=run-row]:has([data-testid=run-archived])",
             "Nightly report"
           )
  end

  test "a sampled memory run says memory on its row and its page; a durable one does not", ctx do
    durable = run(ctx)
    memory = run(ctx, %{mode: :memory})
    view = open(ctx.conn)

    assert has_element?(view, "[data-testid=run-row]:has([data-testid=run-memory])", "#2")
    refute has_element?(view, "[data-testid=run-row]:has([data-testid=run-memory])", "#1")

    {:ok, page, _html} = live(ctx.conn, "#{@path}/#{memory.id}")
    assert has_element?(page, "[data-testid=run-memory]", "its steps not kept")
    {:ok, page, _html} = live(ctx.conn, "#{@path}/#{durable.id}")
    refute has_element?(page, "[data-testid=run-memory]")
  end

  test "the first page holds 14 rows and Load older runs adds 8", ctx do
    for _ <- 1..25, do: run(ctx)
    view = open(ctx.conn)

    assert length(numbers(view)) == 14
    assert unmarked(text(view, "runs-foot")) =~ "Showing the newest 14 of 25 today."

    view |> element("[data-role=gervaz-load-more]") |> render_click()
    render_async(view)
    assert length(numbers(view)) == 22

    view |> element("[data-role=gervaz-load-more]") |> render_click()
    render_async(view)
    assert length(numbers(view)) == 25
    refute has_element?(view, "[data-role=gervaz-load-more]")
  end

  test "the foot says how long the site keeps run records", ctx do
    run(ctx)
    assert text(open(ctx.conn), "runs-foot") =~ "Run records are kept for 90 days."

    rows = MishkaAutomation.Settings.SiteLimits.rows(ctx.site.id)

    {:ok, _} =
      MishkaAutomation.Settings.SiteLimits.save(ctx.admin, ctx.site.id, rows, %{
        "journal_days" => 30
      })

    view = open(log_in(build_conn_for_host(), ctx.admin))
    assert text(view, "runs-foot") =~ "Run records are kept for 30 days."
  end

  test "an empty list says why, with the search's own words", ctx do
    run(ctx)
    view = open(ctx.conn, @path <> "?q=nothing-like-this")

    assert has_element?(view, "[data-testid=runs-empty]", words("No run matches"))
    assert unmarked(text(view, "runs-empty-text")) =~ ~s(Nothing fits "nothing-like-this".)

    view = open(ctx.conn, @path <> "?state=sandbox")

    assert unmarked(text(view, "runs-empty-text")) =~
             "No run has this mix of state, project and starter"

    refute has_element?(view, "[data-role=gervaz-load-more]")
  end

  test "older runs that fail to load show the error bar, and the rows stay", ctx do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Hooks.RunsLoads,
        MishkaCmsCoreWeb.Live.Admin.PageParts.event()
      )

    on_exit(fn -> :persistent_term.erase(MishkaAutomation.Test.Hooks.RunsLoads) end)

    for _ <- 1..16, do: run(ctx)
    view = open(ctx.conn)
    assert length(numbers(view)) == 14

    :persistent_term.put(MishkaAutomation.Test.Hooks.RunsLoads, [:not_a_field])

    log =
      capture_log(fn ->
        view |> element("[data-role=gervaz-load-more]") |> render_click()
        render_async(view)
      end)

    assert log =~ "Failed to load page 1 of MishkaAutomation.Run"

    assert has_element?(view, "[data-testid=runs-more-error]", "Older runs could not be loaded")
    assert length(numbers(view)) == 14

    :persistent_term.put(MishkaAutomation.Test.Hooks.RunsLoads, [])
    view |> element("[data-testid=runs-more-retry]") |> render_click()
    render_async(view)

    refute has_element?(view, "[data-testid=runs-more-error]")
    assert length(numbers(view)) == 16
  end

  test "a tile filters the list, and pressed again it clears", ctx do
    run(ctx)
    failed = run(ctx, %{state: :failed, steps_done: 1, current_step_id: "tell"})
    view = open(ctx.conn)

    assert text(view, "runs-tile-failed-value") == "1"
    assert text(view, "runs-tile-finished-value") == "1"
    assert has_element?(view, "[data-testid=runs-tile-running]", "Running now")
    assert has_element?(view, "[data-testid=runs-tile-waiting]", "Runs waiting for a person")
    assert has_element?(view, "[data-testid=runs-filters] > [data-testid=runs-time]:last-child")

    view |> element("[data-testid=runs-tile-failed]") |> render_click()
    assert_patch(view, @path <> "?state=failed")
    render_async(view)
    assert numbers(view) == ["##{failed.number}"]
    assert has_element?(view, "[data-testid=runs-title]", "1 run matches")

    view |> element("[data-testid=runs-tile-failed]") |> render_click()
    assert_patch(view, @path)
    render_async(view)
    assert length(numbers(view)) == 2
  end

  test "Running now of the Overview and the Control room opens the runs it counted", ctx do
    yesterday = DateTime.add(DateTime.utc_now(), -30, :hour)
    going = run(ctx, %{state: :running, steps_done: 0, inserted_at: yesterday})
    run(ctx)

    for {path, tile} <- [
          {Routes.overview_path(), "overview-band-running"},
          {Routes.control_path(), "control-vital-running"}
        ] do
      page = open(ctx.conn, path)
      assert has_element?(page, "[data-testid=#{tile}]", "Running now")
      assert has_element?(page, "[data-testid=#{tile}]", "1")

      {:error, {kind, %{to: to}}} =
        page |> element("a[data-testid=#{tile}], [data-testid=#{tile}] a") |> render_click()

      assert kind in [:live_redirect, :redirect]
      view = open(ctx.conn, to)
      assert text(view, "runs-tile-running-value") == "1"
      assert numbers(view) == ["##{going.number}"]
    end
  end

  test "?workflow= keeps the list to one workflow's runs, and Show every workflow clears it",
       ctx do
    run(ctx)
    other = workflow(ctx, "Restock")
    %{workflow_id: other.id} |> start_run!(opts(ctx)) |> Ash.Seed.update!(%{state: :succeeded})

    view = open(ctx.conn, @path <> "?workflow=#{ctx.digest.id}")
    assert length(numbers(view)) == 1
    assert has_element?(view, "[data-testid=runs-only]", "Weekly digest")
    assert has_element?(view, "[data-testid=run-workflow]", "Weekly digest")

    view |> element("[data-testid=runs-only-clear]") |> render_click()
    assert_patch(view, @path)
    render_async(view)
    assert length(numbers(view)) == 2
    refute has_element?(view, "[data-testid=runs-only]")
  end

  # The page's filter row is one form of the table's filters: a change in it is the page's "filter" event.
  defp filter_form(view), do: form(view, "#runs-filters-form")

  test "State and Started by are the table's selects and live in the address", ctx do
    run(ctx)
    failed = run(ctx, %{state: :failed, steps_done: 1, current_step_id: "tell"})
    view = open(ctx.conn)

    assert has_element?(view, "[data-testid=runs-filter-state] select[name=state]")
    assert has_element?(view, "[data-testid=runs-filter-by] select[name=by]")
    assert length(numbers(view)) == 2

    view |> filter_form() |> render_change(%{"state" => "failed"})
    assert_patch(view, @path <> "?state=failed")
    render_async(view)
    assert numbers(view) == ["##{failed.number}"]

    view |> filter_form() |> render_change(%{"state" => "failed", "by" => "schedule"})
    assert_patch(view, @path <> "?by=schedule&state=failed")
    render_async(view)
    assert numbers(view) == []

    view |> filter_form() |> render_change(%{"state" => "", "by" => ""})
    assert_patch(view, @path)
    render_async(view)
    assert length(numbers(view)) == 2

    view = open(ctx.conn, @path <> "?state=failed")
    assert numbers(view) == ["##{failed.number}"]
    assert has_element?(view, "[data-testid=runs-filter-state] option[selected][value=failed]")
  end

  test "How it ran keeps the memory runs or the durable ones, from the address too", ctx do
    durable = run(ctx)
    memory = run(ctx, %{mode: :memory})
    view = open(ctx.conn)

    assert has_element?(view, "[data-testid=runs-filter-mode] select[name=mode]")
    assert length(numbers(view)) == 2

    view |> filter_form() |> render_change(%{"mode" => "memory"})
    assert_patch(view, @path <> "?mode=memory")
    render_async(view)
    assert numbers(view) == ["##{memory.number}"]

    view |> filter_form() |> render_change(%{"mode" => "durable"})
    render_async(view)
    assert numbers(view) == ["##{durable.number}"]

    view = open(ctx.conn, @path <> "?mode=memory&workflow=#{ctx.digest.id}&range=month")
    assert numbers(view) == ["##{memory.number}"]
    assert has_element?(view, "[data-testid=runs-filter-mode] option[selected][value=memory]")
  end

  test "no time range is picked while the list is what goes on now, and picking one leaves it",
       ctx do
    for state <- ["running", "waiting"] do
      view = open(ctx.conn, @path <> "?range=week&state=#{state}")

      refute has_element?(view, "[data-testid=runs-range] [aria-pressed=true]")
      assert has_element?(view, "[data-testid=runs-tile-#{state}][aria-pressed=true]")

      view |> element("[data-testid=runs-range-week]") |> render_click()
      assert_patch(view, @path <> "?range=week")
      assert has_element?(view, "[data-testid=runs-range-week][aria-pressed=true]")

      view |> element("[data-testid=runs-tile-failed]") |> render_click()
      assert has_element?(view, "[data-testid=runs-range-week][aria-pressed=true]")
    end
  end

  test "the filters live in the address and Clear keeps the range", ctx do
    run(ctx)
    old = run(ctx, %{inserted_at: DateTime.add(DateTime.utc_now(), -3, :day), number: 48_214})

    view = open(ctx.conn, @path <> "?range=week&q=48,214")
    assert numbers(view) == ["#48,214"]

    assert numbers(view) == [
             "#" <> MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index.count(old.number)
           ]

    view |> element("[data-testid=runs-clear]") |> render_click()
    assert_patch(view, @path <> "?range=week")
    render_async(view)
    assert length(numbers(view)) == 2

    view |> filter_form() |> render_change(%{"q" => "digest"})
    assert_patch(view, @path <> "?q=digest&range=week")
    render_async(view)

    view |> element("[data-testid=runs-range-today]") |> render_click()
    assert_patch(view, @path <> "?q=digest&range=today")
    render_async(view)
    assert length(numbers(view)) == 1
    refute has_element?(view, "[data-testid=runs-range-24h]")

    view = open(ctx.conn, @path <> "?range=24h")
    assert render(view) =~ "wait for a person or are running come first, then the newest"
    assert has_element?(view, "[data-testid=runs-range-24h][aria-pressed=true]")
    assert render(view) =~ "in the last 24 hours across"
  end

  test "Project searches the projects the reader sees, and its pick is written into the address",
       ctx do
    run(ctx)
    ops = create_project!(%{name: "Ops"}, opts(ctx))
    view = open(log_in(build_conn_for_host(), ctx.admin))
    combobox = "#search-select-runs-table-project"

    assert has_element?(view, "[data-testid=runs-filter-project] [role=combobox]")
    refute has_element?(view, "select[name=project]")

    view |> element(combobox) |> render_hook("relation_focus", %{"filter" => "project"})

    assert view
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query("#{combobox}-list [role=option]")
           |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim())) == ["Content", "Ops"]

    view
    |> element(combobox)
    |> render_hook("relation_select", %{"filter" => "project", "id" => ops.id, "label" => "Ops"})

    assert_patch(view, @path <> "?project=#{ops.id}")
    render_async(view)
    render_async(view)
    assert numbers(view) == []

    view = open(ctx.conn, @path <> "?project=#{ctx.project.id}")
    assert length(numbers(view)) == 1
    assert has_element?(view, "#{combobox} input[role=combobox][value^=Content]")
  end

  test "a run that starts elsewhere arrives at the top, and one that fails turns its pill", ctx do
    run(ctx)
    view = open(ctx.conn)

    started = start_run!(%{workflow_id: ctx.digest.id}, opts(ctx))
    render_async(view)
    assert hd(numbers(view)) == "##{started.number}"
    assert has_element?(view, "[data-state=run]")

    started
    |> Ash.Changeset.for_update(:fail, %{error: "boom"})
    |> Ash.update!(authorize?: false, tenant: ctx.site.id)

    render_async(view)
    assert has_element?(view, "[data-state=fail]")
    refute has_element?(view, "[data-state=run]")
  end

  test "a deleted workflow's runs leave every open list, and the other workflows' runs stay",
       ctx do
    kept = start_run!(%{workflow_id: workflow(ctx, "Kept").id}, opts(ctx))
    run(ctx)
    run(ctx)
    master = open(ctx.conn)
    admin = open(log_in(build_conn_for_host(), ctx.admin))
    assert length(numbers(master)) == 3 and length(numbers(admin)) == 3

    :ok =
      ctx.digest
      |> Ash.Changeset.for_update(:archive, %{reason: "Done."}, opts(ctx))
      |> Ash.update!()
      |> MishkaAutomation.destroy_workflow(opts(ctx))

    render_async(master)
    render_async(admin)
    assert numbers(master) == ["##{kept.number}"]
    assert numbers(admin) == ["##{kept.number}"]
  end

  test "Pause live holds the changes and Resume applies them", ctx do
    run(ctx)
    view = open(ctx.conn)

    view |> element("[data-testid=page-live]") |> render_click()
    start_run!(%{workflow_id: ctx.digest.id}, opts(ctx))
    render(view)

    assert has_element?(view, "[data-testid=page-live-band]", "1 change waits")
    assert length(numbers(view)) == 1

    view |> element("[data-testid=page-live-band-resume]") |> render_click()
    render_async(view)
    assert length(numbers(view)) == 2
  end

  test "past the first page a new run waits behind the newer line, and Go to the top shows it",
       ctx do
    for _ <- 1..16, do: run(ctx)
    view = open(ctx.conn)
    view |> element("[data-role=gervaz-load-more]") |> render_click()
    render_async(view)
    assert length(numbers(view)) == 16

    :telemetry_test.attach_event_handlers(self(), [MishkaAutomationWeb.Live.newer_event()])
    started = start_run!(%{workflow_id: ctx.digest.id}, opts(ctx))
    assert_receive {[:mishka_cms, :automation_live, :newer_row], _ref, %{count: 1}, _meta}
    render_async(view)

    assert has_element?(view, "[data-testid=runs-table-newer]", "1 newer run")
    refute "##{started.number}" in numbers(view)

    view |> element("[data-testid=runs-table-newer-top]") |> render_click()
    render_async(view)
    refute has_element?(view, "[data-testid=runs-table-newer]")
    assert hd(numbers(view)) == "##{started.number}"
  end

  test "the head's Live button turns to Reconnecting while the socket is lost", ctx do
    view = open(ctx.conn)

    assert has_element?(view, "#page-live[phx-disconnected][phx-connected]")
    assert has_element?(view, "#page-live-off.hidden", "Reconnecting")
  end

  test "a master on All sites sees every site's runs with their site; a site's admin its own",
       ctx do
    run(ctx)
    other = create_site!(name: "shop")

    shop_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    shop_project =
      create_project!(%{name: "Shop"}, actor: shop_admin, tenant: other.id)

    shop = %{site: other, admin: shop_admin, project: shop_project}
    shop_flow = workflow(shop, "Restock")
    start_run!(%{workflow_id: shop_flow.id}, opts(shop))

    view = open(ctx.conn)
    assert length(numbers(view)) == 2
    assert has_element?(view, "[data-testid=run-site][data-role=site-label]", "shop")
    assert render(view) =~ "every workflow of every site"

    view = open(log_in(build_conn_for_host(), ctx.admin))
    assert numbers(view) == ["#1"]
    refute has_element?(view, "[data-testid=run-site]")
    assert render(view) =~ "every workflow on this site"
  end

  test "Export for today downloads the file at once, 30 days tells in a toast", ctx do
    run(ctx)
    view = open(log_in(build_conn_for_host(), ctx.admin))

    view
    |> form("[id^=export-form] form")
    |> render_submit(%{"form" => %{"range" => "today", "format" => "csv"}})

    assert render(view) =~ "The file with 1 run is ready."

    [src] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=runs-download]")
      |> LazyHTML.attribute("src")

    assert src =~ "/admin/dashboard/automation/runs/exports/"

    view
    |> form("[id^=export-form] form")
    |> render_submit(%{"form" => %{"range" => "month", "format" => "csv"}})

    assert render(view) =~ "The export was started. You get a link when it is ready."
  end

  test "Export opens with Steps and Cost on, and the file has both", ctx do
    run(ctx)
    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

    for user <- [ctx.admin, master] do
      view = open(log_in(build_conn_for_host(), user))
      view |> element("[data-testid=runs-header-export]") |> render_click()
      on = "[id^=export-form] input[name='form[columns][]'][checked]"

      for key <- ["steps", "cost"], do: assert(has_element?(view, "#{on}[value='#{key}']"))
      for key <- ["started_by", "io"], do: refute(has_element?(view, "#{on}[value='#{key}']"))

      view |> form("[id^=export-form] form") |> render_submit()
      assert render(view) =~ "The file with 1 run is ready."
    end

    for export <- Ash.read!(MishkaAutomation.RunExport, opts(ctx)) do
      [head | _lines] = String.split(export.body, "\n")
      assert head =~ "steps_done"
      assert head =~ "unpriced_calls"
    end
  end

  test "Export with no run says there is nothing to export and keeps no file", ctx do
    view = open(log_in(build_conn_for_host(), ctx.admin))

    view
    |> form("[id^=export-form] form")
    |> render_submit(%{"form" => %{"range" => "today", "format" => "csv"}})

    assert render(view) =~ "There is nothing to export."
    refute has_element?(view, "[data-testid=runs-download]")
    assert [] = Ash.read!(MishkaAutomation.RunExport, opts(ctx))
  end

  test "the head draws its Export and All workflows as the page's own header parts", ctx do
    keys =
      "automation.runs"
      |> MishkaCmsCoreWeb.Live.Admin.PageParts.all(:header_action, %{
        actor: ctx.admin,
        site_id: ctx.site.id
      })
      |> Enum.map(& &1.key)

    assert keys == ["export", "all_workflows"]

    view = open(log_in(build_conn_for_host(), ctx.admin))
    refute has_element?(view, "[data-testid=runs-export]")

    view |> element("[data-testid=runs-header-export]") |> render_click()
    assert_push_event(view, "gervaz:exec-js", %{target: "export-window"})

    assert {:error, {:live_redirect, %{to: "/admin/dashboard/automation/workflows"}}} =
             view |> element("[data-testid=runs-header-all_workflows]") |> render_click()
  end

  test "only its maker downloads the file", ctx do
    run(ctx)
    export = MishkaAutomation.make_run_export!(%{range: :today}, opts(ctx))
    path = MishkaAutomationWeb.Routes.export_path(export.id)

    conn = build_conn_for_host() |> log_in(ctx.admin) |> get(path)
    assert response(conn, 200) == export.body
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "runs-today-"

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    assert_error_sent(404, fn ->
      build_conn_for_host() |> log_in(stranger) |> get(path)
    end)
  end
end
