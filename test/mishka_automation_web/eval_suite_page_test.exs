# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.EvalSuitePageTest do
  @moduledoc """
  Knowledge's eval suite page (#242): a master and a site admin open it before it ran, add a
  case, run it now, and the suite's pill and Knowledge's "Evals: n of m pass" button say what its
  last run says; a case's drawer holds it back and removes it; a person who only reads Knowledge
  sees it with no button to change it; another site's suite is "not here" (#329).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  require Ash.Query

  import MishkaAutomation.Test.Knowledge, only: [index!: 1, embed!: 1, stub_embedder: 2]

  import MishkaAutomation.Test.KnowledgeEval,
    only: [drain!: 0, last_run: 1, suite!: 2, case!: 3, run!: 1]

  alias MishkaAutomation.{EvalCase, EvalRun, EvalSuite, Scope}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  defp open(conn, path \\ Routes.eval_suite_path("knowledge")) do
    {:ok, view, _html} = live(conn, path)
    {view, view |> settled() |> render()}
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map_join(
      " ",
      &(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" "))
    )
  end

  defp suite(ctx) do
    EvalSuite
    |> Ash.Query.filter(part == :knowledge)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp add_case!(view, note) do
    view |> element("[data-testid=eval-suite-add]") |> render_click()

    view
    |> form("#eval-case-window form")
    |> render_submit(%{
      "form" => %{
        "name" => "refunds",
        "question" => "how many days do refunds take",
        "note_ids" => [note.id],
        "within" => "3"
      }
    })
  end

  test "a master and a site admin open it before it ran, with its tabs and Knowledge's button",
       ctx do
    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {view, _html} = open(conn)

      assert text(view, "[data-testid=eval-suite-pill]") == "Not run yet"
      assert has_element?(view, "[data-testid=eval-suite-banner-fresh]")
      assert has_element?(view, "[data-testid=eval-suite-add]")
      assert has_element?(view, "[data-testid=eval-cases-empty]")

      {knowledge, _html} = open(conn, Routes.knowledge_path())
      assert text(knowledge, "[data-testid=knowledge-evals]") == "Evals: not run yet"
    end

    assert [_one] = Ash.read!(EvalSuite, tenant: ctx.site.id, authorize?: false)
  end

  test "a case added and run now: the pill and Knowledge's open button say the last run's numbers",
       ctx do
    note = note!(ctx, title: "Refund policy", text: "Refunds take fourteen days to arrive.")
    index!(ctx.site)
    {knowledge, _html} = open(ctx.site_admin_conn, Routes.knowledge_path())
    assert text(knowledge, "[data-testid=knowledge-evals]") == "Evals: not run yet"
    {view, _html} = open(ctx.site_admin_conn)

    add_case!(view, note)

    assert [%{name: "refunds", origin: :hand}] =
             Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)

    assert text(view, "[data-testid=eval-suite-cases-count]") == "1 case"
    assert text(view, "[data-testid=eval-suite-part-page]") == "Open Knowledge"

    view |> element("[data-testid=eval-suite-run]") |> render_click()
    drain!()

    run = last_run(suite(ctx))
    assert %{state: :done, passing: 1, cases: 1, reader_id: reader} = run
    assert reader == ctx.site_admin.id

    settled(knowledge)

    {view, _html} = open(ctx.site_admin_conn)
    assert text(view, "[data-testid=eval-suite-pill]") == "1 of 1 pass"
    assert has_element?(view, "[data-testid=eval-suite-banner-passed]")

    assert text(knowledge, "[data-testid=knowledge-evals]") == "Evals: 1 of 1 pass"

    {runs, _html} = open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge", "runs"))
    assert has_element?(runs, "[data-testid=eval-run][data-passed=true]")
    runs |> element("[data-testid=eval-run]") |> render_click()
    assert text(runs, "[data-testid=eval-run-drawer-body]") =~ "Cases that pass 1 / 1"

    # With its only case removed its last run says nothing of today.
    view |> element("[data-testid=eval-case]") |> render_click()
    view |> element("[data-testid=eval-case-remove]") |> render_click()
    render_submit(view, "question_confirm", %{})

    {view, _html} = open(ctx.site_admin_conn)
    assert text(view, "[data-testid=eval-suite-pill]") == "No case"
    assert has_element?(view, "[data-testid=eval-suite-banner-empty]")
  end

  test "a run that runs says which case it is at, and Stop the run ends it, asking first", ctx do
    for {conn, name} <- [{ctx.site_admin_conn, "site admin"}, {ctx.master_conn, "master"}] do
      {_view, _html} = open(conn)

      run =
        Ash.Seed.seed!(EvalRun, %{
          site_id: ctx.site.id,
          suite_id: suite(ctx).id,
          why: "changes",
          state: :running,
          cases: 40,
          done: 12,
          started_at: DateTime.add(DateTime.utc_now(), -12, :second)
        })

      {view, _html} = open(conn)

      strip = text(view, "[data-testid=eval-suite-banner-running]")
      assert strip =~ "Running case 13 of 40: Notes were added", name
      assert strip =~ "s left"
      assert has_element?(view, "[data-testid=eval-suite-progress][aria-valuenow=\"12\"]")

      view |> element("[data-testid=eval-suite-stop]") |> render_click()
      assert render(view) =~ "Cases that ran keep their result."
      render_submit(view, "question_confirm", %{})

      assert %{state: :stopped, failure: "A person stopped it."} =
               Ash.get!(EvalRun, run.id, tenant: ctx.site.id, authorize?: false)

      render_async(view)
      refute has_element?(view, "[data-testid=eval-suite-banner-running]")

      {runs, _html} = open(conn, Routes.eval_suite_path("knowledge", "runs"))
      assert text(runs, "[data-testid=eval-run]") =~ "Stopped at 12 of 40"
      MishkaAutomation.Repo.delete!(run)
    end
  end

  test "the strip and the run's drawer say the counts, what to expect and what changed", ctx do
    note = note!(ctx, title: "Refund policy", text: "Refunds take fourteen days to arrive.")
    index!(ctx.site)
    {view, _html} = open(ctx.site_admin_conn)
    add_case!(view, note)
    suite = suite!(ctx.site, ctx.site_admin)

    for {name, title} <- [{"parcels", "Nothing here"}, {"desk", "Refund policy"}],
        do: case!(suite, name, question: "refunds take days", expect: [%{title: title}])

    run!(suite)

    MishkaAutomation.archive_note!(note, actor: ctx.site_admin, tenant: ctx.site.id)

    index!(ctx.site)
    run!(suite)

    {view, _html} = open(ctx.site_admin_conn)
    assert text(view, "[data-testid=eval-suite-pill]") == "0 of 3 pass"
    strip = text(view, "[data-testid=eval-suite-banner-below]")
    assert strip =~ "0 of 3 passed."

    assert strip =~
             "2 got worse, 0 got better. Three examples are too few to tell a change from luck."

    assert has_element?(view, "[data-testid=eval-case][data-state=fail][data-change=broke]")

    {runs, _html} = open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge", "runs"))
    runs |> element("[data-testid=eval-run]:first-child") |> render_click()
    assert text(runs, "[data-testid=eval-run-said]") =~ "2 got worse, 0 got better."
  end

  test "a case with no result says so, apart from one that does not pass", ctx do
    {_view, _html} = open(ctx.site_admin_conn)
    suite = suite!(ctx.site, ctx.site_admin)

    desk =
      MishkaAutomation.Test.Knowledge.memory!(ctx.site,
        kind: :shared,
        name: "Desk",
        actor: ctx.site_admin
      )

    case!(suite, "desk", question: "refunds", expect: [%{title: "Refunds"}], memory: desk)
    MishkaAutomation.Repo.delete!(desk)
    run!(suite)

    {view, _html} = open(ctx.site_admin_conn)
    assert text(view, "[data-testid=eval-suite-pill]") == "No result"
    assert text(view, "[data-testid=eval-case]") =~ "No result"
    view |> element("[data-testid=eval-case]") |> render_click()

    assert text(view, "[data-testid=eval-case-expected]") ==
             "The memory it asks is not here any more."
  end

  test "a master who ran it is its reader: named to the master, a master's account to the site",
       ctx do
    {view, _html} = open(ctx.master_conn)
    add_case!(view, note!(ctx, title: "Refund policy", text: "Refunds take fourteen days."))
    view |> element("[data-testid=eval-suite-run]") |> render_click()
    drain!()
    assert suite(ctx).reader_id == ctx.master.id

    {settings, _html} = open(ctx.master_conn, Routes.eval_suite_path("knowledge", "settings"))

    assert text(settings, "[data-testid=eval-settings] > p") =~
             "It reads as #{MishkaAutomation.People.display(ctx.master)}"

    {settings, _html} =
      open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge", "settings"))

    assert text(settings, "[data-testid=eval-settings] > p") =~ "It reads as a master's account"
  end

  test "another person of the site who ran it is named to a site admin", ctx do
    other = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    name = MishkaAutomation.People.display(other)
    {view, _html} = open(log_in(build_conn_for_host(), other))
    add_case!(view, note!(ctx, title: "Refund policy", text: "Refunds take fourteen days."))
    view |> element("[data-testid=eval-suite-run]") |> render_click()
    drain!()

    {settings, _html} =
      open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge", "settings"))

    assert text(settings, "[data-testid=eval-settings] > p") =~ "It reads as #{name}:"

    {runs, _html} = open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge", "runs"))
    assert text(runs, "[data-testid=eval-run]") =~ name
  end

  test "a case's drawer holds it back and removes it, asking first", ctx do
    note = note!(ctx, title: "Refund policy", text: "Refunds take fourteen days.")
    {view, _html} = open(ctx.site_admin_conn)
    add_case!(view, note)
    {view, _html} = open(ctx.site_admin_conn)

    view |> element("[data-testid=eval-case]") |> render_click()
    view |> element("[data-testid=eval-case-hold]") |> render_click()
    assert [%{held: true}] = Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)

    view |> element("[data-testid=eval-case-remove]") |> render_click()
    assert [_still] = Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)
    assert view |> render() |> unmarked() =~ "kept with its history for 90 days"
    render_submit(view, "question_confirm", %{})
    assert [] = Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    assert render(view) =~ "The case is back."
    assert [%{held: true}] = Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)
  end

  test "a case's drawer says where its note came and names every hit above it", ctx do
    for n <- 1..5,
        do:
          note!(ctx,
            title: "Refund days #{n}",
            text: "How many days do refunds take? Refunds take #{n} days, refunds days take."
          )

    note = note!(ctx, title: "Money back", text: "Refunds arrive in the bank.")
    index!(ctx.site)
    {view, _html} = open(ctx.site_admin_conn)
    add_case!(view, note)
    view |> element("[data-testid=eval-suite-run]") |> render_click()
    drain!()

    {view, _html} = open(ctx.site_admin_conn)
    view |> element("[data-testid=eval-case]") |> render_click()

    assert [result] =
             Ash.read!(MishkaAutomation.EvalResult, tenant: ctx.site.id, authorize?: false)

    assert %{"rank" => rank, "above" => titles, "title" => "Money back"} =
             MishkaAutomation.Test.Evals.verdict(result).evidence

    assert rank > 3
    assert length(titles) == rank - 1

    assert text(view, "[data-testid=eval-case-check]") == "This note is in the first 3 results"
    assert text(view, "[data-testid=eval-case-names]") == "Money back"

    assert text(view, "[data-testid=eval-case-expected]") =~ "Money back came at #{rank}"
    above = text(view, "[data-testid=eval-case-above] li")
    for title <- titles, do: assert(above =~ title)
    refute above =~ "Money back"
  end

  test "a run that could not run is told on top, with what to press, and counts nothing", ctx do
    note = note!(ctx, title: "Refund policy", text: "Refunds take fourteen days to arrive.")
    index!(ctx.site)
    suite = suite!(ctx.site, ctx.site_admin)
    case!(suite, "refunds", question: "how many days do refunds take", expect: [note])
    assert %{state: :done} = run!(suite)

    space = stub_embedder(ctx.site, [["refund", "money back"]])
    embed!(ctx.site)
    space = Ash.Seed.update!(space, %{model: "gone"})
    MishkaAutomation.Knowledge.Spaces.forget(ctx.site.id)
    assert %{state: :failed, cases: 0, model: nil, results: []} = run!(suite)

    for conn <- [ctx.master_conn, ctx.site_admin_conn] do
      {view, _html} = open(conn)
      assert text(view, "[data-testid=eval-suite-pill]") == "Not checked"
      told = text(view, "[data-testid=eval-suite-banner-could-not]")

      assert told =~
               "Not checked, since its last run could not run: Search by meaning cannot ask its model."

      assert told =~ "The last time it ran, 1 of 1 pass."

      assert view |> element("[data-testid=eval-suite-remedy]") |> render() =~
               Routes.settings_path("knowledge", "settings-knowledge-embeddings")

      {runs, _html} = open(conn, Routes.eval_suite_path("knowledge", "runs"))
      runs |> element("[data-testid=eval-run][data-state=failed]") |> render_click()

      assert text(runs, "[data-testid=eval-run-tried]") ==
               "No case was tried, so nothing of it counts."

      refute has_element?(runs, "[data-testid=eval-run-model]")
      refute text(runs, "[data-testid=eval-run-drawer-body]") =~ "Cases that pass"
    end

    Ash.Seed.update!(space, %{model: "concepts"})
    MishkaAutomation.Knowledge.Spaces.forget(ctx.site.id)
    {view, _html} = open(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=eval-suite-remedy]")
    view |> element("[data-testid=eval-suite-again]") |> render_click()
    drain!()
    assert %{state: :done, passing: 1} = last_run(suite)
  end

  test "a case names no note the person may not read", ctx do
    writer = [
      "admin:dashboard:automation:knowledge",
      "admin:dashboard:automation:knowledge:write"
    ]

    owner = MishkaAutomation.Test.Knowledge.reader(ctx.site, permissions: writer)
    other = MishkaAutomation.Test.Knowledge.reader(ctx.site, permissions: writer)
    hidden = note!(ctx, title: "Owner's own", text: "For one person.", actor: owner)
    seen = note!(ctx, title: "Everyone's", text: "For the site.")
    suite = suite!(ctx.site, ctx.site_admin)
    one = case!(suite, "one", question: "whose is it", expect: [hidden, seen])
    two = case!(suite, "two", question: "a page", expect: [%{title: "Opening hours"}])

    {names, reads} =
      queries(fn -> MishkaAutomation.Evals.named([one, two], other) end)

    assert names == %{
             one.id => ["A note you can't read", "Everyone's"],
             two.id => ["Opening hours"]
           }

    assert reads == ["mishka_automation_knowledge_notes"]
  end

  test "a case's note the person may not read is named as one, never by its id", ctx do
    writer = [
      "admin:dashboard:automation:knowledge",
      "admin:dashboard:automation:knowledge:write"
    ]

    owner = MishkaAutomation.Test.Knowledge.reader(ctx.site, permissions: writer)
    other = MishkaAutomation.Test.Knowledge.reader(ctx.site, permissions: writer)
    hidden = note!(ctx, title: "Owner's own", text: "For one person.", actor: owner)
    seen = note!(ctx, title: "Everyone's", text: "For the site.")

    options =
      MishkaAutomation.Knowledge.Eval.CaseForm.note_options(%{
        current_user: other,
        defaults: %{site_id: ctx.site.id, note_ids: [hidden.id, seen.id]},
        field_values: %{}
      })

    assert {"A note you can't read", hidden.id} in options
    assert {"Everyone's", seen.id} in options
    refute Enum.any?(options, &(elem(&1, 0) == "Owner's own"))
  end

  test "a person who only reads Knowledge sees the suite with no button to change it", ctx do
    reader =
      create_user_with_permissions!(["admin:dashboard:automation:knowledge:write"],
        site_id: ctx.site.id
      )

    conn = MishkaCmsCore.Test.Admin.log_in(MishkaCmsCore.Test.Admin.build_conn_for_host(), reader)
    {view, _html} = open(conn)

    refute has_element?(view, "[data-testid=eval-suite-add]")
    refute has_element?(view, "[data-testid=eval-suite-run]")

    {settings, _html} = open(conn, Routes.eval_suite_path("knowledge", "settings"))
    assert has_element?(settings, "[data-testid=eval-settings-read]")
  end

  test "a part with no suite, another site's suite and no id at all are not here", ctx do
    other = automation_site(%{})
    there = suite!(other.site, ctx.site_admin)

    for id <- ["bots", there.id, "nothing"] do
      {view, _html} = open(ctx.site_admin_conn, Routes.eval_suite_path(id))
      assert has_element?(view, "[data-testid=eval-suite-not-here]")
    end
  end

  test "a master on All sites opens a suite by its id, and a part's address leads to that suite of every site",
       ctx do
    suite = suite!(ctx.site, ctx.master)
    AdminSite.keep(ctx.master, AdminSite.all())

    {view, _html} = open(ctx.master_conn, Routes.eval_suite_path(suite.id))
    assert text(view, "h1") =~ "Knowledge search"
    assert text(view, "[data-testid=eval-suite]") =~ ctx.site.name

    assert {:error, {:live_redirect, %{to: to}}} =
             live(ctx.master_conn, Routes.eval_suite_path("knowledge"))

    assert to == Routes.evals_path(q: "Knowledge")
  end

  test "it belongs to Evals: its crumbs lead there for who may open it, and the menu marks it",
       ctx do
    {view, _html} = open(ctx.master_conn)
    assert has_element?(view, "a[href='#{Routes.evals_path()}']")
    assert %{mark: "automation.evals"} = item("automation.eval_suite")

    {view, _html} = open(ctx.site_admin_conn)
    refute has_element?(view, "[data-testid=eval-suite] a[href='#{Routes.evals_path()}']")
    assert text(view, "[data-testid=eval-suite]") =~ "Evals"
  end

  test "a suite a person made is deleted from its settings, asking first; a part's stays", ctx do
    {settings, _html} =
      open(ctx.site_admin_conn, Routes.eval_suite_path("knowledge", "settings"))

    assert text(settings, "[data-testid=eval-settings-delete]") =~ "cannot be deleted"
    refute has_element?(settings, "[data-testid=eval-suite-delete]")

    {:ok, made} =
      Scope.create(
        EvalSuite,
        :make,
        %{name: "Refunds", proves: "It finds the policy.", subject: "knowledge.search"},
        ctx.site_admin,
        ctx.site.id
      )

    {settings, _html} = open(ctx.site_admin_conn, Routes.eval_suite_path(made.id, "settings"))
    settings |> element("[data-testid=eval-suite-delete]") |> render_click()
    assert {:ok, _still} = Ash.get(EvalSuite, made.id, tenant: ctx.site.id, authorize?: false)
    render_click(settings, "question_confirm", %{})
    assert_redirect(settings, Routes.overview_path())
    assert {:error, _gone} = Ash.get(EvalSuite, made.id, tenant: ctx.site.id, authorize?: false)
  end

  defp item(key),
    do: Enum.find(MishkaAutomationWeb.SidebarMenu.items(), &(&1.key == key))
end
