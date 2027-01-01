# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.TabTest do
  @moduledoc """
  One workflow's Triggers tab (#56): the builder's trigger and the always-on "By hand" card are
  drawn, a trigger is added through the form (a webhook's secret shown once, its address on the
  site's host and never the whole secret after; a signed one's card copies its whole working
  address, one whose address holds the secret is sealed with nothing to copy, and "Make a new
  secret" stops the old address and shows the new one once), switched off and on with its toast, tested in
  the sandbox with "Follow it", removed after the question and brought back with Undo, and the tab
  follows a change made elsewhere.
  """

  # serve_localhost!/1 caches the master site for the whole node; the toasts and the trigger
  # topic are the page's process.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Signal, SiteClock}
  alias MishkaAutomation.Test.Leaving
  alias MishkaAutomation.Triggers.TriggerForm
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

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

  test "a trigger says why the last thing it heard started nothing, as it comes, until it starts a run",
       ctx do
    [trigger] =
      MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    own = "This workflow's own change did not start it again."
    said = "[data-testid=trigger-unstarted]"

    heard = fn trigger, workflow, outcome, note ->
      Signal
      |> Ash.Changeset.for_create(
        :store,
        %{
          source: "cms",
          kind: "event",
          outcome: outcome,
          note: note,
          trigger_id: trigger.id,
          workflow_id: workflow.id
        },
        tenant: workflow.site_id,
        authorize?: false
      )
      |> Ash.create!()
    end

    other =
      live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 3 * * *"}},
        site: create_site!()
      )

    [theirs] =
      MishkaAutomation.list_triggers!(other.workflow.id,
        actor: other.admin,
        tenant: other.site.id
      )

    master = create_admin("m#{System.unique_integer([:positive])}@example.com")
    :ok = AdminSite.keep(master, ctx.site.id)
    views = [open(ctx), open(%{ctx | conn: log_in(build_conn_for_host(), master)})]
    for view <- views, do: refute(has_element?(view, said))

    heard.(theirs, other.workflow, :skipped, own)
    ref = watch_telemetry([LivePage.settled_event()])
    heard.(trigger, ctx.workflow, :started, nil)
    heard.(trigger, ctx.workflow, :skipped, own)
    for _view <- views, do: assert_receive({_event, ^ref, %{reads: 1}, _page})

    for view <- views do
      render(view)
      assert has_element?(view, "[data-testid=trigger-#{trigger.id}] #{said}", words(own))
    end

    heard.(trigger, ctx.workflow, :started, nil)
    refute has_element?(open(ctx), said)
    refute_received {_event, ^ref, _reads, _page}
  end

  test "the builder's trigger and the By hand card are drawn, and the count holds both", ctx do
    view = open(ctx)

    assert has_element?(view, "[data-testid=record-tabs-triggers-count]", "2")
    assert has_element?(view, "[data-testid=trigger-from-builder]")
    code = view |> element("[data-testid=trigger-code]") |> render()
    assert code =~ "0 2 * * * · #{SiteClock.zone_name("Etc/UTC")}"
    refute code =~ "Etc/UTC"
    assert has_element?(view, "[data-testid=trigger-edit-builder]")
    refute has_element?(view, "[data-testid=trigger-remove]")
    assert has_element?(view, "[data-testid=trigger-by-hand]")
  end

  test "the builder's By hand trigger has no switch and says always on, even when stored off",
       %{site: site} do
    by_hand = live_workflow(%{"type" => "manual"}, site: site)
    conn = log_in(build_conn_for_host(), by_hand.admin)

    [row] =
      MishkaAutomation.list_triggers!(by_hand.workflow.id,
        actor: by_hand.admin,
        tenant: site.id
      )

    MishkaAutomation.switch_trigger!(row, false, actor: by_hand.admin, tenant: site.id)

    {:ok, view, _html} =
      live(conn, "/admin/dashboard/automation/workflows/#{by_hand.workflow.id}?tab=triggers")

    assert has_element?(view, "[data-testid=trigger-from-builder]")
    assert has_element?(view, "[data-testid=trigger-always-on]", "always on")
    assert has_element?(view, "[data-testid=record-tabs-triggers-count]", "1")
    refute has_element?(view, "[data-testid=trigger-switch]")
    refute has_element?(view, "[data-testid=trigger-by-hand]")
  end

  test "a trigger says when a run last began at its start, a try in the sandbox left out", ctx do
    assert has_element?(open(ctx), "[data-testid=trigger-last]", "last: never")

    start_run!(%{workflow_id: ctx.workflow.id, sandbox: true},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert has_element?(open(ctx), "[data-testid=trigger-last]", "last: never")

    start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)

    assert has_element?(open(ctx), "[data-testid=trigger-last]", words("last: just now"))
  end

  test "the starts of a paused workflow say that they start nothing", ctx do
    last = "[data-testid=trigger-last]"
    assert has_element?(open(ctx), last, "next:")

    MishkaAutomation.pause_workflow!(ctx.workflow, %{}, actor: ctx.admin, tenant: ctx.site.id)
    view = open(ctx)

    assert has_element?(view, last, "paused: it starts nothing")
    refute has_element?(view, last, "next:")
    assert has_element?(view, "[data-testid=trigger-by-hand-on]", "paused: it starts nothing")
  end

  test "a workflow that runs in memory says when it last ran there", ctx do
    %{workflow: workflow} = ctx
    written = "UPDATE mishka_automation_workflows SET live_mode = 'memory' WHERE id = $1"
    MishkaAutomation.Repo.query!(written, [Ecto.UUID.dump!(workflow.id)])
    last = "[data-testid=trigger-last]"
    assert has_element?(open(ctx), last, "last: never")

    counts = %{workflow_id: workflow.id, node: "one", started: 2, ok: 2}

    MishkaAutomation.MemoryStat
    |> Ash.Changeset.for_create(
      :write,
      Map.put(counts, :minute, DateTime.add(DateTime.utc_now(:second), -2, :hour)),
      tenant: workflow.site_id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.create!()

    assert has_element?(open(ctx), last, words("last run in memory: 2 hr. ago"))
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

    html = view |> settled() |> render()

    assert unmarked(html) =~ ~s(The trigger &quot;A webhook&quot; is saved.)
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
             words(
               "#{endpoint.scheme}://localhost:#{endpoint.port}/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}"
             )
           )

    view |> element("[data-testid=triggers-secret-hide]") |> render_click()
    refute unmarked(render(view)) =~ secret

    card = "[data-testid=trigger-#{trigger.id}]"
    code = text(view, card <> " [data-testid=trigger-code]")
    assert String.ends_with?(code, "/webhooks/automation/#{trigger.id}/#{trigger.secret_hint}")
    refute unmarked(code) =~ secret
  end

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  # What the card's Copy puts on the clipboard: the text of its `mishka:copy` dispatch.
  defp copied(view, card) do
    [click] =
      view
      |> element(card <> " [data-testid=trigger-copy]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("phx-click")

    click
    |> Jason.decode!()
    |> Enum.find_value(fn [kind, args] ->
      kind == "dispatch" and args["event"] == "mishka:copy" and args["detail"]["text"]
    end)
  end

  defp webhook!(ctx, verify) do
    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => verify}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    trigger
  end

  defp post_json(path) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> post(path, "{}")
  end

  defp post_signed(address, secret) do
    body = ~s({"order": 42})
    timestamp = to_string(System.system_time(:second))

    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-mishka-timestamp", timestamp)
    |> put_req_header(
      "x-mishka-signature",
      "sha256=" <> MishkaAutomation.Triggers.Secret.signature(secret, timestamp, body)
    )
    |> post(URI.parse(address).path, body)
  end

  test "a signed webhook's card shows and copies its whole working address, which starts the workflow",
       ctx do
    trigger = webhook!(ctx, "hmac_sha256")
    view = open(ctx)
    card = "[data-testid=trigger-#{trigger.id}]"

    address = copied(view, card)
    assert address == text(view, card <> " [data-testid=trigger-code]")
    refute address =~ "…"
    refute has_element?(view, card <> " [data-testid=trigger-sealed]")

    conn = post_signed(address, trigger.__metadata__.secret)
    assert %{"result" => "started"} = json_response(conn, 202)

    assert [%{started_by_kind: :webhook}] =
             MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)
  end

  test "a webhook whose address holds its secret is sealed on its card, with nothing to copy",
       ctx do
    trigger = webhook!(ctx, "address")
    view = open(ctx)
    card = "[data-testid=trigger-#{trigger.id}]"

    refute has_element?(view, card <> " [data-testid=trigger-copy]")
    assert has_element?(view, card <> " [data-testid=trigger-sealed]", "shown once")
    assert text(view, card <> " [data-testid=trigger-code]") =~ "#{trigger.secret_hint}…"
    refute render(view) =~ trigger.__metadata__.secret
  end

  test "Make a new secret asks first, stops the old address, shows the new one once and logs it",
       ctx do
    trigger = webhook!(ctx, "address")
    old = trigger.__metadata__.secret
    old_path = "/webhooks/automation/#{trigger.id}/#{old}"

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_trigger, :secret_replaced]
      ])

    view = open(ctx)
    card = "[data-testid=trigger-#{trigger.id}]"

    view |> element(card <> " [data-testid=trigger-new-secret]") |> render_click()
    assert has_element?(view, "[data-testid=trigger-new-secret-window]", "Make a new secret?")
    view |> element("[data-testid=trigger-new-secret-cancel]") |> render_click()
    refute has_element?(view, "[data-testid=trigger-new-secret-window]")
    assert json_response(post_json(old_path), 202)

    view |> element(card <> " [data-testid=trigger-new-secret]") |> render_click()
    view |> element("[data-testid=trigger-new-secret-confirm]") |> render_click()
    html = view |> settled() |> render()
    assert html =~ "has a new secret. The old address and signature stopped."

    new_address = text(view, "[data-testid=triggers-secret-address]")
    refute new_address =~ old
    assert json_response(post_json(old_path), 404)
    assert json_response(post_json(URI.parse(new_address).path), 202)

    trigger_id = trigger.id

    assert_received {[:mishka_cms, :automation_trigger, :secret_replaced], ^ref, %{count: 1},
                     %{trigger_id: ^trigger_id}}

    view |> element("[data-testid=triggers-secret-hide]") |> render_click()
    refute render(view) =~ new_address

    assert [line] =
             %{
               site_id: ctx.site.id,
               limit: 20,
               resource: to_string(MishkaAutomation.TriggerChange)
             }
             |> MishkaCmsCore.Activity.Query.page()
             |> Enum.filter(&String.starts_with?(&1.id, "automation-trigger-"))

    assert {line.action, line.severity, line.user_id} ==
             {:trigger_secret_replaced, :warn, ctx.admin.id}

    assert line.link == MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id, "triggers")
  end

  test "a viewer cannot make a new secret", ctx do
    trigger = webhook!(ctx, "hmac_sha256")

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.Scope.update(trigger, :new_secret, viewer)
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

  test "a schedule asks its time and says its next starts, and a kept one opens with them", ctx do
    view = open(ctx)
    view |> element("[data-testid=triggers-add]") |> render_click()
    schedule = %{"kind" => "schedule", "how_often" => "week"}

    view |> form() |> render_change(%{"form" => schedule})
    assert has_element?(view, "#trigger-window [data-role=automation-info]", "Next starts")

    view
    |> form()
    |> render_submit(%{"form" => Map.merge(schedule, %{"weekday" => "3", "at" => "17:45"})})

    assert [kept] =
             ctx.workflow.id
             |> MishkaAutomation.list_triggers!(actor: ctx.admin, tenant: ctx.site.id)
             |> Enum.filter(&(&1.settings["cron"] == "45 17 * * 3"))

    assert %{how_often: "week", weekday: "3", at: "17:45"} =
             TriggerForm.defaults(ctx.workflow.id, kept, ctx.site.id)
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

  test "the form says By hand is always on and does not offer it as a choice", ctx do
    view = open(ctx)
    html = view |> element("[data-testid=triggers-add]") |> render_click()

    assert html =~ "By hand is always on"
    refute has_element?(view, "#trigger-window input[value=manual]")
  end

  test "Back to another tab, and off the page, asks over a typed trigger form", ctx do
    path = "/admin/dashboard/automation/workflows/#{ctx.workflow.id}"

    for {to, how} <- [{path, [patch: true]}, {"/admin/dashboard/automation/workflows", []}] do
      view = open(ctx)
      view |> element("[data-testid=triggers-add]") |> render_click()
      refute Leaving.armed?(view)
      view |> form() |> render_change(%{"form" => %{"kind" => "webhook"}})
      Leaving.assert_window_held(view, to, "#trigger-window form", how)
    end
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
    html = view |> settled() |> render()

    assert unmarked(html) =~ "is off. It starts nothing now."
    assert has_element?(view, "[data-testid=trigger-switch][aria-pressed=false]")

    view |> element("[data-testid=trigger-switch]") |> render_click()

    assert unmarked(render(settled(view))) =~
             ~s(The trigger &quot;Every night at 02:00&quot; is on.)
  end

  test "Send a test starts a sandbox run and links to it", ctx do
    view = open(ctx)
    view |> element("[data-testid=trigger-test]") |> render_click()
    html = view |> settled() |> render()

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
    html = view |> settled() |> render()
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

      assert has_element?(view, "[data-testid=trigger-start]", words("Start: g"))
      assert has_element?(view, "[data-testid=trigger-start]", words("Start: Refunds"))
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
