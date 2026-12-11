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

  setup :serve_localhost!

  setup %{site: site} do
    ctx =
      live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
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

  test "a trigger says how often today a chain deeper than the site allows stopped on it", ctx do
    [trigger] =
      MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    refute has_element?(open(ctx), "[data-testid=trigger-deep-stops]")

    stopped = fn count, on ->
      trigger
      |> Ash.Changeset.for_update(:deep_stopped, %{count: count, at: DateTime.utc_now(), on: on},
        authorize?: false
      )
      |> Ash.update!()
    end

    stopped.(4, Date.add(Date.utc_today(), -1))
    refute has_element?(open(ctx), "[data-testid=trigger-deep-stops]")

    stopped.(3, Date.utc_today())

    assert has_element?(
             open(ctx),
             "[data-testid=trigger-deep-stops]",
             "Stopped 3 times today: the chain was deeper than the site allows. Last"
           )
  end

  test "the builder's trigger and the By hand card are drawn, with the count", ctx do
    view = open(ctx)

    assert has_element?(view, "[data-testid=record-tabs-triggers-count]", "1")
    assert has_element?(view, "[data-testid=trigger-from-builder]")
    assert has_element?(view, "[data-testid=trigger-code]", "0 2 * * * · Etc/UTC")
    assert has_element?(view, "[data-testid=trigger-edit-builder]")
    refute has_element?(view, "[data-testid=trigger-remove]")
    assert has_element?(view, "[data-testid=trigger-by-hand]")
  end

  test "a trigger says when a run last began at its start", ctx do
    assert has_element?(open(ctx), "[data-testid=trigger-last]", "last: never")

    start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)

    refute has_element?(open(ctx), "[data-testid=trigger-last]", "last: never")
  end

  test "a webhook is added; its secret is shown once on the address the server answers, port kept, then only its first characters",
       ctx do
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

    endpoint = MishkaAutomation.TestEndpoint.struct_url()
    assert endpoint.port not in [80, 443, nil]

    assert has_element?(
             view,
             "[data-testid=triggers-secret]",
             "#{endpoint.scheme}://localhost:#{endpoint.port}/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}"
           )

    view |> element("[data-testid=triggers-secret-hide]") |> render_click()
    refute render(view) =~ secret

    assert has_element?(
             view,
             "[data-testid=trigger-#{trigger.id}] [data-testid=trigger-code]",
             trigger.secret_hint <> "…"
           )
  end

  test "a CMS event trigger keeps whether a change its own run makes starts it again", ctx do
    view = open(ctx)
    view |> element("[data-testid=triggers-add]") |> render_click()
    view |> form() |> render_change(%{"form" => %{"kind" => "event"}})

    assert has_element?(view, "#trigger-window form", "A change its own run makes")

    view
    |> form()
    |> render_submit(%{
      "form" => %{
        "kind" => "event",
        "event" => "cms_core:media:after_create",
        "own_changes" => "start"
      }
    })

    settled(view)

    [trigger] =
      Enum.reject(
        MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id),
        & &1.from_draft
      )

    assert trigger.settings["own_changes"] == "start"

    assert MishkaAutomationWeb.Triggers.Words.detail(trigger) ==
             "Every time the event happens. · Its own runs' changes start it again, up to the site's limit."

    assert MishkaAutomationWeb.Triggers.Words.detail(%{trigger | settings: %{"event" => "x:y:z"}}) ==
             "Every time the event happens."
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
    assert settled(view) =~ ~s(The trigger &quot;Every night at 02:00&quot; is on.)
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

  describe "a workflow with two starts" do
    setup ctx do
      draft =
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}
        |> trigger_draft()
        |> Map.update!(
          "triggers",
          &(&1 ++ [%{"type" => "manual", "key" => "trigger_2", "group" => "back"}])
        )
        |> Map.update!("groups", &(&1 ++ [%{"key" => "back", "name" => "Refunds"}]))
        |> Map.update!("steps", fn [wait] ->
          [wait, %{wait | "id" => "pause", "group" => "back"}]
        end)

      workflow =
        published_workflow!(
          name: "Two starts",
          project_id: ctx.project.id,
          draft: draft,
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      %{workflow: workflow}
    end

    test "each builder row names its start", ctx do
      view = open(ctx)

      assert has_element?(view, "[data-testid=trigger-start]", "Start: g")
      assert has_element?(view, "[data-testid=trigger-start]", "Start: Refunds")
      refute has_element?(view, "[data-testid=trigger-builder-changed]")
    end

    test "the overview and the list line name the main trigger and how many more starts", ctx do
      {:ok, view, _html} =
        live(ctx.conn, "/admin/dashboard/automation/workflows/#{ctx.workflow.id}")

      assert has_element?(view, "[data-testid=fact-starts]", "+1 start")

      line =
        MishkaAutomationWeb.Templates.WorkflowParts.where(%{
          ctx.workflow
          | start_count: 3,
            step_count: 2
        })

      assert line =~ "+2 starts · 2 steps"
    end
  end

  test "a draft shows the builder's card as it will be, dashed", ctx do
    draft =
      %{
        project_id: ctx.project.id,
        draft: trigger_draft(%{"type" => "signal", "settings" => %{"name" => "x"}})
      }
      |> create_workflow!(actor: ctx.admin, tenant: ctx.site.id)

    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{draft.id}?tab=triggers")

    assert has_element?(
             view,
             "[data-testid=triggers-draft-card]",
             "It starts firing once the workflow is published."
           )
  end
end
