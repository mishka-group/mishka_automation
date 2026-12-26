# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.NeedsPagesTest do
  @moduledoc """
  A tool a live workflow needs is off (#348): wherever a person looks they read what waits, since when,
  because of which tool, who turned it off and why, what happens next, and what they can press. For a
  site admin, a master on the picked site, and a reader who may not turn it on.
  """
  # serve_localhost!/1 caches the master site for the node; the site's switches are every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.NeededTool
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Run, Workflow}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.Builder.{Live, StepLogs}
  alias MishkaAutomationWeb.{Needs, Routes}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Accounts.AdminSite

  setup :serve_localhost!
  setup :automation_site
  setup :needed_tool

  defp master!(ctx) do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    master
  end

  defp viewer(:site_admin, ctx), do: ctx.admin
  defp viewer(:master, ctx), do: master!(ctx)

  # Reads workflows and runs, and may turn no tool on.
  defp viewer(:reader, ctx) do
    reader =
      create_user_with_permissions!(
        ["admin:dashboard:automation:workflow", "admin:dashboard:automation:run"],
        site_id: ctx.site.id
      )

    member = %{project_id: ctx.project.id, user_id: reader.id, role: :viewer}
    MishkaAutomation.add_member!(member, opts(ctx))
    reader
  end

  defp open!(viewer, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(viewer) |> live(path)
    view
  end

  defp said(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render() |> text()

  defp text(html),
    do:
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.replace(~r/\s+/, " ")

  defp run!(ctx, %{run_id: id}), do: Ash.get!(Run, id, opts(ctx))

  # Three starts that wait, on a workflow every way of which needs the tool.
  defp three!(ctx) do
    ctx = workflow!(ctx, in_a_row())
    off!(ctx)
    signals = for number <- 1..3, do: order(ctx, number)
    drain()
    Map.put(ctx, :signals, signals)
  end

  # One run under way that waits at the step that needs the tool.
  defp one_at_step!(ctx) do
    on!(ctx)
    ctx = workflow!(ctx, on_one_way())
    off!(ctx)
    signal = order(ctx, 1, %{"spam" => "yes"})
    drain()
    Map.put(ctx, :signals, [signal])
  end

  for who <- [:site_admin, :master] do
    test "the workflow's page tells the whole story and what to press: #{who}", ctx do
      ctx = three!(ctx)

      view =
        ctx |> then(&viewer(unquote(who), &1)) |> open!(Routes.workflow_path(ctx.workflow.id))

      assert said(view, "workflow-needs-title") =~ ~s(3 starts wait: "Create a project" is off.)
      story = said(view, "workflow-needs")
      assert story =~ ~r/Since .*\d\d:\d\d \(.+\), by /
      assert story =~ ~s(Why: "Wrong projects were made".)
      assert story =~ "goes on when the tool is turned on again"
      assert story =~ "end after 24 h"
      assert said(view, "workflow-state") =~ "Waits for a tool"

      assert has_element?(
               view,
               ~s([data-testid=needs-open][href^="/admin/dashboard/automation/library/tools/"]),
               "Open the tool"
             )

      assert has_element?(
               view,
               ~s([data-testid=workflow-needs-runs][href="#{Needs.waiting_path(ctx.workflow.id)}"]),
               words("Show the 3 that wait")
             )

      on!(ctx)
      drain()
      render(view)
      refute has_element?(view, "[data-testid=workflow-needs]")
    end

    test "before a start waits, the last run is told of, and nothing says Healthy: #{who}", ctx do
      on!(ctx)
      ctx = workflow!(ctx, in_a_row())
      order(ctx, 1)
      drain()
      path = Routes.workflow_path(ctx.workflow.id)
      viewer = viewer(unquote(who), ctx)

      assert viewer |> open!(path) |> said("workflow-banner") =~ "Healthy. Run #"

      off!(ctx)
      view = open!(viewer, path)

      assert said(view, "workflow-needs-title") =~ "New starts will wait"
      assert said(view, "workflow-state") =~ "Waits for a tool"
      banner = said(view, "workflow-banner")
      assert banner =~ ~r/Run #\d+ finished/
      refute banner =~ "Healthy"
    end

    test "a run that waits to start, and one at its step, say why: #{who}", ctx do
      user = viewer(unquote(who), ctx)
      first = three!(ctx)
      view = open!(user, Routes.run_path(hd(first.signals).run_id))

      assert said(view, "run-needs-title") =~
               ~s(It waits to start: "Create a project" is off)

      assert said(view, "needs-story") =~ ~s(Why: "Wrong projects were made".)
      assert said(view, "run-needs-then") =~ "Nothing of it has run."
      assert said(view, "run-needs-then") =~ ~r/It waits until .* at most, then it ends/
      assert has_element?(view, "[data-testid=needs-open]", "Open the tool")

      second = one_at_step!(ctx)
      view = open!(user, Routes.run_path(hd(second.signals).run_id))
      assert said(view, "run-needs-title") =~ ~s(It waits at "Make": "Create a project" is off)
      assert said(view, "run-needs-then") =~ "does not run again"
      assert said(view, "run-needs-then") =~ "then the step fails"

      on!(ctx)
      drain()
      render(view)
      assert has_element?(view, "[data-panel=finished]")
    end

    test "Run now says before the press that it will wait: #{who}", ctx do
      ctx = workflow!(ctx, in_a_row())

      view =
        ctx |> then(&viewer(unquote(who), &1)) |> open!(Routes.workflow_path(ctx.workflow.id))

      refute has_element?(view, "[data-testid=run-needs-note]")

      off!(ctx)
      render(view)

      assert said(view, "workflow-needs-title") =~
               ~s(New starts will wait: "Create a project" is off.)

      assert said(view, "run-needs-note") =~ ~s(It will wait: "Create a project" is off.)
      refute has_element?(view, "[data-testid=workflow-needs-runs]")
    end

    test "the tool's page says who waits, before and after it is turned on: #{who}", ctx do
      user = viewer(unquote(who), ctx)
      ctx = workflow!(ctx, in_a_row())
      view = open!(user, Routes.tool_path(tool_name()))
      render_async(view)
      refute has_element?(view, "[data-testid=tool-waits]")

      view |> element("[data-testid=tool-switch]") |> render_click()
      asked = view |> render() |> text()
      assert asked =~ "1 live workflow can't run without it. Its new starts will wait"
      render_submit(view, "question_confirm", %{"reason" => "Wrong projects."})

      assert said(view, "tool-waits-title") =~ "New starts of 1 workflow will wait for it"
      assert said(view, "tool-band") =~ ~s(Why: "Wrong projects".)

      for number <- 1..3, do: order(ctx, number)
      drain()
      ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
      send(view.pid, broadcast(ctx))
      assert_receive {_event, ^ref, _reads, _page}
      assert said(view, "tool-waits-title") =~ "3 starts wait for it"
      assert said(view, "tool-waits-list") =~ ~r/Orders\s+3 starts wait/

      view |> element("[data-testid=tool-switch]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "Fixed."})
      assert view |> render() |> text() =~ "is on again. 3 starts go on, in order."
      refute has_element?(view, "[data-testid=tool-waits]")
    end
  end

  defp broadcast(ctx) do
    [run | _more] = Ash.read!(Run, opts(ctx))
    %Phoenix.Socket.Broadcast{topic: "automation:run", event: "created", payload: %{data: run}}
  end

  test "who may not turn it on reads who can, and gets no button to press", ctx do
    ctx = three!(ctx)
    reader = viewer(:reader, ctx)

    for {path, story} <- [
          {Routes.workflow_path(ctx.workflow.id), "workflow-needs"},
          {Routes.run_path(hd(ctx.signals).run_id), "needs-story"}
        ] do
      view = open!(reader, path)

      assert said(view, story) =~
               "Someone with the Library or the Settings of Automation can change it."

      refute has_element?(view, "[data-testid=needs-open]")
    end
  end

  test "each list says it in one line: Workflows, the Overview, Runs, Triggers, the Control room",
       ctx do
    ctx = three!(ctx)
    waits = ~s(3 starts wait: "Create a project" is off.)

    view = open!(ctx.admin, Routes.workflows_path())
    assert view |> render_async() |> text() =~ waits

    view = open!(ctx.admin, Routes.overview_path())
    assert view |> render_async() |> text() =~ waits

    view = open!(ctx.admin, "/admin/dashboard/automation/control")
    line = ~r/New starts wait: "Create a project" is off, by .*: "Wrong projects were made"/
    assert view |> render_async() |> text() =~ line

    view = open!(ctx.admin, Needs.waiting_path(ctx.workflow.id))
    html = view |> render_async() |> text()
    assert html =~ ~s(waits to start: "Create a project" is off)
    assert html =~ "Waits: something is off"

    view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id, "triggers"))
    assert view |> render_async() |> text() =~ waits
  end

  describe "a caller of the webhook" do
    defp call(ctx, body \\ ~s({"order": 7})) do
      secret = ctx.trigger.__metadata__.secret

      build_conn_for_host()
      |> put_req_header("content-type", "application/json")
      |> post("/webhooks/automation/#{ctx.trigger.id}/#{secret}", body)
    end

    test "that waits for the answer hears at once that it can't run now", ctx do
      ctx = workflow!(ctx, in_a_row(), %{"verify" => "address", "respond" => "output"})
      off!(ctx)

      conn = call(ctx)

      assert json_response(conn, 503) == %{
               "error" => "unavailable",
               "reason" => "workflow_waits",
               "note" => "This workflow can't run now."
             }

      assert get_resp_header(conn, "retry-after") == ["60"]
      assert Ash.read!(Run, opts(ctx)) == []

      view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id, "triggers"))
      assert view |> render_async() |> text() =~ ~s(It can't run now: "Create a project" is off.)
    end

    test "that only sends is taken, and its start waits", ctx do
      ctx = workflow!(ctx, in_a_row(), %{"verify" => "address"})
      off!(ctx)

      assert call(ctx).status == 202
      assert [%{state: :held, held_for: :needs}] = Ash.read!(Run, opts(ctx))
    end
  end

  test "the Runs filter reads only what waits for something missing", ctx do
    ctx = three!(ctx)
    other = workflow!(ctx, draft(["log"], []), %{}, "Only logs")
    order(other, 9)
    drain()

    waiting = RunList.read(ctx.admin, :list)

    assert %{results: runs} =
             Run
             |> Ash.Query.for_read(waiting, %{state: "needs"}, opts(ctx))
             |> Ash.read!(page: [limit: 10])

    assert Enum.map(runs, & &1.workflow_id) == List.duplicate(ctx.workflow.id, 3)
  end

  test "the builder's line, the step's log and the Control room's trace name the tool", ctx do
    ctx = one_at_step!(ctx)
    run = run!(ctx, hd(ctx.signals))
    context = %{id: run.workflow_id, actor: ctx.admin}

    assert {:ok, %{run: drawn}} = Live.overlay(:opened, %{}, context)
    assert unmarked(Live.line(drawn)) =~ ~s(waits at "Make": "Create a project" is off)

    logs =
      render_component(StepLogs,
        id: "logs",
        step: %{id: "make"},
        session: %{resource_id: run.workflow_id},
        current_user: ctx.admin
      )

    assert logs =~ "Waits: its tool, or something else it needs, is off"

    view = open!(ctx.admin, "/admin/dashboard/automation/control?trace=#{run.id}")
    traced = view |> render_async() |> text()
    assert traced =~ ~s("Create a project" is off)
    assert traced =~ "Waits: something is off"
  end

  test "an archived workflow is not among those a tool's page says wait for it", ctx do
    ctx = three!(ctx)
    path = Routes.tool_path(tool_name())
    assert ctx.admin |> open!(path) |> said("tool-waits-list") =~ "Orders"

    ctx.workflow |> Ash.reload!(opts(ctx)) |> MishkaAutomation.archive_workflow!(%{}, opts(ctx))

    for who <- [:site_admin, :master] do
      view = who |> viewer(ctx) |> open!(path)
      render_async(view)
      refute has_element?(view, "[data-testid=tool-waits]")
      refute has_element?(view, "[data-testid=tool-waits-workflow]")
    end
  end

  test "a paused workflow says nothing of new starts, which do not come", ctx do
    ctx = workflow!(ctx, in_a_row())
    ctx.workflow |> Ash.reload!(opts(ctx)) |> MishkaAutomation.pause_workflow!(%{}, opts(ctx))
    off!(ctx)

    view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id))
    refute has_element?(view, "[data-testid=workflow-needs]")
    refute has_element?(view, "[data-testid=run-needs-note]")
  end

  test "the ones that wait with an older version are told how to use the live one", ctx do
    ctx = three!(ctx)

    ctx.workflow
    |> Ash.reload!(opts(ctx))
    |> MishkaAutomation.save_draft!(draft(["log"], []), opts(ctx))
    |> MishkaAutomation.publish_workflow!(%{}, opts(ctx))

    view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id))
    then = said(view, "workflow-needs-then")
    assert then =~ "The live version runs without it, so new starts begin."
    assert then =~ "stop one and run it again to use the live one"
    refute has_element?(view, "[data-testid=run-needs-note]")
  end

  test "a tool set to Never, blocked by a rule or gone names what it is and where to press",
       ctx do
    ctx = three!(ctx)
    on!(ctx)

    :ok =
      MishkaAutomationWeb.Library.ToolChanges.policy(
        ctx.admin,
        ctx.site.id,
        tool(ctx),
        :alone,
        :never,
        "Not by machine."
      )

    order(ctx, 7)
    view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id))
    assert said(view, "workflow-needs-title") =~ "never runs from a workflow here"
    assert said(view, "workflow-needs") =~ ~s(Why: "Not by machine".)
    assert has_element?(view, ~s([data-testid=needs-open][href*="tab=policy"]))

    Ash.create!(
      MishkaAutomation.BlockRule,
      %{pattern: "automation_test:*:create", why: "No projects."},
      opts(ctx)
    )

    view = open!(ctx.admin, Routes.workflow_path(ctx.workflow.id))
    assert said(view, "workflow-needs") =~ ~s(Why: "No projects".)
    assert has_element?(view, ~s([data-testid=needs-open][href*="tab=never"]), "Open Never")
  end

  test "a list's row and pill add no query for the workflows nothing waits in", ctx do
    ctx = workflow!(ctx, in_a_row())
    load = MishkaAutomation.Resources.Fragments.WorkflowStarts.shown()
    read = fn load -> Ash.get!(Workflow, ctx.workflow.id, opts(ctx) ++ [load: load]) end

    # The first read of a site keeps its rules on the node.
    read.(load)
    {row, tables} = queries(fn -> read.(load) end)
    assert [_one] = tables
    assert row.needs_text == nil
    assert WorkflowParts.waiting_line(row) == nil

    off!(ctx)
    {row, tables} = queries(fn -> read.(load) end)
    assert [_one] = tables

    assert row |> WorkflowParts.waiting_line() |> unmarked() ==
             ~s(New starts will wait: "Create a project" is off.)
  end
end
