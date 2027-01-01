# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.OverviewPageTest do
  @moduledoc """
  The Overview (#27, board 2): each real number is the one its page reads, and opens that page
  filtered; a site admin, a master in one site and a master on All sites each read their own; one
  site never sees another's; a run or a card that changes shows live; an empty site reads zeros;
  and the page costs a fixed number of queries whatever the number of workflows.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node; the engine's processes share
  # the sandbox.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.LevelChange
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Page.Lanes
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index
  alias MishkaAutomationWeb.Overview.{Page, Parts}
  alias MishkaAutomationWeb.Trust.Page, as: TrustPage
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @path "/admin/dashboard/automation"

  setup :serve_localhost!
  setup :automation_site

  defp draft(name, steps) do
    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"]))
    }
  end

  defp wait_step(id),
    do: %{"id" => id, "type" => "delay", "name" => "Wait a bit", "settings" => %{"seconds" => 5}}

  defp ask_step(id),
    do: %{
      "id" => id,
      "type" => "approval",
      "name" => "Approve the post",
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

  defp workflow!(ctx, name, steps \\ [wait_step("wait")], project \\ nil) do
    %{project_id: (project || ctx.project).id, draft: draft(name, steps)}
    |> published_workflow!(opts(ctx))
  end

  defp run!(ctx, workflow, changes) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    Ash.Seed.update!(run, Map.merge(%{steps_total: 1, steps_done: 1}, changes))
  end

  # A run that stops at its approval step: a decision card on the reader's deck.
  defp asking!(ctx, name) do
    workflow = workflow!(ctx, name, [ask_step("ask")])
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    workflow
  end

  defp open(user, path \\ @path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
    render_async(view)
    view
  end

  defp value(view, testid) do
    view
    |> element("[data-testid=#{testid}] [data-role=value]")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  defp failed_note(view) do
    view
    |> element("[data-testid=overview-band-failed] [data-role=note]")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
    |> String.trim()
  end

  defp href(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> LazyHTML.attribute("href")
    |> List.first()
  end

  defp all(view, selector, attribute) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(attribute)
  end

  defp click_ops(view, testid) do
    [click] = all(view, "[data-testid=#{testid}]", "phx-click")
    JSON.decode!(click)
  end

  # A table renamed inside the test's transaction: every read of it fails until it is named back,
  # and the rollback at the end of the test undoes both.
  defp rename!(from, to) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    Ecto.Adapters.SQL.query!(repo, "ALTER TABLE #{from} RENAME TO #{to}")
  end

  defp lanes_query(user) do
    Workflow
    |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, actor: user, tenant: user.site_id)
  end

  defp squares(user) do
    {:ok, squares} = Page.squares(user)
    squares
  end

  defp floor_counts(user) do
    user
    |> squares()
    |> Page.state_counts()
    |> Map.new(fn {state, count} -> {to_string(state), count} end)
  end

  describe "each number is its page's" do
    setup ctx do
      healthy = workflow!(ctx, "Weekly digest")
      failing = workflow!(ctx, "Restock shelves")
      draft = create_workflow!(%{project_id: ctx.project.id, name: "Idea"}, opts(ctx))
      waiting = asking!(ctx, "Publish a post")

      run!(ctx, healthy, %{state: :succeeded})
      run!(ctx, healthy, %{state: :succeeded, asked: true})
      run!(ctx, failing, %{state: :failed})

      %{healthy: healthy, failing: failing, draft: draft, waiting: waiting}
    end

    test "a person sees the numbers, blocks and buttons of the pages they may open, and nothing else",
         ctx do
      person =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      view = open(person)

      assert has_element?(view, "[data-testid=overview-band-waiting]")
      assert has_element?(view, "[data-testid='overview-opened-automation.decisions']")
      refute has_element?(view, "[data-testid='overview-opened-automation.workflows']")

      for hidden <- [
            "home-new-workflow",
            "home-templates",
            "home-control-room",
            "overview-band-workflows",
            "overview-band-today",
            "overview-band-spend",
            "overview-floor",
            "overview-pulse",
            "overview-ladder",
            "overview-fuel",
            "overview-bots"
          ],
          do: refute(has_element?(view, "[data-testid=#{hidden}]"), hidden)

      assert [:waiting] = Page.reads(person)
    end

    # They read the workflows of the projects they have a role in, here none. The month's spend is the
    # site's one budget: whoever reads workflows or runs reads it (`MishkaAutomation.Usage.readers/0`).
    test "a person of no project reads zeros, and the site's spend", ctx do
      person =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      view = open(person)

      for number <- ~w(workflows running waiting today failed) do
        assert value(view, "overview-band-#{number}") == "0", number
      end

      assert value(open(ctx.admin), "overview-band-workflows") == "4"
      assert MishkaAutomation.Spend.Page.reads?(person)
      assert value(view, "overview-band-spend") == value(open(ctx.admin), "overview-band-spend")

      assert {:ok, %{asks: 0, dropped: 0, by_checks: 0}} = Page.fetch(:trust, person)
      assert {:ok, []} = Page.squares(person)
      assert {:ok, []} = Page.lanes(person)
      assert {:ok, bars} = Page.pulse(person, "7d")
      assert Enum.all?(bars, &(&1.total == 0))
    end

    test "a person who may open one page of settings gets its link and no number", ctx do
      person =
        create_user_with_permissions!(["admin:dashboard:automation:settings"],
          site_id: ctx.site.id
        )

      view = open(person)

      assert has_element?(view, "[data-testid='overview-opened-automation.settings']")
      refute has_element?(view, "[data-testid=overview-band]")
      refute has_element?(view, "[data-testid=home-new-workflow]")
    end

    test "the floor's chips and ladder are the Workflows list's and Trust's", ctx do
      assert floor_counts(ctx.admin) == Lanes.state_counts(lanes_query(ctx.admin))

      assert Page.level_counts(squares(ctx.admin)) == TrustPage.ladder(ctx.admin)

      assert %{"healthy" => 1, "failing" => 1, "waiting" => 1, "draft" => 1} =
               floor_counts(ctx.admin)
    end

    test "the band's runs are the Runs page's tiles, the cards the deck's", ctx do
      tiles = RunList.tiles(ctx.admin, range: "today")
      read = Page.read(ctx.admin)

      for key <- [:running, :total, :failed, :failed_workflows, :well, :asked],
          do: assert(read.runs[key] == tiles[key], "#{key}")

      assert read.runs.asked == 1
      assert read.runs.failed == 1

      {:ok, deck} = MishkaAutomation.deck_waiting(opts(ctx))
      assert read.waiting.count == length(deck)
      assert [%{title: _title, from: from}] = read.waiting.cards
      assert from =~ "Publish a post"

      assert read.trust.asks == TrustPage.request_count(ctx.admin)
    end

    test "a workflow that failed before today is no failure of today, and the tile says it still fails",
         ctx do
      before = DateTime.add(DateTime.utc_now(), -3, :day)

      for run <- MishkaAutomation.list_runs!(opts(ctx)), run.state == :failed do
        Ash.Seed.update!(run, %{started_at: before, finished_at: before, inserted_at: before})
      end

      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      for user <- [ctx.admin, master] do
        view = open(user)
        assert value(view, "overview-band-failed") == "0"
        assert failed_note(view) == "1 workflow still failing"
        assert has_element?(view, "[data-testid=overview-band-failed]", "Failed today")
        refute has_element?(view, "[data-testid=overview-band-failed]", "Failing")
      end
    end

    test "the page draws them, each a link to its page filtered as it counts", ctx do
      view = open(ctx.admin)

      assert value(view, "overview-band-workflows") == "4"
      assert value(view, "overview-band-failed") == "1"
      assert failed_note(view) == "In 1 workflow, 1 still failing"
      assert value(view, "overview-band-waiting") == "1"
      assert value(view, "overview-pulse-asked") == "1"
      assert value(view, "overview-pulse-well") == "66.7%"
      # The card counts no bot, so it says of no site that it has none.
      assert has_element?(view, "[data-testid=overview-bots-none]", "not listed here yet")

      assert has_element?(
               view,
               ~s([data-testid=overview-bots-open][href="/admin/dashboard/automation/bots"])
             )

      assert href(view, "overview-band-workflows") == "/admin/dashboard/automation/workflows"

      assert href(view, "overview-band-failed") ==
               "/admin/dashboard/automation/runs?state=failed&range=today"

      assert href(view, "overview-band-running") ==
               "/admin/dashboard/automation/runs?state=running"

      assert href(view, "overview-band-waiting") == "/admin/dashboard/automation/decisions"

      assert href(view, "overview-pulse-asked") ==
               "/admin/dashboard/automation/runs?state=asked&range=24h"

      assert href(view, "overview-ladder-1") ==
               "/admin/dashboard/automation/workflows?level=1"

      assert href(view, "overview-failing") ==
               "/admin/dashboard/automation/workflows/#{ctx.failing.id}"

      assert has_element?(
               view,
               "[data-testid=overview-floor-state-failing] [data-role=count]",
               "1"
             )

      assert has_element?(view, "[data-testid=overview-waiting-card]", "Publish a post")

      # The lanes are the Workflows list's first rows, failing first.
      assert [first | _rest] =
               view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-testid=overview-lane]")
               |> Enum.map(&(&1 |> LazyHTML.attribute("data-state") |> List.first()))

      assert first == "failing"
    end

    test "the pulse counts today's runs in this hour's bar", ctx do
      {:ok, bars} = Page.pulse(ctx.admin, "24h")
      assert length(bars) == 24
      assert %{now?: true, ok: 1, asked: 1, failed: 1} = List.last(bars)

      {:ok, week} = Page.pulse(ctx.admin, "7d")
      assert length(week) == 28
      assert Enum.sum_by(week, & &1.failed) == 1
    end

    # Only English is among the languages a test has, so this holds the words, not a second language.
    test "the month and the days under the bars are written by the calendar of the language",
         ctx do
      {:ok, bars} = Page.pulse(ctx.admin, "7d")
      monday = Enum.map(bars, &%{&1 | at: ~U[2027-03-01 06:00:00Z], now?: false})

      html = render_component(&Parts.pulse/1, pulse: "7d", bars: monday)
      assert unmarked(html) =~ "Mon 06:00: "
      assert Index.month_name(~D[2027-03-01]) == "March"
    end

    test "each day's name stands over as many columns as the day has bars", _ctx do
      {:ok, first, 0} = DateTime.from_iso8601("2027-02-22T18:00:00Z")

      bars =
        for n <- 0..27 do
          at = DateTime.add(first, n * 6, :hour)
          %{at: at, ok: 1, asked: 0, warned: 0, failed: 0, total: 1, now?: n == 27}
        end

      days =
        render_component(&Parts.pulse/1, pulse: "7d", bars: bars)
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=overview-pulse-days] > span")

      named = Enum.map(days, &(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
      assert named == ["", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "today"]

      assert LazyHTML.attribute(days, "style") ==
               Enum.map([1, 4, 4, 4, 4, 4, 4, 3], &"grid-column: span #{&1}")
    end

    test "the three numbers under the bars count the runs the bars draw, in either span", ctx do
      start = RunList.since("24h", DateTime.utc_now(), RunList.zone(ctx.site.id))
      run!(ctx, ctx.failing, %{state: :failed, inserted_at: start})
      run!(ctx, ctx.healthy, %{state: :succeeded, asked: true, inserted_at: start})
      # None of these ended for real, so none is in the share.
      run!(ctx, ctx.healthy, %{state: :succeeded, sandbox: true})
      run!(ctx, ctx.healthy, %{state: :running})
      run!(ctx, ctx.healthy, %{state: :cancelled})

      for span <- ["24h", "7d"] do
        {:ok, %{bars: bars, runs: runs}} = Page.fetch(:pulse, ctx.admin, span)
        assert runs.failed == Enum.sum_by(bars, & &1.failed), span
        assert runs.asked == Enum.sum_by(bars, & &1.asked), span
        assert runs.failed == 2
        assert_in_delta runs.well_share, 3 / 5, 0.001
      end

      # One that ended well today, beside today's sandbox, running and cancelled ones.
      run!(ctx, ctx.healthy, %{state: :succeeded})
      today = RunList.run_counts(ctx.admin, "today")
      assert today.well_share > today.well / today.total

      view = open(ctx.admin)
      assert value(view, "overview-pulse-asked") == "2"
      # The tile of today counts its share as the pulse does: of the runs that ended.
      assert has_element?(
               view,
               "[data-testid=overview-band-today]",
               words("#{Parts.share(today.well_share)} of the ended finished well")
             )

      assert has_element?(view, "[data-testid=overview-pulse-failed] [data-role=window]", "24 h")

      assert href(view, "overview-pulse-failed") ==
               "/admin/dashboard/automation/runs?state=failed&range=24h"
    end

    test "a state chip lights its state: the floor draws only those squares, in the address",
         ctx do
      view = open(ctx.admin)

      assert ["push", %{"event" => "light", "value" => %{"state" => "failing"}}] in click_ops(
               view,
               "overview-floor-state-failing"
             )

      assert ["set_attr", %{"attr" => ["aria-pressed", "true"]}] in click_ops(
               view,
               "overview-floor-state-failing"
             )

      squares = all(view, "[data-testid=overview-floor-groups] [data-role=square]", "data-state")
      assert Enum.sort(squares) == ~w(draft failing healthy waiting)

      view |> element("[data-testid=overview-floor-state-failing]") |> render_click()
      assert_patch(view, @path <> "?state=failing")

      squares = all(view, "[data-testid=overview-floor-groups] [data-role=square]", "data-state")
      assert squares == ["failing"]
      assert all(view, "[data-testid=overview-floor]", "data-lit") == ["failing"]

      assert has_element?(
               view,
               "[data-testid=overview-floor-state-healthy] [data-role=count]",
               "1"
             )

      view |> element("[data-testid=overview-floor-state-all]") |> render_click()
      assert_patch(view, @path)

      squares = all(view, "[data-testid=overview-floor-groups] [data-role=square]", "data-state")
      assert Enum.sort(squares) == ~w(draft failing healthy waiting)
    end

    test "the address lights a state when the page opens, the grouping and the span stay in it",
         ctx do
      view = open(ctx.admin, @path <> "?state=failing")

      assert all(view, "[data-testid=overview-floor]", "data-lit") == ["failing"]
      assert all(view, "[data-testid=overview-floor-state-failing]", "aria-pressed") == ["true"]
      assert all(view, "[data-testid=overview-floor-state-all]", "aria-pressed") == ["false"]

      view |> element("[data-testid=overview-floor-by-level]") |> render_click()
      assert_patch(view, @path <> "?floor=level&state=failing")

      assert all(view, "[data-testid=overview-floor-group]", "data-testid") == [
               "overview-floor-group"
             ]

      assert has_element?(view, "[data-testid=overview-floor-group]", words("1 failing"))

      view |> element("[data-testid=overview-pulse-span-7d]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=overview-pulse-sub]", words("last 7 days"))

      assert has_element?(
               view,
               "[data-testid=overview-pulse-well] [data-role=window]",
               words("7 days")
             )

      assert unmarked(href(view, "overview-pulse-failed")) ==
               "/admin/dashboard/automation/runs?state=failed&range=week"
    end
  end

  describe "a block that cannot be read" do
    setup ctx do
      workflow!(ctx, "Restock shelves")
      :ok
    end

    test "shows its own error with Try again, which reads only that block again", ctx do
      ref = watch_telemetry([Index.read_failed_event()])
      rename!("mishka_automation_projects", "mishka_automation_projects_gone")

      log = capture_log(fn -> send(self(), {:view, open(ctx.admin)}) end)
      assert_received {:view, view}
      assert log =~ "The Overview could not read its floor"

      assert_received {_event, ^ref, %{count: 1}, %{part: :floor}}
      assert has_element?(view, "[data-testid=overview-floor-error]", "could not be read")
      assert has_element?(view, "[data-testid=overview-lanes-error]")
      refute has_element?(view, "[data-testid=overview-floor-loading]")
      refute has_element?(view, "[data-testid=overview-lanes-loading]")
      # The order of the cards asks for the person's roles, which are held in projects.
      assert has_element?(view, "[data-testid=overview-waiting-error]")
      assert has_element?(view, "[data-testid=overview-pulse-bars]")

      rename!("mishka_automation_projects_gone", "mishka_automation_projects")

      view |> element("[data-testid=overview-floor-retry]") |> render_click()
      render_async(view)

      refute has_element?(view, "[data-testid=overview-floor-error]")
      assert has_element?(view, "[data-testid=overview-floor-groups]")
      assert has_element?(view, "[data-testid=overview-band-error]")
      assert has_element?(view, "[data-testid=overview-lanes-error]")

      view |> element("[data-testid=overview-lanes-retry]") |> render_click()
      render_async(view)

      refute has_element?(view, "[data-testid=overview-lanes-error]")
      assert has_element?(view, "[data-testid=overview-lane]", "Restock shelves")
    end
  end

  describe "another extension's block" do
    test "shows under the ladder with the page's context, for a site admin and a master", ctx do
      :ok = plug_in(PageParts.event(), OutsideShop.Blocks)
      block = "[data-testid=overview-blocks] [data-testid=outside-shop-stock]"
      master = create_user_with_permissions!(["*"])

      assert has_element?(open(ctx.admin), block <> "[data-site='#{ctx.site.id}']", "2 products")
      assert has_element?(open(master), block, "2 products")
    end

    test "draws nothing when no extension adds one", ctx do
      refute has_element?(open(ctx.admin), "[data-testid=overview-blocks]")
    end
  end

  test "the page costs the same queries for two workflows as for six", ctx do
    for name <- ["One", "Two"], do: workflow!(ctx, name)
    {_read, few} = queries(fn -> Page.read(ctx.admin) end)

    for name <- ["Three", "Four", "Five", "Six"], do: workflow!(ctx, name)
    {_read, many} = queries(fn -> Page.read(ctx.admin) end)

    assert length(few) == length(many)
    assert length(many) <= 17
  end

  test "an empty site reads zeros and says nothing waits", ctx do
    view = open(ctx.admin)

    assert value(view, "overview-band-workflows") == "0"
    assert value(view, "overview-band-today") == "0"
    assert has_element?(view, "[data-testid=overview-waiting-empty]", "Nothing waits for you")
    assert has_element?(view, "[data-testid=overview-floor-empty]")
    lanes = view |> element("[data-testid=overview-lanes]") |> render()
    assert lanes =~ "Lanes that need you first"
    assert lanes =~ "No workflow yet"
    # On a phone the table is hidden: the empty card is not.
    refute lanes =~ "max-[640px]:hidden"
    refute lanes =~ "Last 20 runs"
    refute has_element?(view, "[data-testid=overview-lanes-all]")
    refute has_element?(view, "[data-testid=overview-failing]")
  end

  describe "whose workflows" do
    setup ctx do
      other = create_site!(name: "elsewhere")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      other_project = create_project!(%{name: "Shop"}, actor: other_admin, tenant: other.id)
      workflow!(ctx, "Ours")

      %{project_id: other_project.id, draft: draft("Theirs", [wait_step("wait")])}
      |> published_workflow!(actor: other_admin, tenant: other.id)
      |> then(&run!(%{site: other, admin: other_admin}, &1, %{state: :failed}))

      %{other: other, other_admin: other_admin}
    end

    test "a site admin reads only their site", ctx do
      view = open(ctx.admin)

      assert value(view, "overview-band-workflows") == "1"
      assert value(view, "overview-band-failed") == "0"
      refute render(view) =~ "Theirs"
    end

    test "a master reads every site on All sites, and one once it is picked", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      view = open(master)
      assert value(view, "overview-band-workflows") == "2"
      assert value(view, "overview-band-failed") == "1"
      assert has_element?(view, "[data-testid=overview-floor-by-site]")
      assert has_element?(view, "[data-testid=overview-head-sub]", "on ")

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      view = open(master)
      assert value(view, "overview-band-workflows") == "1"
      assert value(view, "overview-band-failed") == "0"
      refute has_element?(view, "[data-testid=overview-floor-by-site]")
    end
  end

  test "a project renamed shows on the floor without a reload", ctx do
    workflow!(ctx, "Restock shelves")
    view = open(ctx.admin)
    ref = watch_telemetry([Index.read_event()])

    MishkaAutomation.update_project!(ctx.project, %{name: "Warehouse"}, opts(ctx))

    assert_receive {_event, ^ref, _measurements, _metadata}
    assert render(view) =~ "Warehouse"
  end

  test "a run that fails and a card that opens show live", ctx do
    workflow = workflow!(ctx, "Restock shelves")
    view = open(ctx.admin)
    assert value(view, "overview-band-failed") == "0"

    ref = watch_telemetry([Index.read_event()])

    workflow
    |> then(&start_run!(%{workflow_id: &1.id}, opts(ctx)))
    |> Ash.Changeset.for_update(:fail, %{error: "boom"})
    |> Ash.update!(authorize?: false, tenant: ctx.site.id)

    assert_receive {_event, ^ref, %{failed: 1}, _metadata}

    assert value(view, "overview-band-failed") == "1"
    assert has_element?(view, "[data-testid=overview-failing]", "Restock shelves")

    asking!(ctx, "Publish a post")
    assert_receive {_event, ^ref, %{waiting: 1}, _metadata}

    assert value(view, "overview-band-waiting") == "1"
    assert has_element?(view, "[data-testid=overview-waiting-card]", "Publish a post")
  end

  test "a runner reads the number of the cards they may answer, and none where the number is the site's",
       ctx do
    for name <- ["For a publisher", "For a runner"], do: asking!(ctx, name)

    MishkaAutomation.Wait
    |> Ash.Query.filter(
      kind == :decision and state == :open and run.workflow.name == "For a runner"
    )
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{asked: ["role:runner"]})

    area = Enum.map(~w(overview decision), &"admin:dashboard:automation:#{&1}")

    [answers, only_starts] =
      for may_answer <- [true, false] do
        person = create_user_with_permissions!(area, site_id: ctx.site.id)

        Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
          site_id: ctx.site.id,
          project_id: ctx.project.id,
          user_id: person.id,
          role: :runner,
          may_answer: may_answer
        })

        person
      end

    for {person, own} <- [{ctx.admin, "2"}, {answers, "1"}, {only_starts, "0"}] do
      assert value(open(person), "overview-band-waiting") == own
    end

    decisions = "/admin/dashboard/automation/decisions"
    assert has_element?(open(answers, decisions), "[data-testid=deck-tab-count]", "1")
    refute has_element?(open(answers), "[data-testid=thumb-decisions-count]")
  end

  describe "the waiting note" do
    defp waits(ctx) do
      MishkaAutomation.Wait
      |> Ash.Query.filter(kind == :decision and state == :open)
      |> Ash.Query.sort(inserted_at: :asc, id: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    defp note(view, testid), do: said(view, testid, "note")
    defp from(view), do: unmarked(said(view, "overview-band-waiting", "from"))

    defp said(view, testid, role) do
      view
      |> element("[data-testid=#{testid}] [data-role=#{role}]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()
    end

    # A card no run asked: a request to raise a workflow.
    defp outside!(ctx, workflow, title) do
      MishkaAutomation.Wait
      |> Ash.Changeset.for_create(
        :open_level,
        %{workflow_id: workflow.id, decision: %{"kind" => "approval"}, title: title},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()
    end

    test "says the soonest end of every card waiting, the one the Runs tile says", ctx do
      for name <- ~w(One Two Three Four Five), do: asking!(ctx, "Publish #{name}")
      now = DateTime.utc_now()
      soonest = DateTime.add(now, 54 * 60 + 30)

      # Three were given to the reader and stand first, so neither the soonest nor the one with no end is shown.
      [endless, second, third, fourth, last] = waits(ctx)
      Ash.Seed.update!(endless, %{until: nil})
      Ash.Seed.update!(second, %{until: DateTime.add(now, 2, :hour), given_to_id: ctx.admin.id})
      Ash.Seed.update!(third, %{until: DateTime.add(now, 3, :hour), given_to_id: ctx.admin.id})
      Ash.Seed.update!(fourth, %{until: DateTime.add(now, 4, :hour), given_to_id: ctx.admin.id})
      Ash.Seed.update!(last, %{until: soonest})

      read = Page.read(ctx.admin)
      tiles = RunList.tiles(ctx.admin, range: "today")

      assert Enum.map(read.waiting.cards, & &1.id) == [second.id, third.id, fourth.id]
      assert read.waiting.count == tiles.waiting
      assert DateTime.compare(read.waiting.soonest_until, soonest) == :eq
      assert read.waiting.soonest_until == tiles.soonest_until

      assert unmarked(note(open(ctx.admin), "overview-band-waiting")) == "Soonest: 54 min left"

      runs = open(ctx.admin, "/admin/dashboard/automation/runs")
      render_async(runs)
      assert has_element?(runs, "[data-testid=runs-tile-waiting]", words("54 min left"))

      assert has_element?(
               runs,
               "[data-testid=runs-tile-waiting]",
               words("Runs waiting for a person")
             )

      assert has_element?(
               open(ctx.admin),
               "[data-testid=overview-band-waiting]",
               words("Cards waiting")
             )
    end

    test "says from how many runs the cards come and how many no run asked", ctx do
      workflow = asking!(ctx, "Publish a post")
      assert from(open(ctx.admin)) == "From 1 run"

      for title <- ["Raise it", "Raise it again"], do: outside!(ctx, workflow, title)

      read = Page.read(ctx.admin).waiting
      assert %{count: 3, runs: 1, outside: 2} = read
      assert from(open(ctx.admin)) == "From 1 run, 2 asked outside a run"

      asking!(ctx, "Publish a page")
      assert from(open(ctx.admin)) == "From 2 runs, 2 asked outside a run"
      runs = open(ctx.admin, "/admin/dashboard/automation/runs")
      render_async(runs)
      assert has_element?(runs, "[data-testid=runs-tile-waiting-value]", "2")
    end

    test "says when no card waiting is of a run, and nothing when none waits", ctx do
      refute has_element?(open(ctx.admin), "[data-testid=overview-band-waiting] [data-role=from]")

      outside!(ctx, workflow!(ctx, "Restock shelves"), "Raise it")
      assert from(open(ctx.admin)) == "None of them from a run"
    end

    test "says no end time only when no card waiting has one", ctx do
      asking!(ctx, "Publish a post")
      for wait <- waits(ctx), do: Ash.Seed.update!(wait, %{until: nil})

      assert Page.read(ctx.admin).waiting.soonest_until == nil
      assert note(open(ctx.admin), "overview-band-waiting") == "No end time"
    end
  end

  describe "the trust note's drops" do
    defp ledger!(ctx, workflow, changes) do
      Ash.Seed.seed!(
        LevelChange,
        Map.merge(
          %{site_id: ctx.site.id, workflow_id: workflow.id, kind: :dropped, from: 2, level: 1},
          changes
        )
      )
    end

    defp entries(view) do
      view
      |> settled()
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#trust-history [data-testid=trust-history-what]")
      |> Enum.count()
    end

    test "the number opens the ledger kept to exactly what it counts", ctx do
      workflow = workflow!(ctx, "Restock shelves")
      ledger!(ctx, workflow, %{reason: "Its raise ended"})
      ledger!(ctx, workflow, %{by_id: ctx.admin.id, reason: "Quiet week"})
      ledger!(ctx, workflow, %{inserted_at: DateTime.add(DateTime.utc_now(), -40, :day)})

      view = open(ctx.admin)
      assert view |> element("[data-testid=overview-ladder-dropped]") |> render() =~ "1 dropped"

      trust = open(ctx.admin, href(view, "overview-ladder-dropped"))
      assert entries(trust) == 1
      assert has_element?(trust, "#trust-history", "Its raise ended")

      assert has_element?(
               trust,
               "[data-testid=trust-history-kept]",
               "Only the levels that dropped by themselves today."
             )

      every = open(ctx.admin, href(trust, "trust-history-every"))
      assert entries(every) == 3
      refute has_element?(every, "[data-testid=trust-history-kept]")
    end
  end

  describe "the failing callout" do
    defp failing_lane(ctx, at),
      do: %{
        site_id: ctx.site.id,
        latest_run: %{current_step_name: "Check the code"},
        recent_runs: [%{state: :failed, inserted_at: at}]
      }

    test "says when the failing began in the site's time zone, and the day when not today",
         ctx do
      site_zone!(ctx, "Asia/Kolkata")

      now = ~U[2026-12-08 10:00:00Z]

      assert unmarked(Page.failing_line(failing_lane(ctx, ~U[2026-12-08 04:00:00Z]), nil, now)) =~
               "Failing since 09:30."

      assert unmarked(Page.failing_line(failing_lane(ctx, ~U[2026-12-07 13:08:00Z]), nil, now)) =~
               "Failing since yesterday at 18:38."

      assert unmarked(Page.failing_line(failing_lane(ctx, ~U[2026-12-05 13:08:00Z]), nil, now)) =~
               "Failing since Dec 5 at 18:38."
    end

    test "says the level dropped only when the ledger has that drop since the failing began",
         ctx do
      workflow = workflow!(ctx, "Restock shelves")
      run = run!(ctx, workflow, %{state: :failed})
      before = DateTime.add(run.inserted_at, -1, :hour)

      ledger!(ctx, workflow, %{from: 3, level: 2, inserted_at: before})
      ledger!(ctx, workflow, %{by_id: ctx.admin.id})
      read = Page.read(ctx.admin)
      assert read.drop == nil
      refute unmarked(Page.failing_line(hd(read.lanes), read.drop)) =~ "dropped"

      ledger!(ctx, workflow, %{})
      read = Page.read(ctx.admin)
      assert %{from: 2, level: 1} = read.drop

      view = open(ctx.admin)

      assert has_element?(
               view,
               "[data-testid=overview-failing]",
               words("It dropped from level 2 to level 1 by itself.")
             )
    end
  end

  test "Templates and New workflow open their pages", ctx do
    view = open(ctx.admin)

    assert href(view, "home-templates") == "/admin/dashboard/automation/templates"
    assert href(view, "home-new-workflow") == "/admin/dashboard/automation/workflows?new=1"
  end
end
