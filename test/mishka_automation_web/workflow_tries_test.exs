# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.WorkflowTriesTest do
  @moduledoc """
  A try in the sandbox says nothing about how the live workflow does: its state, its banner, its
  shares, today's count, its last 20 squares and its level's evidence read its runs outside the
  sandbox alone, on every page that shows them, to a master and to the site's admin.
  """

  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Repo
  alias MishkaAutomationWeb.{Control, Overview}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.Workflow.Page

  @root "/admin/dashboard/automation/workflows"

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    opts = [actor: admin, tenant: site.id]
    step = %{"id" => "fetch", "group" => "main", "type" => "http", "name" => "Fetch"}

    draft = %{
      "meta" => %{"name" => "Weekly digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [Map.put(step, "settings", %{"url" => "https://example.com"})]
    }

    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts)

    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, site.id)
    conns = for person <- [admin, master], do: log_in(build_conn_for_host(), person)

    %{opts: opts, workflow: workflow, draft: draft, conns: conns}
  end

  @ends [
    failed: %{state: "failed", current_step_id: "fetch", error: "Fetch failed: no answer"},
    warned: %{state: "succeeded", warned: true},
    well: %{state: "succeeded"},
    waiting: %{state: "waiting", current_step_id: "fetch"},
    running: %{state: "running", current_step_id: "fetch"}
  ]

  # A run that ended as `how` (`@ends`), a try unless `more` says otherwise.
  defp run!(ctx, how, more \\ %{sandbox: true}) do
    run = start_run!(%{workflow_id: ctx.workflow.id}, ctx.opts)

    for {column, value} <- Map.merge(@ends[how], more) do
      Repo.query!("UPDATE mishka_automation_runs SET #{column} = $1 WHERE id = $2", [
        value,
        Ecto.UUID.dump!(run.id)
      ])
    end

    if how == :waiting, do: card!(ctx, run, %{})
    run
  end

  defp card!(ctx, run, more) do
    Ash.Seed.seed!(
      MishkaAutomation.Wait,
      Map.merge(%{run_id: run.id, site_id: ctx.site.id, step_id: "fetch", kind: :decision}, more)
    )
  end

  defp banner(conn, workflow) do
    {:ok, view, _html} = live(conn, "#{@root}/#{workflow.id}")
    render_async(view)
    {view, view |> element("[data-testid=workflow-banner]") |> render() |> unmarked()}
  end

  defp row(ctx) do
    {:ok, lanes} = Overview.Page.lanes(ctx.admin)
    Enum.find(lanes, &(&1.id == ctx.workflow.id))
  end

  for how <- Keyword.keys(@ends) do
    test "a workflow whose only run is a #{how} try says that it has not run yet", ctx do
      run!(ctx, unquote(how))

      for conn <- ctx.conns do
        {view, banner} = banner(conn, ctx.workflow)

        assert banner =~ ~s(data-kind="last_run")
        assert banner =~ "Published, it waits for its first run."
        refute banner =~ "Healthy"
        assert banner =~ "0 runs today · none finished yet"
        assert has_element?(view, "[data-testid=workflow-state]", "Not run yet")
        assert has_element?(view, "[data-testid=activity-today]", words("0 in all"))
        assert has_element?(view, "[data-testid=activity-well]", "n/a")
        refute render(view) =~ "Failed here"
        refute has_element?(view, "[data-testid=lane-runs]")
        assert view |> render() |> days() == [0]

        {:ok, list, _html} = live(conn, @root)
        assert render_async(list) =~ "Published. It waits for its first run."
      end

      lane = row(ctx)
      assert lane.shown_state == :healthy
      assert WorkflowParts.latest_line(lane, ctx.admin) =~ "It waits for its first run."
      assert WorkflowParts.history(lane) == List.duplicate(:none, 20)
      assert {:ok, nil} = Overview.Page.drop(ctx.admin, [lane])

      assert %{states: %{healthy: 1, failing: 0, waiting: 0, running: 0}} =
               Control.Page.work(ctx.admin)
    end
  end

  test "a try after a live run changes neither a good state nor a bad one", ctx do
    run!(ctx, :well, %{})
    run!(ctx, :failed)

    for conn <- ctx.conns do
      {_view, banner} = banner(conn, ctx.workflow)
      assert banner =~ "Healthy. Run #1 finished"
      assert banner =~ "1 run today · 100% of its finished runs went well"
    end

    failed = run!(ctx, :failed, %{})
    run!(ctx, :well)
    run!(ctx, :warned)

    for conn <- ctx.conns do
      {view, banner} = banner(conn, ctx.workflow)
      assert banner =~ ~s(data-kind="failing")

      assert has_element?(
               view,
               "[data-testid=workflow-open-failed-run][href^='/admin/dashboard/automation/runs/#{failed.id}']"
             )
    end

    assert WorkflowParts.history(row(ctx)) |> Enum.take(3) == [:ok, :fail, :none]
  end

  test "the lane shows a try only where the address picks it, and the banner stays", ctx do
    run!(ctx, :well, %{})
    tried = run!(ctx, :failed)

    for conn <- ctx.conns do
      {:ok, view, _html} = live(conn, "#{@root}/#{ctx.workflow.id}?run=#{tried.id}")

      assert has_element?(view, "[data-testid=workflow-banner][data-kind=healthy]")
      assert has_element?(view, ~s([data-testid=lane-run-#{tried.id}][aria-current=true]))
    end
  end

  test "a draft still says when it was tried", ctx do
    draft = create_workflow!(%{project_id: ctx.project.id, draft: ctx.draft}, ctx.opts)
    start_run!(%{workflow_id: draft.id, sandbox: true}, ctx.opts)

    for conn <- ctx.conns do
      {:ok, list, _html} = live(conn, @root)
      assert render_async(list) =~ "Tried in the sandbox"
    end
  end

  test "the cards a try asked are no evidence for the next level", ctx do
    answered = %{
      state: :answered,
      answer_kind: :rejected,
      answered_at: DateTime.utc_now()
    }

    card!(ctx, run!(ctx, :well, %{}), %{answered | answer_kind: :approved})
    card!(ctx, run!(ctx, :well), answered)
    card!(ctx, run!(ctx, :well), %{answered | answer_kind: :approved})

    assert %{"approved" => 1, "rejected" => 0, "streak" => 1, "runs" => 1} =
             Ash.load!(ctx.workflow, [:evidence], ctx.opts).evidence
  end

  test "the failing banner names its step once", ctx do
    run!(ctx, :failed, %{})
    {_view, banner} = banner(ctx.conn, ctx.workflow)

    assert banner =~ "Fetch failed: no answer"
    refute banner =~ "Fetch: Fetch failed"
  end

  test "the page and the lanes read as many queries with tries as without", ctx do
    count = fn ->
      {_read, page} = queries(fn -> Page.read(ctx.workflow.id, ctx.admin) end)
      {_read, lanes} = queries(fn -> Overview.Page.lanes(ctx.admin) end)
      {length(page), length(lanes)}
    end

    run!(ctx, :well, %{})
    before = count.()
    run!(ctx, :failed)
    run!(ctx, :running)
    assert count.() == before
  end

  # The runs of the last day of the Activity bars.
  defp days(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=activity-day]")
    |> LazyHTML.attribute("data-runs")
    |> Enum.map(&String.to_integer/1)
    |> Enum.uniq()
  end
end
