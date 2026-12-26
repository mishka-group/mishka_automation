# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TrustPageTest do
  @moduledoc """
  Autonomy levels (#168), one page: the ladder counts the workflows on each level and the requests
  to climb each step; Requests says where they stand now (ready, needs checks, needs runs, closing
  soon), each a link that keeps the list to it, lists them 20 at a time, the ready ones first,
  live, and a row opens its panel beside the list (what we measured, your checklist, Raise and
  Refuse with Undo, Show details); History counts the last 30 days live, is kept by kind and found
  by words, and exported in the background; How levels work shows this month's calls of each kind;
  Never allowed adds a rule from installed step types and lifts it from its drawer. `?tab=`
  scrolls to its part, so old links still land. A site admin reads their site, a master on All
  sites every site with its name, a master with one site picked that site.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{LevelChange, People, PlainWords, Repo, Scope, Wait, Workflow}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @path "/admin/dashboard/automation/trust"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    %{admin: admin, workflow: workflow, opts: [actor: admin, tenant: site.id]}
  end

  defp earned!(workflow, first \\ 1) do
    for number <- first..(first + Trust.rule(nil).runs - 1) do
      Repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
        VALUES ($1, $2, 'succeeded', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
        """,
        [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), number]
      )
    end

    workflow
  end

  defp ask!(workflow, admin, reason \\ "Weeks without a wrong action") do
    fresh = Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false)
    {:ok, _asked} = Scope.update(fresh, :ask_level, %{to_id: admin.id, reason: reason}, admin)
    request(workflow)
  end

  defp request(workflow) do
    Wait
    |> Ash.Query.filter(workflow_id == ^workflow.id and purpose == :level)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
    |> List.first()
  end

  defp record_all!(card, person) do
    card =
      Enum.reduce(Trust.person_lines() -- ["expiry"], card, fn line, card ->
        {:ok, put} =
          Scope.update(card, :put_evidence, %{line: line, text: "Seen on run #12."}, person)

        put
      end)

    until = DateTime.add(DateTime.utc_now(), 30, :day)
    {:ok, put} = Scope.update(card, :put_evidence, %{line: "expiry", until: until}, person)
    put
  end

  defp refuse!(card, person) do
    answer = %{"answer" => "rejected", "note" => "Not yet", "reason_kind" => "other"}
    {:ok, refused} = Scope.update(card, :answer, %{answer: answer}, person)
    refused
  end

  defp lower!(workflow, person, reason \\ "Quiet week") do
    fresh = Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false)
    {:ok, lowered} = Scope.update(fresh, :lower_level, %{level: 1, reason: reason}, person)
    lowered
  end

  defp level(workflow),
    do: Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false).level

  defp ledger(workflow) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind != :created)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
  end

  defp seed_change!(workflow, reason) do
    Ash.Seed.seed!(LevelChange, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      workflow_name: workflow.name,
      kind: :dropped,
      level: 1,
      from: 2,
      reason: reason
    })
  end

  defp rename!(from, to) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    Ecto.Adapters.SQL.query!(repo, "ALTER TABLE #{from} RENAME TO #{to}")
  end

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  # The rows a filter keeps, then the chips' counts: the table counts them in a read it starts
  # once its rows are in, which the second `render_async/1` waits for.
  defp drawn(view) do
    render_async(view)
    render_async(view)
  end

  # Four requests: "Nightly check" needs checks, "Ready one" is ready, "Few runs" needs runs (all
  # three from level 2), and "Starter" needs runs from level 1.
  defp four_requests!(ctx) do
    ctx.workflow |> earned!() |> ask!(ctx.admin)
    ready = ctx |> another!("Ready one") |> earned!(1000) |> ask!(ctx.admin)
    record_all!(ready, ctx.admin)
    seed_card!(another!(ctx, "Few runs"), "Not enough yet")
    seed_card!(another!(ctx, "Starter"), "From one", [], %{"from" => 1, "to" => 2})
  end

  defp pressed(view, testid, count),
    do: has_element?(view, "[data-testid=#{testid}][aria-pressed=true][data-count='#{count}']")

  defp names(view),
    do: view |> texts("#trust-requests [data-testid=trust-request-name]") |> Enum.sort()

  # Every change a write broadcast is in the page's mailbox once the write returns. The first
  # render is answered after the page heard them all, the second after it ran the reads they held
  # (`LivePage.soon/2` sends itself one message for them), and `render_async/1` waits for those
  # reads. A write's broadcasts can reach the page in more than one batch, so waiting for the
  # first settled event is not enough.
  defp settle(view) do
    render(view)
    render(view)
    render_async(view)
    view
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  defp attr_of(view, selector, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
  end

  defp raiser!(site),
    do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

  defp open_panel(view) do
    view
    |> element("#trust-requests [data-role=gervaz-row-button]")
    |> render_click()

    render_async(view)
    view
  end

  defp another!(ctx, name) do
    published_workflow!(
      name: name,
      project_id: ctx.workflow.project_id,
      draft: trigger_draft(%{"type" => "manual"}),
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  # A level card seeded with no notice, for paging: `evidence` names the lines on record, `move`
  # replaces its move from level 2 to 3.
  defp seed_card!(workflow, reason, evidence \\ %{}, move \\ %{}) do
    Ash.Seed.seed!(Wait, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      step_id: "level",
      kind: :decision,
      purpose: :level,
      state: :open,
      card_class: "level",
      decision:
        Map.merge(
          %{
            "from" => 2,
            "to" => 3,
            "asked_by" => "Lena Fischer",
            "prompt" => reason,
            "evidence" => Map.new(evidence, &{&1, %{"text" => "On record."}})
          },
          move
        )
    })
  end

  describe "the head and the tabs" do
    test "the tiles count the site's workflows by level, each a link to them; archived left out",
         ctx do
      view = open(as(ctx.admin))

      assert has_element?(view, "h1", "Autonomy levels")
      assert has_element?(view, "[data-testid=trust-level-2-count]", "1")
      assert has_element?(view, "[data-testid=trust-level-1-count]", "0")

      # On a phone two tiles share a line; the count, its word and its share wrap inside the
      # tile, never past its edge.
      assert has_element?(view, "[data-testid=trust-level-1-figures].flex-wrap")

      assert has_element?(
               view,
               ~s([data-testid=trust-level-2][href="#{Routes.workflows_path(level: 2)}"])
             )

      assert has_element?(view, "[data-testid=trust-asking]", "Nobody asks to go up.")
      assert has_element?(view, "#trust-requests", "Nobody asks to go up")
      refute has_element?(view, "[data-testid=trust-tabs] [aria-current]")
      [page] = texts(view, "[data-testid=automation-trust-page]")
      assert page =~ "Checked before every model call."
      refute page =~ " bot"

      {:ok, _archived} = Scope.update(ctx.workflow, :archive, %{reason: "Old"}, ctx.admin)
      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=trust-level-2-count]", "0")
    end

    test "beside the workflows it counts the bots of each level, live, and a bot that ended no more",
         ctx do
      owner = create_user_with_permissions!(["*"], site_id: ctx.site.id)
      MishkaAutomation.Provision.install(ctx.site.id, owner)
      view = open(as(ctx.admin))
      refute has_element?(view, "[data-testid=trust-level-2-bots]")

      bot = Generator.generate(Generator.bot(actor: owner, tenant: ctx.site.id, tools: []))
      settle(view)
      assert has_element?(view, "[data-testid=trust-level-2-bots]", "1 bot")
      assert has_element?(view, "[data-testid=trust-level-3-bots]", "0 bots")
      assert has_element?(view, "[data-testid=trust-levels]", words("1 workflow and 1 bot, by"))
      assert has_element?(view, "[data-testid=trust-level-2-count]", "1")

      other = create_site!(name: "shop")
      %{admin: other_admin} = live_workflow(%{"type" => "manual"}, site: other)
      assert {:ok, %{bots: none}} = MishkaAutomationWeb.Trust.Page.head(other_admin)
      assert none == %{1 => 0, 2 => 0, 3 => 0, 4 => 0}
      assert has_element?(open(ctx.conn), "[data-testid=trust-level-2-bots]", "1 bot")

      {:ok, _ended} = Scope.update(bot, :archive, %{archive_note: "Not needed"}, owner)
      refute has_element?(open(as(ctx.admin)), "[data-testid=trust-level-2-bots]")
    end

    test "a failed read of the page top and of the history each say so with Try again, and the second try works",
         ctx do
      rename!("mishka_automation_level_changes", "mishka_automation_level_changes_gone")
      capture_log(fn -> send(self(), {:view, open(as(ctx.admin))}) end)
      assert_received {:view, view}

      assert has_element?(view, "[data-testid=panel-head-error]", "could not be counted")
      assert has_element?(view, "#trust-history", "The history could not be read.")
      assert has_element?(view, "#trust-history button[phx-click=reload]", "Try again")
      assert has_element?(view, "[data-testid=panel-head-retry]", "Try again")
      refute has_element?(view, "[data-testid=trust-level-2-count]", "1")

      rename!("mishka_automation_level_changes_gone", "mishka_automation_level_changes")
      view |> element("[data-testid=panel-head-retry]") |> render_click()
      view |> element("#trust-history button[phx-click=reload]") |> render_click()
      drawn(view)

      refute has_element?(view, "[data-testid=panel-head-error]")
      refute has_element?(view, "#trust-history", "could not be read")
      assert has_element?(view, "[data-testid=trust-level-2-count]", "1")
    end

    test "a failed read of the history's next page keeps the rows drawn and says so with Try again",
         ctx do
      for number <- 1..22, do: seed_change!(ctx.workflow, "Change #{number}")
      rows = "#trust-history [data-testid=trust-history-row]"
      more = "#trust-history button[phx-click=load_more]"

      view = open(as(ctx.admin))
      assert length(texts(view, rows)) == 20

      rename!("mishka_automation_level_changes", "mishka_automation_level_changes_gone")

      capture_log(fn ->
        view |> element(more) |> render_click()
        render_async(view)
      end)

      assert has_element?(view, "#trust-history [role=alert]", "The next rows could not be read.")
      refute has_element?(view, "#trust-history", "The history could not be read.")
      assert length(texts(view, rows)) == 20

      rename!("mishka_automation_level_changes_gone", "mishka_automation_level_changes")
      view |> element(more, "Try again") |> render_click()
      drawn(view)

      refute has_element?(view, "#trust-history [role=alert]")
      assert length(texts(view, rows)) >= 22
    end

    test "the level texts say what each level lets a workflow do", ctx do
      view = open(as(ctx.admin))

      assert has_element?(view, "[data-testid=trust-level-3]", "confidence")
      assert has_element?(view, "[data-testid=trust-level-1]")
      assert has_element?(view, "[data-testid=trust-level-4]")
    end

    test "the level 4 card keeps its dark ground in the CMS dark theme, the lighter ones do not carry the dark block",
         ctx do
      view = open(as(ctx.admin))
      dark = MishkaAutomationWeb.Components.dark_block_class()

      assert [class] = attr_of(view, "[data-testid=trust-level-4]", "class")
      assert class =~ dark
      assert class =~ "[[data-theme=dark]_&]:[filter:invert(1)"

      for level <- 1..3 do
        assert [class] = attr_of(view, "[data-testid=trust-level-#{level}]", "class")
        refute class =~ "[[data-theme=dark]_&]"
      end
    end

    test "every part is on one page; the jump bar patches ?tab= with its part's #hash, which the browser scrolls to the top",
         ctx do
      view = open(as(ctx.admin))

      for tab <- ~w(requests history levels never),
          do: assert(has_element?(view, "[data-testid=trust-tab-#{tab}-panel][tabindex='-1']"))

      assert has_element?(
               view,
               "[data-testid=trust-tab-history][href='#{@path}?tab=history#trust-tab-history-panel']"
             )

      # The list draws itself, then tells the page (phx-mounted), which a browser runs.
      assert has_element?(view, "#trust-requests-drawn[phx-mounted*=requests_drawn]")
      render_hook(view, "requests_drawn", %{})

      view |> element("[data-testid=trust-tab-history]") |> render_click()
      assert_patch(view, @path <> "?tab=history")
      :ok = refute_patched(view)
      assert has_element?(view, "[data-testid=trust-tab-history][aria-current=location]")

      # An old link (no #hash) is patched once more, to carry its part's #hash; the test client
      # drops the hash from the address it reports, so the second patch is the proof.
      render_patch(view, @path <> "?tab=never")
      assert_patch(view, @path <> "?tab=never")
      assert_patch(view, @path <> "?tab=never")

      # A filter of Requests keeps the reader where they are: no part to scroll to.
      view |> element("[data-testid=trust-status-runs]") |> render_click()
      assert_patch(view, @path <> "?status=runs")
      :ok = refute_patched(view)

      # An old link opened afresh lands once the list above is drawn: scrolled sooner, the rows
      # that arrive above would push the part far down.
      # The rows and the page's own reads (the ladder, How levels work) must be in first.
      {:ok, fresh, _html} = live(as(ctx.admin), @path <> "?tab=history")
      :ok = refute_patched(fresh)
      refute has_element?(fresh, "#trust-land")
      render_hook(fresh, "requests_drawn", %{})
      render_async(fresh)
      :ok = refute_patched(fresh)

      assert has_element?(
               fresh,
               "#trust-land[phx-mounted*='?tab=history#trust-tab-history-panel']"
             )

      view = open(as(ctx.admin), @path <> "?tab=nothing")
      assert has_element?(view, "[data-testid=trust-tab-requests-panel]")
      refute has_element?(view, "[data-testid=trust-tabs] [aria-current]")
    end

    test "before its reads arrive each part shows one grey shape, never a loading word", ctx do
      html = as(ctx.admin) |> get(@path) |> html_response(200) |> LazyHTML.from_document()
      page = LazyHTML.query(html, "[data-testid=automation-trust-page]")

      refute LazyHTML.text(page) =~ "Loading"

      for part <- ~w(trust-levels-skeleton trust-status-skeleton trust-history-30-skeleton),
          do: refute(Enum.empty?(LazyHTML.query(page, "[data-testid=#{part}]")))

      view = open(as(ctx.admin))
      refute has_element?(view, "[data-testid=trust-levels-skeleton]")
      refute has_element?(view, "[data-testid=trust-status-skeleton]")
      assert has_element?(view, "[data-testid=trust-rule-line]", "runs at the level")
      assert has_element?(view, "[data-testid=trust-rule-line]", "What drops a level")
      assert has_element?(view, "[data-testid=trust-request-pick]")
    end
  end

  describe "who reads what" do
    setup ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      other = create_site!(name: "shop")
      %{admin: other_admin, workflow: there} = live_workflow(%{"type" => "manual"}, site: other)
      there |> earned!() |> ask!(other_admin)
      lower!(there, other_admin)
      %{other: other, other_admin: other_admin, there: there}
    end

    test "a site admin reads only their site's requests, history and counts", ctx do
      view = open(as(ctx.admin))

      assert length(texts(view, "#trust-requests [data-testid=trust-request-name]")) == 1
      assert has_element?(view, "[data-testid=trust-asking]", "1 workflow asks to go up.")
      refute has_element?(view, "#trust-requests", "shop")

      view = open(as(ctx.admin), @path <> "?tab=history")
      assert texts(view, "#trust-history [data-testid=trust-history-what]") == []
    end

    test "a master on All sites reads every site, each row with its site", ctx do
      view = open(ctx.conn)

      assert length(texts(view, "#trust-requests [data-testid=trust-request-name]")) == 1
      assert has_element?(view, "[data-testid=trust-asking]", words("1 workflow asks to go up."))

      view = open(ctx.conn, @path <> "?tab=history")
      assert [closed, lowered] = texts(view, "#trust-history [data-testid=trust-history-what]")
      assert unmarked(closed) =~ "The request for level 3 was closed"
      assert unmarked(lowered) =~ "Lowered from level 2 to level 1"
      assert has_element?(view, "#trust-history", words("Closed: the workflow moved to level 1."))
      assert has_element?(view, "#trust-history", words("shop"))
      assert has_element?(view, "#trust-history", words(People.display(ctx.other_admin.email)))
    end

    test "a master with one site picked reads that site", ctx do
      picker = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(picker, ctx.other.id)

      view = open(as(picker), @path <> "?tab=history")
      assert [_closed, lowered] = texts(view, "#trust-history [data-testid=trust-history-what]")
      assert lowered =~ "Lowered"

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(picker, ctx.site.id)
      view = open(as(picker))
      assert length(texts(view, "#trust-requests [data-testid=trust-request-name]")) == 1
      view = open(as(picker), @path <> "?tab=history")
      assert texts(view, "#trust-history [data-testid=trust-history-what]") == []
    end
  end

  describe "Requests" do
    test "20 at a time, the ready ones first, each with its move, runs and checks", ctx do
      for n <- 1..21, do: seed_card!(ctx.workflow, "Asked #{n}")
      seed_card!(ctx.workflow, "Every check on record", Trust.person_lines())

      view = open(as(ctx.admin))
      names = texts(view, "#trust-requests [data-testid=trust-request-name]")

      assert length(names) == 20

      # The order is what the head says: every check on record first (what the runs measured is
      # each row's status, never the order), then the oldest.
      assert has_element?(
               view,
               "#trust-tab-requests-panel p",
               words("Those with every check on record come first, then the oldest.")
             )

      assert unmarked(hd(texts(view, "#trust-requests [data-testid=trust-request-reason]"))) ==
               "Every check on record"

      assert has_element?(
               view,
               "#trust-requests [data-testid=trust-request-move]",
               words("Level 2 → 3")
             )

      assert has_element?(
               view,
               "#trust-requests [data-testid=trust-request-runs]",
               words("(needs ")
             )

      assert has_element?(
               view,
               "#trust-requests [data-testid=trust-request-checks]",
               words("(needs ")
             )

      # On a tablet the row is a card of two columns; the three meters take its whole width, in
      # a row, never squeezed into one column.
      assert has_element?(
               view,
               "#trust-requests [data-testid=trust-request-evidence].grid-cols-3[class*='col-span-full']"
             )

      refute has_element?(
               view,
               "#trust-requests [data-testid=trust-request-evidence][class*='flex-col']"
             )

      assert has_element?(
               view,
               "#trust-requests [data-testid=trust-request-asked]",
               words("Lena Fischer")
             )

      view |> element("#trust-requests button[phx-click=load_more]") |> render_click()
      render_async(view)
      assert length(texts(view, "#trust-requests [data-testid=trust-request-name]")) == 22
      refute has_element?(view, "#trust-requests button[phx-click=load_more]")
    end

    test "the head says where the requests stand now, each a link that keeps the list to it",
         ctx do
      card = ctx.workflow |> earned!() |> ask!(ctx.admin)
      seed_card!(another!(ctx, "Few runs"), "Not enough yet")

      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=trust-status-all][data-count='2']")
      assert has_element?(view, "[data-testid=trust-status-checks][data-count='1']")
      assert has_element?(view, "[data-testid=trust-status-runs][data-count='1']")
      assert has_element?(view, "[data-testid=trust-status-ready][data-count='0']")
      assert has_element?(view, "[data-testid=trust-split-runs][data-count='1']")

      view |> element("[data-testid=trust-status-runs]") |> render_click()
      assert_patch(view, @path <> "?status=runs")
      render_async(view)
      assert texts(view, "#trust-requests [data-testid=trust-request-name]") == ["Few runs"]
      assert has_element?(view, "[data-testid=trust-status-runs][aria-pressed=true]")

      view |> element("[data-testid=trust-status-all]") |> render_click()
      render_async(view)
      assert length(texts(view, "#trust-requests [data-testid=trust-request-name]")) == 2

      record_all!(card, ctx.admin)
      settle(view)
      assert has_element?(view, "[data-testid=trust-status-ready][data-count='1']")
      assert has_element?(view, "[data-testid=trust-status-checks][data-count='0']")
    end

    test "a move on the ladder keeps Requests to it; the search finds a workflow by name", ctx do
      seed_card!(ctx.workflow, "From two")
      seed_card!(another!(ctx, "Starter"), "From one", [], %{"from" => 1, "to" => 2})

      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=trust-move-1][data-count='1']")
      assert has_element?(view, "[data-testid=trust-move-2][data-count='1']")

      view |> element("[data-testid=trust-move-1]") |> render_click()
      assert_patch(view, @path <> "?move=1&tab=requests")
      render_async(view)
      assert texts(view, "#trust-requests [data-testid=trust-request-name]") == ["Starter"]
      assert has_element?(view, "[data-testid=trust-by-move-1][aria-pressed=true]")

      # A screen reader's words sit in a box of their own; one with none escapes the admin's
      # clipped layout, and the whole page scrolls past its top bar when a part is reached.
      assert has_element?(view, "[data-testid=trust-by-move-1] .relative > .sr-only")
      assert has_element?(view, "[data-testid=trust-request-runs].relative > .sr-only")

      view = open(as(ctx.admin))

      view
      |> form("#trust-requests form[phx-change=requests_find]")
      |> render_change(%{"find" => " nightly "})

      assert_patch(view, @path <> "?find=nightly")
      render_async(view)
      assert texts(view, "#trust-requests [data-testid=trust-request-name]") == ["Nightly check"]
    end

    test "a picked group or move is marked, and comes off with a second press or with All",
         ctx do
      four_requests!(ctx)
      view = open(as(ctx.admin))
      assert names(view) == ["Few runs", "Nightly check", "Ready one", "Starter"]
      assert pressed(view, "trust-status-all", "4")
      assert has_element?(view, "[data-testid=trust-status-runs][aria-pressed=false]")
      assert pressed(view, "trust-by-move-all", "4")
      refute has_element?(view, "[data-testid=trust-request-clear-all]")

      view |> element("[data-testid=trust-status-runs]") |> render_click()
      assert_patch(view, @path <> "?status=runs")
      drawn(view)
      assert names(view) == ["Few runs", "Starter"]
      assert pressed(view, "trust-status-runs", "2")
      assert has_element?(view, "[data-testid=trust-status-all][aria-pressed=false]")
      assert has_element?(view, "[data-testid=trust-request-clear-all]")

      view |> element("[data-testid=trust-status-runs]") |> render_click()
      assert_patch(view, @path)
      drawn(view)
      assert length(names(view)) == 4

      view |> element("[data-testid=trust-by-move-1]") |> render_click()
      assert_patch(view, @path <> "?move=1")
      view |> element("[data-testid=trust-by-move-all]") |> render_click()
      assert_patch(view, @path)
      drawn(view)
      assert length(names(view)) == 4
      assert pressed(view, "trust-by-move-all", "4")
    end

    test "a group, a move and a search combine, each chip counting under the others, and Clear filters takes them all off",
         ctx do
      four_requests!(ctx)
      view = open(as(ctx.admin), @path <> "?status=runs")
      drawn(view)
      assert has_element?(view, "[data-testid=trust-by-move-1][data-count='1']")
      assert has_element?(view, "[data-testid=trust-by-move-2][data-count='1']")

      view |> element("[data-testid=trust-by-move-2]") |> render_click()
      assert_patch(view, @path <> "?move=2&status=runs")
      drawn(view)
      assert names(view) == ["Few runs"]
      assert has_element?(view, "[data-testid=trust-status-all][data-count='3']")
      assert has_element?(view, "[data-testid=trust-status-runs][data-count='1']")

      view |> element("[data-testid=trust-status-ready]") |> render_click()
      assert_patch(view, @path <> "?move=2&status=ready")

      view
      |> form("#trust-requests form[phx-change=requests_find]")
      |> render_change(%{"find" => "ready"})

      assert_patch(view, @path <> "?find=ready&move=2&status=ready")
      drawn(view)
      assert names(view) == ["Ready one"]

      view |> element("[data-testid=trust-request-clear-all]") |> render_click()
      assert_patch(view, @path)
      drawn(view)
      assert length(names(view)) == 4
      refute has_element?(view, "[data-testid=trust-request-clear-all]")
      assert pressed(view, "trust-status-all", "4")
      assert pressed(view, "trust-by-move-all", "4")
    end

    test "the address keeps the filters: a reload opens them, and Back takes each off again",
         ctx do
      seed_card!(ctx.workflow, "From two")
      seed_card!(another!(ctx, "Starter"), "From one", [], %{"from" => 1, "to" => 2})

      view = open(as(ctx.admin), @path <> "?move=1&status=runs")
      assert names(view) == ["Starter"]
      assert has_element?(view, "[data-testid=trust-status-runs][aria-pressed=true]")
      assert has_element?(view, "[data-testid=trust-by-move-1][aria-pressed=true]")

      render_patch(view, @path <> "?status=runs")
      drawn(view)
      assert names(view) == ["Nightly check", "Starter"]
      assert has_element?(view, "[data-testid=trust-by-move-1][aria-pressed=false]")

      render_patch(view, @path)
      drawn(view)
      assert names(view) == ["Nightly check", "Starter"]
      assert has_element?(view, "[data-testid=trust-status-all][aria-pressed=true]")
    end

    test "a request asked elsewhere arrives live, and the head counts it", ctx do
      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=trust-asking]", "Nobody asks to go up.")

      ref = watch_telemetry([LivePage.settled_event()])
      ctx.workflow |> earned!() |> ask!(ctx.admin, "Arrived while you looked")
      assert_receive {_event, ^ref, _measurements, _metadata}
      drawn(view)

      assert has_element?(view, "#trust-requests", "Arrived while you looked")
      assert has_element?(view, "[data-testid=trust-asking]", "1 workflow asks to go up.")
    end

    test "a raise answered elsewhere moves the head live", ctx do
      card = ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
      view = open(as(ctx.admin))

      {:ok, _answered} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      settle(view)

      assert has_element?(view, "[data-testid=trust-level-3-count]", "1")
      assert has_element?(view, "[data-testid=trust-asking]", "Nobody asks to go up.")
    end
  end

  describe "live from the runs" do
    defp step_run!(ctx, run, attrs) do
      n = System.unique_integer([:positive])

      MishkaAutomation.StepRun
      |> Ash.Changeset.for_create(
        :record,
        Map.merge(
          %{
            run_id: run.id,
            step_id: "s#{n}",
            type: "http",
            key: "#{run.id}:#{n}",
            execution_id: "#{run.id}:#{n}"
          },
          attrs
        ),
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()
    end

    test "a run that ends draws its workflow's request again with the run counted", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      run = start_run!(%{workflow_id: ctx.workflow.id}, ctx.opts)
      view = open(as(ctx.admin))
      need = Trust.rule(nil).runs
      runs = "#trust-requests [data-testid=trust-request-runs]"
      assert has_element?(view, runs, "#{need} runs")

      run
      |> Ash.Changeset.for_update(:fail, %{error: "boom"})
      |> Ash.update!(authorize?: false, tenant: ctx.site.id)

      settle(view)
      render_async(view)

      assert has_element?(view, runs, "#{need + 1} runs")
    end

    test "a step run moves this month's calls of its kind", ctx do
      run = start_run!(%{workflow_id: ctx.workflow.id}, ctx.opts)
      view = open(as(ctx.admin))
      outside = "[data-testid=trust-kind][data-key=outside] [data-testid=trust-kind-month]"
      assert has_element?(view, outside, "No calls this month yet")

      step_run!(ctx, run, %{risk_kind: "outside", level_gate: :asked})
      settle(view)

      refute has_element?(view, outside, "No calls this month yet")
    end

    test "a step a rule refused counts on the rule's row of Never allowed", ctx do
      [pattern: "http", why: "No calls out.", actor: ctx.admin, tenant: ctx.site.id]
      |> MishkaAutomation.Dev.Generator.block_rule()
      |> MishkaAutomation.Dev.Generator.generate()

      run = start_run!(%{workflow_id: ctx.workflow.id}, ctx.opts)
      view = open(as(ctx.admin), @path <> "?tab=never")
      render_async(view)
      refused = "#trust-rules [data-testid=trust-rule-refused]"
      assert has_element?(view, refused, words("no step tried it this month"))

      step_run!(ctx, run, %{level_gate: :blocked, blocked_by: "http"})
      settle(view)

      assert has_element?(view, refused, words("refused 1 time this month"))
    end
  end

  describe "the panel" do
    test "opens beside the list, the row marked, and Close puts it away", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      view = open(as(ctx.admin))

      assert has_element?(view, "[data-testid=trust-request-aside][data-open=false]")
      assert has_element?(view, "[data-testid=trust-request-pick]")

      open_panel(view)
      assert has_element?(view, "[data-testid=trust-request-aside][data-open=true]")
      assert has_element?(view, "#trust-request-aside [data-testid=trust-request-panel]")

      # Beside the list it fits under the admin's top bar and the jump bar, its buttons in view;
      # a long status wraps in its column instead of running past the list's edge.
      assert has_element?(
               view,
               "[data-testid=trust-request-aside][class*='min-[981px]:max-h-[calc(100vh-140px)]']"
             )

      refute has_element?(view, "[data-testid=trust-request-status].whitespace-nowrap")
      assert has_element?(view, "[data-testid=trust-request-status].max-w-full")
      assert has_element?(view, "#trust-request-aside [data-testid=trust-request-raise]")
      assert has_element?(view, "[data-testid=trust-measured-runs] [data-testid=trust-ring]")
      assert has_element?(view, "[data-testid=trust-request-ends]", words("holds level 3 until"))
      refute has_element?(view, "#trust-request-drawer [data-testid=trust-request-panel]")

      view |> element("[data-testid=trust-request-close]") |> render_click()
      assert has_element?(view, "[data-testid=trust-request-aside][data-open=false]")
      assert has_element?(view, "[data-testid=trust-request-pick]")
    end

    test "what we measured, the checklist in plain words, and Show details", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      view = open(as(ctx.admin)) |> open_panel()

      assert has_element?(view, "[data-testid=trust-request-panel-name]", "Nightly check")
      refute has_element?(view, "[data-testid=trust-request-panel-name].truncate")
      assert has_element?(view, "#trust-requests [data-testid=trust-request-expires]", "Expires")
      assert has_element?(view, "[data-testid=trust-request-panel-expires]", "Expires")
      assert has_element?(view, "[data-testid=trust-measured-runs][data-ok=true]")

      assert has_element?(
               view,
               "[data-testid=trust-measured-in_a_row][title*='finished with a warning, starts the count again']"
             )

      assert has_element?(view, "[data-testid=trust-measured-failed][data-ok=true]")

      assert has_element?(
               view,
               "[data-testid=trust-check-scope][data-done=false]",
               "What it may touch"
             )

      assert has_element?(view, "[data-testid=trust-check-undo]", "Undo was tested")
      assert has_element?(view, "[data-testid=trust-details-toggle]")
      assert has_element?(view, "[data-testid=trust-details]", "The site's rule")

      assert has_element?(
               view,
               "[data-testid=trust-details]",
               "a run that failed or finished with a warning breaks the row"
             )

      assert has_element?(view, "[data-testid=trust-request-raise][data-ready=false]")

      view |> element("[data-testid=trust-check-scope-record]") |> render_click()

      view
      |> form("[id^=trust-record-window-form] form")
      |> render_submit(%{"form" => %{"text" => "Only the blog of this site.", "at" => "today"}})

      assert render(view) =~ "is on record."
      render_async(view)
      assert has_element?(view, "[data-testid=trust-check-scope][data-done=true]")

      assert request(ctx.workflow).decision["evidence"]["scope"]["text"] ==
               "Only the blog of this site."
    end

    test "Raise with a check missing is turned off with what is missing, and changes nothing",
         ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      view = open(as(ctx.admin)) |> open_panel()

      assert has_element?(
               view,
               "[data-testid=trust-request-raise][data-ready=false][disabled][title^='Check these first']"
             )

      assert has_element?(view, "[data-testid=trust-request-raise-anyway]:not([disabled])")
      render_click(view, "trust_raise", %{})

      assert has_element?(view, "[data-role=gervaz-toast][data-tone=warn]")
      assert level(ctx.workflow) == 2
    end

    test "a measured number says its unit and what it needs, also past the target" do
      assert unmarked(MishkaAutomationWeb.Trust.Request.of_text(%{have: 12, need: 3}, :days)) ==
               "12 days (needs 3)"

      assert unmarked(MishkaAutomationWeb.Trust.Request.of_text(%{have: 1, need: 30}, :runs)) ==
               "1 run (needs 30)"

      assert unmarked(Trust.missing_text(["runs", "undo"])) ==
               "Still missing: Representative runs (counted from its runs) and A tested undo (to put on record)."
    end

    test "each answer's Undo takes back that answer while its window is open, not only the latest",
         ctx do
      %{workflow: second} =
        live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin)

      ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
      second |> earned!(100) |> ask!(ctx.admin) |> record_all!(ctx.admin)
      first_card = request(ctx.workflow)

      view = open(as(ctx.admin))

      for workflow <- [ctx.workflow, second] do
        render_click(view, "trust_open", %{"id" => request(workflow).id})
        render_async(view)
        view |> element("[data-testid=trust-request-raise][data-ready=true]") |> render_click()
        render_submit(view, "question_confirm", %{})
      end

      assert level(ctx.workflow) == 3 and level(second) == 3

      send(view.pid, {:toast_undo, {:trust_undo, first_card.id}})
      assert unmarked(render(view)) =~ "is at level 2 again, and its request is open."
      assert level(ctx.workflow) == 2
      assert level(second) == 3
      assert Trust.undo_toast_ms() == (Trust.undo_seconds() - 2) * 1000
    end

    test "History offers Undo on the reader's own raise while its window is open", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
      view = open(as(ctx.admin)) |> open_panel()
      view |> element("[data-testid=trust-request-raise][data-ready=true]") |> render_click()
      assert unmarked(render(view)) =~ "when a check fails in 3 runs in a row."
      render_submit(view, "question_confirm", %{})
      assert level(ctx.workflow) == 3

      other = open(as(raiser!(ctx.site)), @path <> "?tab=history")
      refute has_element?(other, "[data-testid=trust-history-undo]")

      history = open(as(ctx.admin), @path <> "?tab=history")

      # The row is drawn once, so its Undo hides itself when the window closes, with no read.
      [style] =
        history
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=trust-history-undo]")
        |> LazyHTML.attribute("style")

      assert [_all, left] = Regex.run(~r/^animation: mk-stale 0s (\d+)s forwards$/, style)
      assert String.to_integer(left) in 1..Trust.undo_seconds()

      history |> element("[data-testid=trust-history-undo]") |> render_click()

      assert unmarked(render(history)) =~ "is at level 2 again, and its request is open."
      assert level(ctx.workflow) == 2
      assert request(ctx.workflow).state == :open
    end

    test "Raise asks, raises it, and Undo puts the level back with its request open", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
      view = open(as(ctx.admin)) |> open_panel()

      assert has_element?(
               view,
               "#trust-requests [data-testid=trust-request-status][data-status=ready]"
             )

      view |> element("[data-testid=trust-request-raise][data-ready=true]") |> render_click()
      render_submit(view, "question_confirm", %{})

      assert level(ctx.workflow) == 3
      assert [%{kind: :raised}] = ledger(ctx.workflow)

      ref = watch_telemetry([[:mishka_cms, :automation_card, :undone]])
      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      assert_receive {_event, ^ref, %{count: 1}, %{kind: "approved"}}

      assert unmarked(render(view)) =~ "is at level 2 again, and its request is open."
      assert level(ctx.workflow) == 2
      assert request(ctx.workflow).state == :open
      assert [%{kind: :undone, from: 3, level: 2}, %{kind: :raised}] = ledger(ctx.workflow)
    end

    test "Refuse needs a reason, keeps it in the history, and Undo opens the request again",
         ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      view = open(as(ctx.admin)) |> open_panel()

      view |> element("[data-testid=trust-request-refuse]") |> render_click()
      refuse(view, "")
      assert request(ctx.workflow).state == :open

      refuse(view, "The undo was never tried")
      assert request(ctx.workflow).reason_kind == :not_now
      assert unmarked(render(view)) =~ "stays at level 2."
      assert [%{kind: :refused, reason: "The undo was never tried"}] = ledger(ctx.workflow)

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      assert unmarked(render(view)) =~ "is open again."
      assert request(ctx.workflow).state == :open
      assert level(ctx.workflow) == 2
    end

    defp refuse(view, note) do
      view
      |> form("[id^=reject-form] form")
      |> render_submit(%{"form" => %{"reason_kind" => "not_now", "note" => note}})
    end

    test "Raise anyway needs a reason, raises without full evidence, and History says what was missing",
         ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin)
      view = open(as(ctx.admin)) |> open_panel()

      view |> element("[data-testid=trust-request-raise-anyway]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => ""})
      assert level(ctx.workflow) == 2

      render_submit(view, "question_confirm", %{"reason" => "Launch week, watched by hand"})
      assert level(ctx.workflow) == 3
      assert [%{kind: :raised, anyway: "Launch week, watched by hand"}] = ledger(ctx.workflow)

      view = open(as(ctx.admin), @path <> "?tab=history")

      assert has_element?(
               view,
               "#trust-history [data-testid=trust-history-what]",
               words("without full evidence")
             )

      assert has_element?(
               view,
               "#trust-history [data-testid=trust-history-why]",
               words("Raised without full evidence: Launch week, watched by hand. Not on record:")
             )
    end

    test "a publisher who may not raise gets the refusal, and nothing changes", ctx do
      publisher =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      {:ok, _member} =
        MishkaAutomation.add_member(
          %{project_id: ctx.workflow.project_id, user_id: publisher.id, role: :publisher},
          ctx.opts
        )

      ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
      view = open(as(publisher)) |> open_panel()
      refute has_element?(view, "[data-testid=trust-request-raise-anyway]")
      view |> element("[data-testid=trust-request-raise]") |> render_click()
      render_submit(view, "question_confirm", %{})

      assert level(ctx.workflow) == 2
      assert request(ctx.workflow).state == :open
    end
  end

  describe "History" do
    test "the last 30 days and each kind's count move live, each a link to History kept to it",
         ctx do
      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=trust-history-chip-dropped][data-count='0']")
      assert has_element?(view, "[data-testid=trust-history-30-dropped]", "0")
      assert length(texts(view, "[data-testid=trust-day]")) == 30

      lower!(ctx.workflow, ctx.admin)
      settle(view)

      assert has_element?(view, "[data-testid=trust-history-chip-dropped][data-count='1']")
      assert has_element?(view, "[data-testid=trust-history-30-dropped]", "1")
      assert has_element?(view, "[data-testid=trust-day][data-dropped='1']")
      assert has_element?(view, "[data-testid=trust-chip-dropped]", "0")

      view |> element("[data-testid=trust-history-30-dropped]") |> render_click()
      assert_patch(view, @path <> "?kind=dropped&tab=history")
      render_async(view)
      assert [lowered] = texts(view, "#trust-history [data-testid=trust-history-what]")
      assert lowered =~ "Lowered"
      assert has_element?(view, "[data-testid=trust-history-chip-dropped][aria-current=true]")
    end

    test "kept by kind and found by words, both in the address", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin) |> refuse!(ctx.admin)
      lower!(ctx.workflow, ctx.admin)

      view = open(as(ctx.admin), @path <> "?tab=history")
      assert length(texts(view, "#trust-history [data-testid=trust-history-what]")) == 2
      assert has_element?(view, "#trust-history select[name=kind]")

      view
      |> form("#trust-history form[phx-change=filter]")
      |> render_change(%{"kind" => "dropped"})

      render_async(view)
      assert [lowered] = texts(view, "#trust-history [data-testid=trust-history-what]")
      assert lowered =~ "Lowered"

      view = open(as(ctx.admin), @path <> "?tab=history&kind=dropped")
      assert [_lowered] = texts(view, "#trust-history [data-testid=trust-history-what]")

      view = open(as(ctx.admin), @path <> "?tab=history&q=not+yet")
      assert [refused] = texts(view, "#trust-history [data-testid=trust-history-what]")
      assert refused =~ "refused"

      view = open(as(ctx.admin), @path <> "?tab=history&q=nothing-like-this")
      assert has_element?(view, "#trust-history", "Nothing in the history matches")
    end

    test "the reader's own entries say you; another person reads the name", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin) |> refuse!(ctx.admin)
      name = People.display(ctx.admin.email)

      view = open(as(ctx.admin), @path <> "?tab=history")
      assert texts(view, "[data-testid=trust-history-why]") == ["By you: Not yet"]

      reader = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      view = open(as(reader), @path <> "?tab=history")
      assert texts(view, "[data-testid=trust-history-why]") == ["Refused by #{name}: Not yet"]
    end

    test "a change made elsewhere arrives live", ctx do
      view = open(as(ctx.admin), @path <> "?tab=history")
      assert has_element?(view, "#trust-history", "No level changed yet")

      lower!(ctx.workflow, ctx.admin, "Arrived while you looked")
      render(view)
      render_async(view)

      assert has_element?(
               view,
               "#trust-history [data-testid=trust-history-why]",
               "Arrived while you looked"
             )
    end
  end

  describe "Export the history" do
    defp csv(body), do: String.split(body, "\r\n", trim: true)

    defp download_src(view) do
      [src] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=trust-ledger-download]")
        |> LazyHTML.attribute("src")

      src
    end

    test "Export writes what the tab keeps in the background, then downloads it", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin) |> refuse!(ctx.admin)
      lower!(ctx.workflow, ctx.admin)

      view = open(as(ctx.admin), @path <> "?tab=history&kind=dropped")
      view |> element("[data-testid=trust-export]") |> render_click()

      assert has_element?(view, "[data-testid=trust-export-writing]")
      assert has_element?(view, "[data-testid=trust-export][disabled]")
      drain()

      assert render(view) =~
               "The history is exported: 1 entry as a CSV file. A link is in your notifications."

      refute has_element?(view, "[data-testid=trust-export-writing]")
      src = download_src(view)
      conn = build_conn_for_host() |> log_in(ctx.admin) |> get(src)
      [header, row] = conn |> response(200) |> csv()

      assert header == "when,kind,level,workflow,what,why,evidence"
      assert row =~ ",dropped,1,Nightly check,"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "level-history-"

      assert [_notice] =
               MishkaCmsCore.Notify.Notification
               |> Ash.Query.filter(
                 user_id == ^ctx.admin.id and type == "automation:trust:ledger_export_ready"
               )
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert_error_sent(404, fn ->
        build_conn_for_host() |> log_in(raiser!(ctx.site)) |> get(src)
      end)
    end

    test "Export with nothing to export says so and makes no file", ctx do
      lower!(ctx.workflow, ctx.admin)

      view = open(as(ctx.admin), @path <> "?tab=history&kind=refused")
      view |> element("[data-testid=trust-export]") |> render_click()

      assert render(view) =~ "There is nothing to export."
      refute has_element?(view, "[data-testid=trust-export-writing]")
      assert [] = Ash.read!(MishkaAutomation.LedgerExport, ctx.opts)
    end

    test "after Clear filters Export writes everything the tab shows again", ctx do
      lower!(ctx.workflow, ctx.admin)

      view = open(as(ctx.admin), @path <> "?tab=history&kind=refused")
      view |> with_target("#trust-history") |> render_click("clear_filters", %{})
      render_async(view)
      view |> element("[data-testid=trust-export]") |> render_click()

      refute render(view) =~ "There is nothing to export."
      assert has_element?(view, "[data-testid=trust-export-writing]")
      drain()
      assert render(view) =~ "The history is exported: 1 entry as a CSV file."
    end

    test "a master on All sites exports every site, each line with its site", ctx do
      lower!(ctx.workflow, ctx.admin)
      other = create_site!(name: "shop")
      %{admin: other_admin, workflow: there} = live_workflow(%{"type" => "manual"}, site: other)
      lower!(there, other_admin)

      assert {:error, %Ash.Error.Invalid{} = error} =
               MishkaAutomation.make_ledger_export(%{}, actor: ctx.admin, tenant: other.id)

      assert Exception.message(error) =~ "only the history of your own site"

      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(as(master), @path <> "?tab=history")
      view |> element("[data-testid=trust-export]") |> render_click()
      drain()
      assert render(view) =~ "2 entries as a CSV file"

      [header | rows] =
        build_conn_for_host()
        |> log_in(master)
        |> get(download_src(view))
        |> response(200)
        |> csv()

      assert String.starts_with?(header, "site,when,")
      assert Enum.any?(rows, &String.starts_with?(&1, "shop,"))
      assert [_, _] = rows
    end
  end

  describe "How levels work" do
    test "shows this month's calls of each kind; a kind's drawer names its steps", ctx do
      ref = watch_telemetry([[:mishka_cms, :automation_trust, :head_read]])
      view = open(as(ctx.admin))
      assert_receive {_event, ^ref, %{count: 1}, _metadata}
      render_async(view)

      assert length(texts(view, "[data-testid=trust-kind]")) ==
               length(MishkaAutomation.Trust.Gate.kinds())

      assert has_element?(view, "[data-testid=trust-kind-month]", "No calls this month yet")
      assert has_element?(view, "[data-testid=trust-risks]", "Always needs a person")
      # A check holds its step at every level, on every site, so the row always shows.
      assert has_element?(view, "[data-testid=trust-after-check]", "After a failed check")

      view |> element("[data-testid=trust-kind][data-key=outside]") |> render_click()

      assert has_element?(
               view,
               "[data-testid=trust-drawer-kind] [title=http]",
               "Call a web address"
             )

      assert has_element?(
               view,
               "[data-testid=trust-drawer-kind-month]",
               "No calls this month yet"
             )
    end
  end

  describe "Never allowed" do
    test "a rule's row and drawer say what it holds for, its pattern small beside", ctx do
      {:ok, _rule} = MishkaAutomation.block_step("blog:*:destroy", "Kept.", ctx.opts)
      view = open(as(ctx.admin), @path <> "?tab=never")

      said = texts(view, "#trust-rules [data-testid=trust-rule-words]")
      assert said == ["Destroy: anything in Blog"]

      view |> element("#trust-rules [data-role=gervaz-row-button]") |> render_click()
      render_async(view)
      assert has_element?(view, "#trust-rule-drawer h2", words(hd(said)))
      assert has_element?(view, "[data-testid=trust-drawer-rule] code", "blog:*:destroy")
    end

    test "a rule added from its form is never allowed; its drawer lifts it after asking", ctx do
      view = open(as(ctx.admin), @path <> "?tab=never")
      assert has_element?(view, "#trust-rules")
      assert has_element?(view, "[data-testid=trust-never-outside]", "for workflows only")

      assert has_element?(
               view,
               "[data-testid=trust-never-outside] a[href='#{Routes.hub_path()}']"
             )

      view |> element("[data-testid=trust-add-rule]") |> render_click()

      assert has_element?(
               view,
               "[id^=trust-block-form]",
               "not for an agent that connects from outside"
             )

      view
      |> form("[id^=trust-block-form] form")
      |> render_change(%{"form" => %{"pattern" => "HTT"}})

      assert texts(view, "[id^=trust-block-form] [role=option]") ==
               ["Step type: Call a web address · http"]

      view
      |> form("[id^=trust-block-form] form")
      |> render_submit(%{"form" => %{"pattern" => "http", "why" => "No calls out."}})

      assert unmarked(render(view)) =~ "is never allowed now, at any level."
      render(view)
      render_async(view)

      assert has_element?(
               view,
               "#trust-rules [data-testid=trust-rule-words]",
               "Call a web address"
             )

      assert has_element?(view, "#trust-rules [data-testid=trust-rule-pattern]", words("http"))

      assert has_element?(
               view,
               "#trust-rules [data-testid=trust-rule-refused]",
               words("no step tried it this month")
             )

      view |> element("#trust-rules [data-role=gervaz-row-button]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=trust-drawer-rule]", words("No calls out."))

      view |> element("[data-testid=trust-rule-lift]") |> render_click()
      render_submit(view, "question_confirm", %{})

      assert unmarked(render(view)) =~ "is lifted."
      assert Ash.read!(MishkaAutomation.BlockRule, ctx.opts) == []
    end

    test "a rule on an act with more names says them in its form and its drawer, to an admin and a master",
         ctx do
      beside =
        "It also holds for #{PlainWords.rule("automation:run:start")}, #{PlainWords.rule("flow.subflow")}: other names of the same act."

      {:ok, _rule} = MishkaAutomation.block_step("runs.start", "A person starts it.", ctx.opts)

      for conn <- [as(ctx.admin), ctx.conn] do
        view = open(conn, @path <> "?tab=never")
        view |> element("[data-testid=trust-add-rule]") |> render_click()
        refute has_element?(view, "[id^=trust-block-form]", "other names of the same act")

        view
        |> form("[id^=trust-block-form] form")
        |> render_change(%{"form" => %{"pattern" => "runs.start"}})

        assert has_element?(view, "[id^=trust-block-form]", words(beside))

        view |> element("#trust-rules [data-role=gervaz-row-button]") |> render_click()
        render_async(view)
        assert has_element?(view, "[data-testid=trust-rule-beside]", words(beside))
      end
    end

    test "a master on All sites sees every site's rules with their site", ctx do
      {:ok, _rule} = MishkaAutomation.block_step("http", "No calls out.", ctx.opts)
      other = create_site!(name: "shop")

      {:ok, _rule} =
        MishkaAutomation.block_step("deploy.*", "A person deploys.",
          tenant: other.id,
          authorize?: false
        )

      view = open(ctx.conn, @path <> "?tab=never")
      assert length(texts(view, "#trust-rules [data-testid=trust-rule-pattern]")) == 2
      assert has_element?(view, "#trust-rules", "shop")

      view = open(as(ctx.admin), @path <> "?tab=never")
      assert length(texts(view, "#trust-rules [data-testid=trust-rule-pattern]")) == 1
    end

    test "a master on All sites sees the rule's Site marked as needed before sending", ctx do
      view = open(ctx.conn, @path <> "?tab=never")
      view |> element("[data-testid=trust-add-rule]") |> render_click()
      assert has_element?(view, "label[id$=form_site_id-label] span", "*")
    end
  end
end
