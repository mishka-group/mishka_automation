# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.TabTest do
  @moduledoc """
  One workflow's Triggers tab (#56): the builder's trigger and the always-on "By hand" card are
  drawn, a trigger is added through the form (a webhook's secret shown once, its address on the
  site's host and never the whole secret after), switched off and on with its toast, tested in
  the sandbox with "Follow it", removed after the question and brought back with Undo, and the tab
  follows a change made elsewhere.
  """

  # serve_localhost!/1 caches the master site for the whole node; the toasts and the trigger
  # topic are the page's process.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Test.Triggers, as: Setup

  setup :serve_localhost!

  setup %{site: site} do
    ctx =
      Setup.live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        site: site
      )

    Map.put(ctx, :conn, log_in(build_conn_for_host(), ctx.admin))
  end

  defp open(ctx) do
    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=triggers")

    view
  end

  # A toast a component sends reaches the page one message later.
  defp settled(view) do
    render(view)
    render(view)
  end

  defp form(view), do: view |> element("#trigger-window form")

  test "the builder's trigger and the By hand card are drawn, with the count", ctx do
    view = open(ctx)

    assert has_element?(view, "[data-testid=record-tabs-triggers-count]", "1")
    assert has_element?(view, "[data-testid=trigger-from-builder]")
    assert has_element?(view, "[data-testid=trigger-code]", "0 2 * * * · Etc/UTC")
    assert has_element?(view, "[data-testid=trigger-edit-builder]")
    refute has_element?(view, "[data-testid=trigger-remove]")
    assert has_element?(view, "[data-testid=trigger-by-hand]")
  end

  test "a webhook is added; its secret is shown once, then only its first characters", ctx do
    view = open(ctx)
    view |> element("[data-testid=triggers-add]") |> render_click()
    assert has_element?(view, "#trigger-window form")

    view |> form() |> render_change(%{"form" => %{"kind" => "webhook"}})

    view
    |> form()
    |> render_submit(%{"form" => %{"kind" => "webhook", "verify" => "hmac_sha256"}})

    html = settled(view)

    assert html =~ ~s(The trigger &quot;A webhook&quot; is saved.)
    refute has_element?(view, "#trigger-window form")

    [trigger] =
      Enum.reject(
        MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id),
        & &1.from_draft
      )

    secret =
      view
      |> element("[data-testid=triggers-secret-value]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()

    assert MishkaAutomation.Triggers.Secret.open(trigger.secret) == secret

    assert has_element?(
             view,
             "[data-testid=triggers-secret]",
             "https://localhost/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}"
           )

    view |> element("[data-testid=triggers-secret-hide]") |> render_click()
    refute render(view) =~ secret

    assert has_element?(
             view,
             "[data-testid=trigger-#{trigger.id}] [data-testid=trigger-code]",
             trigger.secret_hint <> "…"
           )
  end

  test "a cron line with four fields is refused under its field", ctx do
    view = open(ctx)
    view |> element("[data-testid=triggers-add]") |> render_click()

    view |> form() |> render_change(%{"form" => %{"kind" => "schedule", "how_often" => "cron"}})

    html =
      view
      |> form()
      |> render_submit(%{
        "form" => %{"kind" => "schedule", "how_often" => "cron", "cron" => "0 2 * *"}
      })

    assert html =~ "A cron line has five fields."
    assert has_element?(view, "#trigger-window form")
  end

  test "the form closes at once with nothing typed, and asks first when it holds changes", ctx do
    view = open(ctx)
    view |> element("[data-testid=triggers-add]") |> render_click()
    assert_push_event(view, "gervaz:exec-js", %{target: "trigger-window"})

    view |> element("[data-testid=trigger-form-cancel]") |> render_click()
    refute has_element?(view, "[data-role=gervaz-question]")
    assert_push_event(view, "gervaz:exec-js", %{target: "trigger-window", js: hidden})
    assert hidden =~ "hide"

    view |> element("[data-testid=triggers-add]") |> render_click()
    assert_push_event(view, "gervaz:exec-js", %{target: "trigger-window"})
    view |> form() |> render_change(%{"form" => %{"kind" => "webhook"}})

    render_click(view, "close_window", %{"id" => "trigger-window"})
    assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
    refute_push_event(view, "gervaz:exec-js", %{target: "trigger-window"})

    render_click(view, "question_cancel", %{})
    refute has_element?(view, "[data-role=gervaz-question]")
    assert has_element?(view, "#trigger-window form")

    view |> element("[data-testid=trigger-form-cancel]") |> render_click()
    assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")

    render_submit(view, "question_confirm", %{})
    assert_push_event(view, "gervaz:exec-js", %{target: "trigger-window", js: discarded})
    assert discarded =~ "hide"
  end

  test "a trigger is switched off and on, at once, with its toast", ctx do
    view = open(ctx)
    view |> element("[data-testid=trigger-switch]") |> render_click()
    html = settled(view)

    assert html =~ "is off. It starts nothing now."
    assert has_element?(view, "[data-testid=trigger-switch][aria-pressed=false]")

    view |> element("[data-testid=trigger-switch]") |> render_click()
    assert settled(view) =~ ~s(The trigger &quot;Every day at 02:00&quot; is on.)
  end

  test "Send a test starts a sandbox run and links to it", ctx do
    view = open(ctx)
    view |> element("[data-testid=trigger-test]") |> render_click()
    html = settled(view)

    assert html =~ "A test was sent. A sandbox run of"
    assert html =~ "Follow it"
    assert [%{sandbox: true}] = MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)
  end

  test "a trigger is removed after the question and comes back with Undo", ctx do
    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "signal", settings: %{"name" => "issue.labeled"}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    view = open(ctx)

    view
    |> element("[data-testid=trigger-#{trigger.id}] [data-testid=trigger-remove]")
    |> render_click()

    assert has_element?(
             view,
             "[data-testid=trigger-remove-window]",
             "will start nothing any more"
           )

    view |> element("[data-testid=trigger-remove-confirm]") |> render_click()
    html = settled(view)
    assert html =~ "was removed."
    refute has_element?(view, "[data-testid=trigger-#{trigger.id}]")

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    settled(view)
    assert has_element?(view, "[data-testid=trigger-#{trigger.id}]")
  end

  test "the tab follows a trigger changed elsewhere", ctx do
    view = open(ctx)

    [row] =
      MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    MishkaAutomation.switch_trigger!(row, false, actor: ctx.admin, tenant: ctx.site.id)

    settled(view)
    assert has_element?(view, "[data-testid=trigger-switch][aria-pressed=false]")
  end

  test "a draft shows the builder's card as it will be, dashed", ctx do
    draft =
      %{
        project_id: ctx.project.id,
        draft: Setup.draft(%{"type" => "signal", "settings" => %{"name" => "x"}})
      }
      |> MishkaAutomation.create_workflow!(actor: ctx.admin, tenant: ctx.site.id)

    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{draft.id}?tab=triggers")

    assert has_element?(
             view,
             "[data-testid=triggers-draft-card]",
             "It starts firing once the workflow is published."
           )
  end
end
