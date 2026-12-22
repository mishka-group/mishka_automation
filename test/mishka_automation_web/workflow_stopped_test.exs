# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowStoppedTest do
  @moduledoc """
  A person who says no to a step's level card stops the run: the run, the workflow's banner, its
  line in the lists and the step in both lanes say that it was stopped, never that it failed or
  finished well, and no share counts it. As a master and as the site's admin.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Run.Page, as: RunPage

  @root "/admin/dashboard/automation"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    opts = [actor: admin, tenant: site.id]

    step = %{
      "id" => "send",
      "group" => "main",
      "type" => "http",
      "name" => "Tell the shop",
      "settings" => %{"url" => "https://example.com", "method" => "POST"}
    }

    draft = %{
      "meta" => %{"name" => "Low stock"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [step]
    }

    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts)
    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, site.id)
    conns = for person <- [admin, master], do: log_in(build_conn_for_host(), person)

    %{opts: opts, workflow: workflow, conns: conns}
  end

  defp refused!(ctx) do
    run = start_run!(%{workflow_id: ctx.workflow.id}, ctx.opts)
    drain()
    [card] = for wait <- MishkaAutomation.list_waits!(ctx.opts), wait.run_id == run.id, do: wait
    assert card.decision["level_gate"]

    MishkaAutomation.answer_wait!(
      card,
      %{"answer" => "rejected", "note" => "Not this week."},
      ctx.opts
    )

    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts ++ [load: [:shown_state]])
  end

  test "the workflow and its run say it was stopped, and neither says well or failed", ctx do
    run = refused!(ctx)
    assert run.shown_state == :stopped

    for conn <- ctx.conns do
      {:ok, view, _html} = live(conn, "#{@root}/workflows/#{ctx.workflow.id}")
      render_async(view)
      banner = view |> element("[data-testid=workflow-banner]") |> render() |> unmarked()

      assert banner =~ ~s(data-kind="stopped")
      assert banner =~ "Run ##{run.number} was stopped just now."
      assert banner =~ "was not let run: Not this week."
      assert banner =~ "1 run today · n/a of the last 20 finished well"
      refute banner =~ "Healthy"

      page = render(view)
      assert page =~ "Stopped here"
      refute page =~ "Failed here"

      view |> element("[data-testid=lane-step-send]") |> render_click()
      assert has_element?(view, "[data-testid=step-drawer-error]", "Not this week")
      assert render(view) =~ "Why it stopped"

      {:ok, list, _html} = live(conn, "#{@root}/workflows")
      assert list |> render_async() |> unmarked() =~ "Stopped just now"

      {:ok, page, _html} = live(conn, "#{@root}/runs/#{run.id}")
      assert has_element?(page, "[data-testid=run-state]", "Stopped")
    end

    {:ok, read} = RunPage.read(run.id, ctx.admin)
    assert [%{id: "send", state: :stopped}] = RunPage.lane(read)
  end

  test "its row says so too after more runs of the same day", ctx do
    refused!(ctx)
    refused!(ctx)

    for conn <- ctx.conns do
      {:ok, list, _html} = live(conn, "#{@root}/workflows")
      row = list |> render_async() |> unmarked()
      assert row =~ "Stopped just now"
      refute row =~ "2 runs today"
    end
  end
end
