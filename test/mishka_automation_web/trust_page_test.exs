# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TrustPageTest do
  @moduledoc """
  Trust and budgets (#37): the ladder counts the workflows of each level, the requests to go up
  are listed with their gate, a line is put on record from its drawer, Raise approves a request
  whose gate is full (and says what is missing otherwise), Refuse keeps the reason in the ledger,
  and the ledger is kept by kind and found by words. A site admin reads only their site; a master
  on All sites reads every site, each row with its site.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.{LevelChange, Repo, Scope, Wait, Workflow}
  alias MishkaAutomation.Workflow.Trust

  @path "/admin/dashboard/automation/trust"
  @lines ~w(scope failures silent undo)

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    %{admin: admin, workflow: workflow, opts: [actor: admin, tenant: site.id]}
  end

  defp earned!(workflow) do
    for number <- 1..Trust.rule().runs do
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

    {:ok, _archived} = Scope.update(ctx.workflow, :archive, %{reason: "Old"}, ctx.admin)
    view = open(as(ctx.admin))
    assert has_element?(view, "[data-testid=trust-level-2-count]", "0")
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
    assert has_element?(view, "[data-testid=trust-ledger-empty]")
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
    assert [entry] = texts(view, "[data-testid=trust-ledger-entry]")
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

  test "the budget parts are samples whose presses say so", ctx do
    view = open(as(ctx.admin))

    assert has_element?(view, "[data-testid=trust-budget-month]")
    view |> element("[data-testid=trust-budget-view-today]") |> render_click()
    assert has_element?(view, "[data-testid=trust-budget-today]")
    view |> element("[data-testid=trust-new-budget]") |> render_click()
    assert render(view) =~ "Budgets come with the AI steps."
  end
end
