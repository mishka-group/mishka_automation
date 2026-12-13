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
          base_url: "http://93.184.215.14",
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
