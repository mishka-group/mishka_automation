# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.CalledWorkflowTest do
  @moduledoc """
  A live workflow runs another one, and that one is archived, paused or deleted: the question before it
  names who runs it, the caller's open page says at once what it waits for, who did it and why, and it is
  as it was once that one is on again. For a site admin, a master on the picked site, and a reader who
  sees only one of the callers.
  """
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.NeededTool, only: [step: 3]
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Workflow.Called
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    called = workflow!(ctx, "Send the letter", step("log", "flow.log", %{"message" => "Sent"}))
    caller = workflow!(ctx, "Welcome", runs(called))
    %{called: called, caller: caller}
  end

  defp runs(called), do: step("sub", "flow.subflow", %{"workflow_id" => called.id})

  defp workflow!(ctx, name, step, project \\ nil) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => step["group"], "name" => "Work"}],
      "steps" => [step]
    }

    project = project || ctx.project
    published_workflow!(%{name: name, project_id: project.id, draft: draft}, opts(ctx))
  end

  defp viewer(:site_admin, ctx), do: ctx.admin

  defp viewer(:master, ctx) do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    master
  end

  defp open!(viewer, workflow) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(viewer) |> live(Routes.workflow_path(workflow.id))

    view
  end

  defp said(view, testid),
    do:
      view
      |> element("[data-testid=#{testid}]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> unmarked()
      |> String.replace(~r/\s+/, " ")

  for who <- [:site_admin, :master] do
    test "the open page of the caller says that the workflow it runs is archived, until it is on again: #{who}",
         ctx do
      viewer = viewer(unquote(who), ctx)
      view = open!(viewer, ctx.caller)
      refute has_element?(view, "[data-testid=workflow-needs]")

      archived =
        MishkaAutomation.archive_workflow!(ctx.called, %{reason: "A newer letter"}, opts(ctx))

      render(view)

      assert said(view, "workflow-needs-title") =~
               ~s(New starts will wait: the workflow "Send the letter" is archived.)

      assert said(view, "needs-story") =~ ~s(Why: "A newer letter".)
      assert said(view, "needs-story") =~ "goes on when it is restored and turned on"
      assert said(view, "workflow-state") =~ "Waits: something is off"

      assert has_element?(
               view,
               ~s([data-testid=needs-open][href="#{Routes.workflow_path(ctx.called.id)}"]),
               "Open that workflow"
             )

      paused = MishkaAutomation.unarchive_workflow!(archived, opts(ctx))
      render(view)
      assert said(view, "workflow-needs-title") =~ ~s(the workflow "Send the letter" is paused)

      MishkaAutomation.resume_workflow!(paused, opts(ctx))
      render(view)
      refute has_element?(view, "[data-testid=workflow-needs]")
      refute said(view, "workflow-state") =~ "Waits"
    end

    test "the question before an archive or a pause names who runs it: #{who}", ctx do
      view = ctx |> then(&viewer(unquote(who), &1)) |> open!(ctx.called)

      for ask <- ["archive", "pause"] do
        assert view |> render_click(ask, %{}) |> unmarked() =~
                 "1 live workflow runs it, and then waits at that step: &quot;Welcome&quot;."
      end

      alone = ctx |> then(&viewer(unquote(who), &1)) |> open!(ctx.caller)
      refute render_click(alone, "archive", %{}) =~ "waits at that step"
    end
  end

  test "the card of the step names the workflow it runs, the one picked last too", ctx do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(ctx.admin) |> live(Routes.builder_path(ctx.caller.id))

    card = "#pb-graph-node-sub [data-testid=automation-step]"
    assert view |> element(card) |> render() |> unmarked() =~ "runs &quot;Send the letter&quot;"

    other = workflow!(ctx, "Another letter", step("log", "flow.log", %{"message" => "Sent"}))
    view |> element("#pb-graph-node-sub") |> render_click()

    view
    |> form("#step-setup-sub-form")
    |> render_change(%{"form" => %{"settings" => %{"workflow_id" => other.id}}})

    render(view)
    assert view |> element(card) |> render() |> unmarked() =~ "runs &quot;Another letter&quot;"
  end

  test "more than three callers are counted, and one the reader may not see is not named", ctx do
    for name <- ["B", "C", "D"], do: workflow!(ctx, name, runs(ctx.called))
    ids = [ctx.called.id]
    said = ids |> Called.run_by(ctx.site.id, ctx.admin) |> unmarked()

    assert said =~
             ~s(4 live workflows run it, and then wait at that step: "B", "C", "D" and 1 more.)

    hidden = create_project!(name: "Hidden", actor: ctx.admin, tenant: ctx.site.id)
    other = workflow!(ctx, "Called by the hidden", runs(ctx.called), hidden)
    workflow!(ctx, "Secret plan", runs(other), hidden)

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
      opts(ctx)
    )

    assert [other.id] |> Called.run_by(ctx.site.id, reader) |> unmarked() ==
             "1 live workflow runs it, and then waits at that step: you may not see which."

    assert Called.run_by(ids, create_site!().id, ctx.admin) == nil
  end
end
