# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ConnectionSkipsPageTest do
  @moduledoc """
  What the pages say while a workflow skips its runs because a connection is refused (ADR 0020):
  the workflow's banner names the connection and opens it, a skipped run says why and can be run
  again, the Runs list filters skipped runs, and the Settings tab keeps the workflow's own number,
  empty for the site's.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Settings.Defaults

  @engine %{private: %{ash_oban?: true}}

  setup :set_req_test_to_shared
  setup :serve_localhost!

  setup %{site: site} do
    stub_net(&Plug.Conn.send_resp(&1, 401, "no"))
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Shop"}, opts)

    connection =
      MishkaAutomation.create_connection!(
        %{
          name: "Warehouse API",
          kind: "api_key",
          base_url: "https://93.184.215.14",
          secret: "wh-9f3c-secret"
        },
        opts
      )

    draft = %{
      "meta" => %{"name" => "Ask the warehouse"},
      "triggers" => [%{"type" => "schedule", "settings" => %{"cron" => "* * * * *"}}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "stock",
          "group" => "main",
          "type" => "http",
          "name" => "Read the stock",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"connection" => "Warehouse API", "url" => "/stock", "method" => "GET"}
        }
      ]
    }

    workflow =
      %{project_id: project.id, draft: draft} |> published_workflow!(opts) |> at_level!(4)

    [row] = MishkaAutomation.list_triggers!(workflow.id, opts)

    %{admin: admin, opts: opts, connection: connection, workflow: workflow, row: row}
  end

  defp fire!(ctx) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(ctx.row, %{event_id: Ash.UUID.generate()},
        tenant: ctx.site.id,
        context: @engine
      )

    drain()
    signal
  end

  defp skipped!(ctx) do
    MishkaAutomation.update_workflow_settings!(ctx.workflow, %{refused_before_skip: 1}, ctx.opts)
    fire!(ctx)
    fire!(ctx)
  end

  @tag :capture_log
  test "the workflow's banner names the refused connection and opens it", ctx do
    skipped!(ctx)

    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

    assert Ash.get!(MishkaAutomation.Workflow, ctx.workflow.id,
             tenant: ctx.site.id,
             authorize?: false,
             load: [:shown_state]
           ).shown_state == :failing

    banner = "[data-testid=workflow-banner][data-kind=skipping]"

    assert has_element?(
             view,
             banner,
             words(~s(Skipping runs: the connection "Warehouse API" is refused.))
           )

    assert has_element?(view, banner, words("Test it or save a new secret."))

    assert unmarked(
             view
             |> element("#{banner} [data-testid=workflow-open-connection]")
             |> render_click()
             |> follow_redirect(ctx.conn)
             |> elem(2)
           ) =~ "Warehouse API"
  end

  @tag :capture_log
  test "kept waiting: the banner says that starts will wait, then how many do and for what",
       ctx do
    keep = %{refused_before_skip: 1, while_refused: :wait}
    MishkaAutomation.update_workflow_settings!(ctx.workflow, keep, ctx.opts)
    path = "/admin/dashboard/automation/workflows/#{ctx.workflow.id}"
    fire!(ctx)

    {:ok, view, _html} = live(ctx.conn, path)
    banner = "[data-testid=workflow-banner][data-kind=skipping]"

    assert has_element?(
             view,
             banner,
             words(~s(New starts will wait: the connection "Warehouse API"))
           )

    assert %{outcome: :queued} = fire!(ctx)
    {:ok, view, _html} = live(ctx.conn, path)
    refute has_element?(view, banner)
    html = view |> render() |> unmarked()
    assert html =~ "1 start waits"

    assert html =~
             "What waits goes on when a test of the connection passes or it gets a new secret."

    assert has_element?(
             view,
             "a[data-testid=needs-open][href*='/settings/connections/#{ctx.connection.slug}']"
           )
  end

  # Three refused calls, so the next starts of its triggers wait for the connection.
  defp refused!(ctx, settings) do
    keep = Map.merge(%{refused_before_skip: 1, while_refused: :wait}, settings)
    MishkaAutomation.update_workflow_settings!(ctx.workflow, keep, ctx.opts)
    fire!(ctx)
  end

  defp shown(ctx, id),
    do: Ash.get!(MishkaAutomation.Run, id, Keyword.put(ctx.opts, :load, [:shown_state]))

  @tag :capture_log
  test "starts that wait are no failure and wait for the live version's own connection", ctx do
    %{run_id: failed} = refused!(ctx, %{})
    [first, second] = for _start <- 1..2, do: fire!(ctx)

    assert {shown(ctx, first.run_id).shown_state, shown(ctx, second.run_id).shown_state} ==
             {:needs, :needs}

    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

    for user <- [ctx.admin, master], tab <- ["", "?tab=triggers"] do
      conn = build_conn_for_host() |> log_in(user)

      {:ok, view, _html} =
        live(conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}#{tab}")

      render_async(view)
      assert has_element?(view, "[data-testid=workflow-needs-title]", words("2 starts wait"))

      assert has_element?(
               view,
               "[data-testid=workflow-needs-then]",
               words("Starts go on in order when it is back")
             )

      refute has_element?(view, "[data-testid=workflow-banner][data-kind=failing]")

      # The failure before them is said and opens.
      assert has_element?(view, "[data-testid=workflow-needs-failed]", "401")
      assert has_element?(view, "[data-testid=workflow-open-failed-run][href*='#{failed}']")
    end

    by_hand = start_run!(%{workflow_id: ctx.workflow.id, input: %{}}, ctx.opts)
    drain()
    ended = shown(ctx, by_hand.id)
    assert ended.shown_state == :fail, "a run by hand begins, and meets the refusal at its step"
    assert ended.error =~ "401"

    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

    assert has_element?(
             view,
             "[data-testid=workflow-open-failed-run][href*='#{by_hand.id}']"
           )
  end

  @tag :capture_log
  test "a skipped run says why, can be run again, and the Runs list filters it", ctx do
    %{run_id: id, note: note} = skipped!(ctx)

    {:ok, view, _html} = live(ctx.conn, "/admin/dashboard/automation/runs/#{id}")
    assert has_element?(view, "[data-testid=run-skipped-text]", note)
    assert has_element?(view, "[data-testid=run-again-panel]", "Run again")

    {:ok, runs, _html} = live(ctx.conn, "/admin/dashboard/automation/runs?state=skipped")
    render_async(runs)
    render_async(runs)
    assert has_element?(runs, "[data-testid=run-row][data-state=skipped]")
    refute has_element?(runs, "[data-testid=run-row][data-state=fail]")
  end

  test "a master and the site's admin choose to keep the starts waiting", ctx do
    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

    for {user, kept} <- [{ctx.admin, "wait"}, {master, "skip"}, {master, "wait"}] do
      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(user)
        |> live("/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=settings")

      render_async(view)
      assert has_element?(view, "[id^=workflow-settings]", "While a connection is refused")

      view
      |> form("[id^=workflow-settings] form")
      |> render_submit(%{"form" => %{"while_refused" => kept}})

      workflow =
        Ash.get!(MishkaAutomation.Workflow, ctx.workflow.id,
          tenant: ctx.site.id,
          authorize?: false
        )

      assert to_string(workflow.while_refused) == kept
    end
  end

  test "the Settings tab keeps its own number, empty for the site's", ctx do
    MishkaCmsCore.Settings.put(Defaults.setting_keys().refused_before_skip, 4,
      site_id: ctx.site.id
    )

    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=settings")

    render_async(view)
    field = "[id^=workflow-settings][id$=-field-refused_before_skip]"
    assert has_element?(view, field <> " option[value='']", words("The site default, 4 in a row"))

    view
    |> form("[id^=workflow-settings] form")
    |> render_submit(%{"form" => %{"refused_before_skip" => "5"}})

    saved = Ash.reload!(ctx.workflow, authorize?: false)
    assert saved.refused_before_skip == 5
    assert Defaults.refused_before_skip(saved) == 5
  end
end
