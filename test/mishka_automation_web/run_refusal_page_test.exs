# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunRefusalPageTest do
  @moduledoc """
  The "Run now" windows of the list, one workflow and one run: a paused workflow is said before the
  press, with "Turn it on" for who may publish it, and the box of a refused start stands apart from
  the fields and is heard by a screen reader.
  """
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.NeededTool, only: [draft: 2]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Routes

  @typed "Checking the fix of this morning, again"
  @line "[data-testid=run-paused]"
  @resume "[data-testid=run-resume]"
  @pale "[data-testid=run-start][disabled]"
  # The form of each page's "Run now" window.
  @forms %{
    list: "#run-window form",
    one: "#workflow-run-window form",
    run: "#run-window form"
  }

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft(["log"], [])}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    {:ok, workflow: workflow, run: run, opts: opts}
  end

  defp open!(person, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(path)
    render_async(view)
    view
  end

  # The three windows, each opened the way its page opens it.
  defp windows(ctx, person) do
    list = open!(person, "/admin/dashboard/automation/workflows")
    send(list.pid, {:row_action, "run_now", %{"id" => ctx.workflow.id}})
    render(list)

    one = open!(person, Routes.workflow_path(ctx.workflow.id))
    render_click(one, "run_now", %{})

    run = open!(person, Routes.run_path(ctx.run.id))
    render_click(run, "run_again", %{})

    [list: list, one: one, run: run]
  end

  defp pause!(ctx), do: MishkaAutomation.pause_workflow!(ctx.workflow, %{}, ctx.opts)

  defp state(ctx), do: MishkaAutomation.get_workflow!(ctx.workflow.id, ctx.opts).state

  defp typed(view, name) do
    view
    |> element(@forms[name] <> " input[name='form[reason]']")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("value")
  end

  test "a running workflow says nothing of a pause", ctx do
    for {_name, view} <- windows(ctx, ctx.admin) do
      refute has_element?(view, @line)
      refute has_element?(view, @pale)
    end
  end

  test "a paused workflow is said before the press, and its button is pale", ctx do
    pause!(ctx)

    for {name, view} <- windows(ctx, ctx.admin) do
      assert has_element?(view, @line, words("A paused workflow starts nothing.")), "#{name}"
      assert has_element?(view, @resume, words("Turn it on")), "#{name}"
      assert has_element?(view, @pale), "#{name}"
    end
  end

  test "Turn it on takes the line away and keeps what was typed", ctx do
    for name <- [:list, :one, :run] do
      if state(ctx) != :paused, do: pause!(ctx)
      view = windows(ctx, ctx.admin)[name]

      view
      |> form(@forms[name], %{"form" => %{"reason" => @typed}})
      |> render_change()

      view |> element(@resume) |> render_click()

      assert state(ctx) == :active, "#{name}"
      refute has_element?(view, @line), "#{name}"
      refute has_element?(view, @pale), "#{name}"
      assert typed(view, name) == [@typed], "#{name}"
    end
  end

  test "who may not publish reads the line with no button", ctx do
    runner =
      create_user_with_permissions!(
        ["admin:dashboard:automation:workflow", "admin:dashboard:automation:run"],
        site_id: ctx.site.id
      )

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: runner.id, role: :runner},
      ctx.opts
    )

    pause!(ctx)

    for {name, view} <- windows(ctx, runner) do
      assert has_element?(view, @line), "#{name}"
      refute has_element?(view, @resume), "#{name}"
      assert has_element?(view, @pale), "#{name}"
      render_click(view, "run_resume", %{})
      assert state(ctx) == :paused, "#{name}"
    end
  end

  test "a refused start stands apart from the fields, small, and is read out", ctx do
    view = windows(ctx, ctx.admin)[:one]
    pause!(ctx)

    view |> form(@forms.one) |> render_submit()

    box = "#workflow-run-window [id$=-form-errors] [data-role=automation-refusal][role=alert]"
    assert has_element?(view, box, "A paused workflow starts nothing. Turn it on first.")
    assert has_element?(view, box <> ".mt-\\[15px\\].text-xs")

    assert has_element?(
             view,
             "#workflow-run-window [class*='-form-errors]:not(:has(~div))]:mb-0']"
           )
  end
end
