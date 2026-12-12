# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TrustPageTest do
  @moduledoc """
  Trust and budgets (#37): the ladder counts the workflows of each level, the requests to go up
  are listed with their gate, a line is put on record from its drawer, Raise approves a request
  whose gate is full (and says what is missing otherwise), Refuse keeps the reason in the ledger,
  Undo on either toast takes the answer back for the person who gave it, a moment after, and the
  ledger is kept by kind and found by words, the reader's own entries saying "You". What each
  level may do is the engine's own rule, a kind's drawer naming its step types and this month's
  calls. A site admin reads only their site; a master on All sites reads every site, each row with
  its site.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{LevelChange, People, Repo, Scope, Wait, Workflow}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index

  @path "/admin/dashboard/automation/trust"
  @lines ~w(scope failures silent undo)

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    %{admin: admin, workflow: workflow, opts: [actor: admin, tenant: site.id]}
  end

  defp earned!(workflow) do
    for number <- 1..Trust.rule(nil).runs do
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

  defp ask!(workflow, admin) do
    fresh = Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false)

    {:ok, _asked} =
      Scope.update(
        fresh,
        :ask_level,
        %{to_id: admin.id, reason: "Weeks without a wrong action"},
        admin
      )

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
      Enum.reduce(@lines, card, fn line, card ->
        {:ok, put} =
          Scope.update(card, :put_evidence, %{line: line, text: "Seen on run #12."}, person)

        put
      end)

    until = DateTime.add(DateTime.utc_now(), 30, :day)
    {:ok, put} = Scope.update(card, :put_evidence, %{line: "expiry", until: until}, person)
    put
  end

  defp level(workflow),
    do: Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false).level

  defp ledger(workflow) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind != :created)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
  end

  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  test "the ladder counts the site's workflows by level, archived ones left out", ctx do
    view = open(as(ctx.admin))

    assert has_element?(view, "[data-testid=trust-level-2-count]", "1")
    assert has_element?(view, "[data-testid=trust-level-1-count]", "0")
    assert has_element?(view, "[data-testid=trust-gate-empty]", "Every request is answered")
    assert has_element?(view, "[data-testid=trust-asks-empty]")
    assert has_element?(view, "[data-testid=trust-ledger-empty]", "Nothing in the ledger yet")

    {:ok, _archived} = Scope.update(ctx.workflow, :archive, %{reason: "Old"}, ctx.admin)
    view = open(as(ctx.admin))
    assert has_element?(view, "[data-testid=trust-level-2-count]", "0")
  end

  # A table renamed inside the test's transaction: every read of it fails until it is named back,
  # and the rollback at the end of the test undoes both.
  defp rename!(from, to),
    do: Ecto.Adapters.SQL.query!(Repo, "ALTER TABLE #{from} RENAME TO #{to}")

  test "the top and the ledger each show their own error with Try again, which reads only it again",
       ctx do
    ref = watch_telemetry([Index.read_failed_event()])
    rename!("mishka_automation_block_rules", "mishka_automation_block_rules_gone")

    log = capture_log(fn -> send(self(), {:view, open(as(ctx.admin))}) end)
    assert_received {:view, view}
    assert log =~ "The Trust page could not read its top"
    assert_received {_event, ^ref, %{count: 1}, %{part: :top}}

    assert has_element?(view, "[data-testid=panel-top-error]", "could not be read")
    refute has_element?(view, "[data-testid=trust-ladder]")
    refute has_element?(view, "[data-testid=trust-blocked]")
    assert has_element?(view, "[data-testid=trust-ledger-empty]")

    rename!("mishka_automation_block_rules_gone", "mishka_automation_block_rules")
    view |> element("[data-testid=panel-top-retry]") |> render_click()
    render_async(view)

    refute has_element?(view, "[data-testid=panel-top-error]")
    assert has_element?(view, "[data-testid=trust-level-2-count]", "1")
    assert has_element?(view, "[data-testid=trust-blocked]")

    rename!("mishka_automation_level_changes", "mishka_automation_level_changes_gone")

    log =
      capture_log(fn ->
        view |> element("[data-testid=trust-ledger-kind-raised]") |> render_click()
        render_async(view)
      end)

    assert log =~ "The Trust page could not read its ledger"
    assert_received {_event, ^ref, %{count: 1}, %{part: :ledger}}
    assert has_element?(view, "[data-testid=trust-ledger-error]", "could not be read")
    refute has_element?(view, "[data-testid=trust-ledger-empty]")
    assert has_element?(view, "[data-testid=trust-level-2-count]", "1")

    rename!("mishka_automation_level_changes_gone", "mishka_automation_level_changes")
    view |> element("[data-testid=trust-ledger-retry]") |> render_click()
    render_async(view)

    refute has_element?(view, "[data-testid=trust-ledger-error]")
    assert has_element?(view, "[data-testid=trust-ledger-empty]")
  end

  test "a request is listed with its gate; a line's drawer puts the proof on record", ctx do
    card = ctx.workflow |> earned!() |> ask!(ctx.admin)
    view = open(as(ctx.admin))

    assert texts(view, "[data-testid=trust-ask] span.block.font-bold") == ["Nightly check"]
    assert has_element?(view, "[data-testid=trust-gate-name]", "Nightly check")
    assert has_element?(view, "[data-testid=trust-gate-count]", "3 of 8 on record")

    assert has_element?(
             view,
             "[data-testid=trust-raise][data-ready=false]",
             "Evidence is missing"
           )

    view
    |> element("[data-testid=trust-gate-line]", "Scope, and what stays out")
    |> render_click()

    assert has_element?(view, "[data-testid=trust-drawer-line-text]", "Not on record yet.")
    view |> element("[data-testid=trust-record]") |> render_click()

    view
    |> form("[id^=trust-record-window-form] form")
    |> render_submit(%{"form" => %{"text" => "Only the blog of this site.", "at" => "today"}})

    assert render(view) =~ "is on record."
    assert has_element?(view, "[data-testid=trust-gate-count]", "4 of 8 on record")

    assert request(ctx.workflow).decision["evidence"]["scope"]["text"] ==
             "Only the blog of this site."

    assert card.id == request(ctx.workflow).id
  end

  test "Raise with a line missing says which ones, and changes nothing", ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin)
    view = open(as(ctx.admin))

    view |> element("[data-testid=trust-raise]") |> render_click()

    assert render(view) =~ "A promotion without evidence is refused. Not on record yet:"
    assert render(view) =~ "A tested undo"
    assert level(ctx.workflow) == 2
  end

  test "Raise with the gate full asks, then raises it and writes the ledger", ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
    view = open(as(ctx.admin))

    assert has_element?(
             view,
             "[data-testid=trust-raise][data-ready=true]",
             "Raise to level 3 until"
           )

    view |> element("[data-testid=trust-raise]") |> render_click()
    render_submit(view, "question_confirm", %{})

    assert render(view) =~ "is at level 3 until"
    assert level(ctx.workflow) == 3
    assert [%{kind: :raised, from: 2, level: 3}] = ledger(ctx.workflow)
    assert has_element?(view, "[data-testid=trust-gate-empty]")
    assert has_element?(view, "[data-testid=trust-ledger-entry][data-kind=raised]")
    assert has_element?(view, "[data-testid=trust-level-3-count]", "1")
  end

  test "a level card says its gate's lines and, on Decisions, the day the raise ends", ctx do
    card = ctx.workflow |> earned!() |> ask!(ctx.admin)
    lines = Trust.required_lines(Trust.rule(ctx.site.id), card.decision["to"])
    assert card.decision["why"] =~ "a gate with all #{length(lines)} lines on record"

    decisions = "/admin/dashboard/automation/decisions"
    view = open(as(ctx.admin), decisions)

    assert has_element?(
             view,
             "[data-testid=chosen-trust]",
             "until its expiry date, which is not on record yet"
           )

    assert has_element?(view, "[data-testid=chosen-missing]", "A tested undo")
    assert has_element?(view, "[data-testid=chosen-approve][disabled]")
    assert has_element?(view, "[data-testid=phone-approve][disabled]")

    assert has_element?(
             view,
             ~s([data-testid=chosen-missing-open][href="/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=trust"])
           )

    card = record_all!(card, ctx.admin)
    day = MishkaAutomationWeb.Trust.Page.day(Trust.until(card.decision["evidence"]))
    view = open(as(ctx.admin), decisions)
    assert has_element?(view, "[data-testid=chosen-trust]", "raises it one level until #{day}.")
    refute has_element?(view, "[data-testid=chosen-missing]")
    refute has_element?(view, "[data-testid=chosen-approve][disabled]")
  end

  test "Refuse needs a reason, keeps it in the ledger, and the level stays", ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin)
    view = open(as(ctx.admin))

    view |> element("[data-testid=trust-refuse]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => ""})
    assert request(ctx.workflow).state == :open

    render_submit(view, "question_confirm", %{"reason" => "The undo was never tried"})

    assert render(view) =~ "stays at level 2."
    assert level(ctx.workflow) == 2
    assert [%{kind: :refused, reason: "The undo was never tried"}] = ledger(ctx.workflow)
  end

  test "a publisher who may not raise sees the refusal of Raise", ctx do
    publisher =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    {:ok, _member} =
      MishkaAutomation.add_member(
        %{project_id: ctx.workflow.project_id, user_id: publisher.id, role: :publisher},
        ctx.opts
      )

    ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
    view = open(as(publisher))
    view |> element("[data-testid=trust-raise]") |> render_click()
    render_submit(view, "question_confirm", %{})

    assert level(ctx.workflow) == 2
    assert request(ctx.workflow).state == :open
  end

  test "the ledger is kept by kind and found by words", ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin)
    card = request(ctx.workflow)
    answer = %{"answer" => "rejected", "note" => "Not yet", "reason_kind" => "other"}
    {:ok, _refused} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)
    fresh = Ash.get!(Workflow, ctx.workflow.id, tenant: ctx.site.id, authorize?: false)

    {:ok, _lowered} =
      Scope.update(fresh, :lower_level, %{level: 1, reason: "Quiet week"}, ctx.admin)

    view = open(as(ctx.admin))
    assert length(texts(view, "[data-testid=trust-ledger-entry]")) == 2
    assert has_element?(view, "[data-testid=trust-ledger-kind-refused]", "1")

    view |> element("[data-testid=trust-ledger-kind-dropped]") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=trust-ledger-entry][data-kind=dropped]")
    refute has_element?(view, "[data-testid=trust-ledger-entry][data-kind=refused]")

    view = open(as(ctx.admin), @path <> "?q=not+yet")
    assert [entry] = texts(view, "[data-testid=trust-ledger-entry]")
    assert entry =~ "Not yet"

    view = open(as(ctx.admin), @path <> "?q=nothing-like-this")
    assert has_element?(view, "[data-testid=trust-ledger-empty]", "Nothing in the ledger matches")
  end

  test "a site admin reads only their site; a master on All sites reads every site with its name",
       ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin)
    other = create_site!(name: "shop")
    %{admin: other_admin, workflow: there} = live_workflow(%{"type" => "manual"}, site: other)
    there |> earned!() |> ask!(other_admin)

    view = open(as(ctx.admin))
    assert length(texts(view, "[data-testid=trust-ask]")) == 1

    view = open(ctx.conn)
    assert length(texts(view, "[data-testid=trust-ask]")) == 2
    assert has_element?(view, "[data-testid=trust-ask] [data-role=site-label]", "shop")

    {:ok, _lowered} =
      Scope.update(there, :lower_level, %{level: 1, reason: "Quiet week"}, other_admin)

    view = open(ctx.conn)
    entries = texts(view, "[data-testid=trust-ledger-entry]")
    assert [entry] = Enum.filter(entries, &(&1 =~ "Quiet week"))
    assert Enum.any?(entries, &(&1 =~ "Closed: the workflow moved to level 1."))
    assert entry =~ "shop"
    assert entry =~ MishkaAutomation.People.display(other_admin.email)
    refute entry =~ "someone"

    view = open(as(ctx.admin))
    assert texts(view, "[data-testid=trust-ledger-entry]") == []
  end

  test "a raise made elsewhere shows here live", ctx do
    card = ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
    view = open(as(ctx.admin))
    assert has_element?(view, "[data-testid=trust-ask]")

    ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])

    {:ok, _answered} =
      Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

    assert_receive {_event, ^ref, _measurements, _metadata}

    refute has_element?(view, "[data-testid=trust-ask]")
    assert has_element?(view, "[data-testid=trust-level-3-count]", "1")
  end

  test "what each level may do is the engine's rule; a kind's drawer has its steps and calls",
       ctx do
    view = open(as(ctx.admin))

    assert length(texts(view, "[data-testid=trust-kind]")) == 5

    assert has_element?(
             view,
             "[data-testid=trust-kind][phx-value-key=failed] [data-testid=trust-kind-sample]"
           )

    refute has_element?(
             view,
             "[data-testid=trust-kind][phx-value-key=read] [data-testid=trust-kind-sample]"
           )

    view |> element("[data-testid=trust-kind][phx-value-key=outside]") |> render_click()

    assert has_element?(view, "[data-testid=trust-drawer-kind-steps]", "http")
    assert has_element?(view, "[data-testid=trust-drawer-kind-month]", "No calls this month yet")
  end

  test "a rule added from its form is blocked at every level; its drawer lifts it after asking",
       ctx do
    view = open(as(ctx.admin))
    assert has_element?(view, "[data-testid=trust-blocked-empty]")

    view |> element("[data-testid=trust-blocked-add]") |> render_click()

    view
    |> form("[id^=trust-block-form] form")
    |> render_submit(%{"form" => %{"pattern" => "deploy.*", "why" => "A person deploys."}})

    assert render(view) =~ "is blocked at every level."
    assert has_element?(view, "[data-testid=trust-blocked-rule]", "never tried this month")

    view |> element("[data-testid=trust-blocked-rule]", "deploy.*") |> render_click()
    assert has_element?(view, "[data-testid=trust-drawer-blocked]", "A person deploys.")
    assert has_element?(view, "[data-testid=trust-drawer-blocked]", "Nobody has tried it.")

    view |> element("[data-testid=trust-blocked-lift]") |> render_click()
    render_submit(view, "question_confirm", %{})

    assert render(view) =~ "is lifted."
    assert has_element?(view, "[data-testid=trust-blocked-empty]")
    assert Ash.read!(MishkaAutomation.BlockRule, ctx.opts) == []
  end

  test "a rule for a pattern already blocked says so under the pattern", ctx do
    {:ok, _rule} = MishkaAutomation.block_step("deploy.*", "A person deploys.", ctx.opts)
    view = open(as(ctx.admin))
    view |> element("[data-testid=trust-blocked-add]") |> render_click()

    view
    |> form("[id^=trust-block-form] form")
    |> render_submit(%{"form" => %{"pattern" => "deploy.*", "why" => "Twice."}})

    assert render(view) =~ "This is already blocked."
    assert [_one] = Ash.read!(MishkaAutomation.BlockRule, ctx.opts)
  end

  test "a master on All sites sees every site's rules with their site", ctx do
    {:ok, _rule} = MishkaAutomation.block_step("http", "No calls out.", ctx.opts)
    other = create_site!(name: "shop")

    {:ok, _rule} =
      MishkaAutomation.block_step("deploy.*", "A person deploys.",
        tenant: other.id,
        authorize?: false
      )

    view = open(ctx.conn)
    assert length(texts(view, "[data-testid=trust-blocked-rule]")) == 2
    assert has_element?(view, "[data-testid=trust-blocked-rule]", "shop")

    view = open(as(ctx.admin))
    assert texts(view, "[data-testid=trust-blocked-rule]") |> length() == 1
  end

  test "the budget parts are samples whose presses say so", ctx do
    view = open(as(ctx.admin))

    assert has_element?(view, "[data-testid=trust-budget-month]")

    assert has_element?(
             view,
             "[data-testid=trust-budget-month] [data-testid=trust-budget-month-sample]"
           )

    view |> element("[data-testid=trust-budget-view-today]") |> render_click()
    assert has_element?(view, "[data-testid=trust-budget-today]")
    view |> element("[data-testid=trust-new-budget]") |> render_click()
    assert render(view) =~ "Budgets come with the AI steps."
  end

  defp refuse!(card, person) do
    answer = %{"answer" => "rejected", "note" => "Not yet", "reason_kind" => "other"}
    {:ok, refused} = Scope.update(card, :answer, %{answer: answer}, person)
    refused
  end

  defp raiser!(site),
    do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

  test "the reader's own entries say You; another person reads the name", ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin) |> refuse!(ctx.admin)
    name = People.display(ctx.admin.email)

    view = open(as(ctx.admin))
    assert texts(view, "[data-testid=trust-ledger-why]") == ["By you: Not yet"]
    view |> element("[data-testid=trust-ledger-entry]") |> render_click()
    assert has_element?(view, "[data-testid=trust-drawer-entry]", "You")
    assert texts(view, "[data-testid=trust-drawer-entry-why]") == ["Not yet"]

    view = open(as(raiser!(ctx.site)))
    assert texts(view, "[data-testid=trust-ledger-why]") == ["Refused by #{name}: Not yet"]
    view |> element("[data-testid=trust-ledger-entry]") |> render_click()
    assert has_element?(view, "[data-testid=trust-drawer-entry]", name)
    refute has_element?(view, "[data-testid=trust-drawer-entry]", "You")
    assert texts(view, "[data-testid=trust-drawer-entry-why]") == ["Not yet"]

    tab = "/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=trust"
    view = open(as(ctx.admin), tab)
    assert has_element?(view, "[data-testid=trust-history-entry]", "By you: Not yet")

    view = open(as(raiser!(ctx.site)), tab)
    assert has_element?(view, "[data-testid=trust-history-entry]", "Refused by #{name}: Not yet")
  end

  test "Undo on the raise's toast puts the level back and opens the request with its evidence",
       ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
    view = open(as(ctx.admin))

    view |> element("[data-testid=trust-raise]") |> render_click()
    render_submit(view, "question_confirm", %{})
    assert level(ctx.workflow) == 3

    ref = watch_telemetry([[:mishka_cms, :automation_card, :undone]])
    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    assert_receive {_event, ^ref, %{count: 1}, %{kind: "approved"}}

    assert render(view) =~ "is at level 2 again, and its request is open."
    assert level(ctx.workflow) == 2
    assert request(ctx.workflow).state == :open

    assert [%{kind: :undone, from: 3, level: 2} = undo, %{kind: :raised} = raised] =
             ledger(ctx.workflow)

    assert undo.by_id == ctx.admin.id
    assert undo.evidence["undoes"] == raised.id
    assert has_element?(view, "[data-testid=trust-gate-count]", "8 of 8 on record")
    assert has_element?(view, "[data-testid=trust-raise][data-ready=true]")
    assert has_element?(view, "[data-testid=trust-ledger-why]", "Taken back by you")
  end

  test "Undo on the refusal's toast opens the request again and the level stays", ctx do
    ctx.workflow |> earned!() |> ask!(ctx.admin)
    view = open(as(ctx.admin))

    view |> element("[data-testid=trust-refuse]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Not yet"})
    assert request(ctx.workflow).state == :answered

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()

    assert render(view) =~ "is open again."
    assert request(ctx.workflow).state == :open
    assert level(ctx.workflow) == 2
    assert [%{kind: :undone, from: 2, level: 2}, %{kind: :refused}] = ledger(ctx.workflow)
    assert has_element?(view, "[data-testid=trust-ask]")
  end

  test "only the person who answered takes it back, and only a moment after", ctx do
    card = ctx.workflow |> earned!() |> ask!(ctx.admin) |> record_all!(ctx.admin)
    {:ok, done} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

    assert {:error, error} = Scope.update(done, :undo_level_answer, %{}, raiser!(ctx.site))
    assert Exception.message(error) =~ "Only the person who answered it"

    publisher =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, _refused} = Scope.update(done, :undo_level_answer, %{}, publisher)

    Repo.query!(
      "UPDATE mishka_automation_waits SET answered_at = answered_at - interval '1 hour' WHERE id = $1",
      [Ecto.UUID.dump!(done.id)]
    )

    late = Ash.get!(Wait, done.id, tenant: ctx.site.id, authorize?: false)
    assert {:error, error} = Scope.update(late, :undo_level_answer, %{}, ctx.admin)
    assert Exception.message(error) =~ "too late"

    assert level(ctx.workflow) == 3
    assert request(ctx.workflow).state == :answered
    assert [%{kind: :raised}] = ledger(ctx.workflow)
  end

  describe "Export the ledger" do
    defp lower!(workflow, person) do
      fresh = Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false)

      {:ok, lowered} =
        Scope.update(fresh, :lower_level, %{level: 1, reason: "Quiet week"}, person)

      lowered
    end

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

    test "Export downloads the ledger as the page keeps it and the bell keeps the link", ctx do
      ctx.workflow |> earned!() |> ask!(ctx.admin) |> refuse!(ctx.admin)
      lower!(ctx.workflow, ctx.admin)

      view = open(as(ctx.admin), @path <> "?kind=dropped")
      view |> element("[data-testid=trust-ledger-export]") |> render_click()

      assert render(view) =~
               "The ledger was exported: 1 entry as a CSV file. A link is in your notifications."

      src = download_src(view)
      conn = build_conn_for_host() |> log_in(ctx.admin) |> get(src)
      [header, row] = conn |> response(200) |> csv()

      assert header == "when,kind,level,what,by,why,evidence"
      assert row =~ ",dropped,1,Nightly check dropped 2 to 1,"
      assert row =~ People.display(ctx.admin.email)
      refute row =~ "You"
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ "ledger-"

      assert [%{link: ^src} = notice] =
               MishkaCmsCore.Notify.Notification
               |> Ash.Query.filter(
                 user_id == ^ctx.admin.id and type == "automation:trust:ledger_export_ready"
               )
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert MishkaCmsCore.Notify.download?(notice)

      assert_error_sent(404, fn ->
        build_conn_for_host() |> log_in(raiser!(ctx.site)) |> get(src)
      end)
    end

    test "Export with no matching entry says there is nothing to export and makes no file", ctx do
      lower!(ctx.workflow, ctx.admin)

      view = open(as(ctx.admin), @path <> "?kind=refused")
      view |> element("[data-testid=trust-ledger-export]") |> render_click()

      assert render(view) =~ "There is nothing to export."
      refute has_element?(view, "[data-testid=trust-ledger-download]")
      assert has_element?(view, "[data-testid=trust-ledger-export]")
      assert [] = Ash.read!(MishkaAutomation.LedgerExport, ctx.opts)

      assert [] =
               MishkaCmsCore.Notify.Notification
               |> Ash.Query.filter(
                 user_id == ^ctx.admin.id and type == "automation:trust:ledger_export_ready"
               )
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    test "the foot says older entries are in the export", ctx do
      lower!(ctx.workflow, ctx.admin)
      view = open(as(ctx.admin))

      assert has_element?(
               view,
               "[data-testid=trust-ledger-foot]",
               "Showing 1 of 1 entries since the site began. Older ones are in the export."
             )
    end

    test "a site admin exports only their site; a master on All sites every site, with its name",
         ctx do
      lower!(ctx.workflow, ctx.admin)
      other = create_site!(name: "shop")
      %{admin: other_admin, workflow: there} = live_workflow(%{"type" => "manual"}, site: other)
      lower!(there, other_admin)

      own = MishkaAutomation.make_ledger_export!(%{}, ctx.opts)
      assert own.count == 1
      refute own.body =~ "shop"

      assert {:error, %Ash.Error.Invalid{} = error} =
               MishkaAutomation.make_ledger_export(%{}, actor: ctx.admin, tenant: other.id)

      assert Exception.message(error) =~ "only the ledger of your own site"

      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(as(master))
      view |> element("[data-testid=trust-ledger-export]") |> render_click()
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

      picker = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(picker, ctx.site.id)
      view = open(as(picker))
      view |> element("[data-testid=trust-ledger-export]") |> render_click()
      assert render(view) =~ "1 entry as a CSV file"

      [header, _row] =
        build_conn_for_host()
        |> log_in(picker)
        |> get(download_src(view))
        |> response(200)
        |> csv()

      refute header =~ "site"
    end

    test "a file is swept after 7 days", ctx do
      lower!(ctx.workflow, ctx.admin)
      kept = MishkaAutomation.make_ledger_export!(%{}, ctx.opts)
      old = MishkaAutomation.make_ledger_export!(%{}, ctx.opts)
      Ash.Seed.update!(old, %{expires_at: DateTime.add(DateTime.utc_now(), -1, :minute)})

      AshOban.Test.schedule_and_run_triggers({MishkaAutomation.LedgerExport, :sweep},
        with_recursion: true
      )

      assert [%{id: id}] = Ash.read!(MishkaAutomation.LedgerExport, ctx.opts)
      assert id == kept.id
    end
  end
end
