# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.WorkflowMenu do
  @moduledoc false

  def call(%{page: "automation.workflow", kind: :menu_item, parts: parts} = data) do
    item = %{
      key: "test_extension.template",
      label: "Save as a template",
      order: 50,
      handle: {__MODULE__, :save}
    }

    {:reply, %{data | parts: parts ++ [item]}}
  end

  def call(data), do: {:reply, data}

  def save(socket, _params), do: MishkaGervaz.Toast.push(socket, :ok, "Saved as a template.")
end

defmodule MishkaAutomationWeb.WorkflowPageTest do
  @moduledoc """
  One workflow (#56): each of the six states shows its pill, its buttons and its banner, the
  banner stays when the tab changes, a draft's to-do list and publish drawer, the buttons that
  write hidden from a viewer, and the "More actions" entries.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Repo
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Test.{AI, Leaving, StaleVersion}
  alias MishkaAutomationWeb.Workflow.Page
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, PageParts}

  @root "/admin/dashboard/automation/workflows"

  @draft %{
    "meta" => %{"name" => "Weekly digest", "description" => "Sends the weekly digest."},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      },
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    %{admin: admin, project: project, opts: [actor: admin, tenant: site.id]}
  end

  defp draft!(ctx),
    do: create_workflow!(%{project_id: ctx.project.id, draft: @draft}, ctx.opts)

  defp live!(ctx), do: ctx |> draft!() |> MishkaAutomation.publish_workflow!(ctx.opts)

  defp run!(ctx, workflow, set) do
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)

    for {column, value} <- set do
      Repo.query!("UPDATE mishka_automation_runs SET #{column} = $1 WHERE id = $2", [
        value,
        Ecto.UUID.dump!(run.id)
      ])
    end

    run
  end

  defp all_attr(view, selector, attr) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(attr)
  end

  defp open(conn, workflow, query \\ "") do
    {:ok, view, _html} = live(conn, "#{@root}/#{workflow.id}#{query}")
    view
  end

  defp banner(view, kind),
    do: has_element?(view, "[data-testid=workflow-banner][data-kind=#{kind}]")

  test "at level 1 the page says once how many steps ask, and nothing from level 2 on", ctx do
    note = "[data-testid=workflow-level-note]"
    text = "Level 1 asks before every step: 2 steps of this workflow ask."

    live = live!(ctx)
    refute has_element?(open(ctx.conn, live), note)

    lowered = MishkaAutomation.lower_workflow_level!(live, 1, "Watch it.", ctx.opts)

    first = Map.put(@draft, "limits", %{"level" => 1})
    draft = create_workflow!(%{project_id: ctx.project.id, draft: first}, ctx.opts)

    for workflow <- [lowered, draft], tab <- ["", "?tab=trust"] do
      view = open(ctx.conn, workflow, tab)
      assert view |> element(note) |> render() |> unmarked() =~ text
    end
  end

  test "the trail over the title goes back to the workflows list", ctx do
    view = open(ctx.conn, draft!(ctx))
    refute has_element?(view, "[data-testid=workflow-back]")

    view |> element("[data-testid=page-trail] a", "Workflows") |> render_click()
    assert_redirect(view, @root)
  end

  test "a draft: its pill, the builder and Publish, and its to-do list", ctx do
    workflow = draft!(ctx)
    view = open(ctx.conn, workflow)

    assert has_element?(view, "h1", words("Weekly digest"))
    assert has_element?(view, "[data-testid=workflow-state]", words("Draft"))
    assert has_element?(view, "[data-testid=workflow-version-chip]", words("never published"))
    assert has_element?(view, "[data-testid=workflow-publish]", words("Publish version 1"))
    assert has_element?(view, "[data-testid=workflow-open-builder]")
    refute has_element?(view, "[data-testid=workflow-open-builder][data-phx-link]")
    refute has_element?(view, "[data-testid=workflow-run-now]")
    refute has_element?(view, "[data-testid=workflow-pause]")

    assert banner(view, "draft")
    assert has_element?(view, "[data-testid=workflow-to-do-count]", words("3 of 4 done"))
    assert has_element?(view, "[data-testid=workflow-to-do-sandbox][data-done=false]")
    assert has_element?(view, "[data-testid=workflow-to-do-sandbox-action]", words("Try it"))
    assert has_element?(view, "[data-testid=lane-step-fetch]", words("Not tried yet"))
  end

  test "a draft with an AI step opens when its eval suites cannot be read, and leaves them out",
       ctx do
    ask = %{
      "id" => "write",
      "group" => "main",
      "type" => "ai.generate",
      "name" => "Write",
      "settings" => %{"prompt" => "Write it."}
    }

    draft = Map.update!(@draft, "steps", &[ask | &1])
    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    rename!("mishka_automation_eval_suites", "mishka_automation_eval_suites_gone")

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        view = open(ctx.conn, workflow)
        assert has_element?(view, "[data-testid=workflow-to-do-budget]")
        refute has_element?(view, "[data-testid=workflow-to-do-evals]")
      end)

    assert log =~ "the eval suite of workflow #{workflow.id} could not be read"
  end

  test "a draft with an AI step: its month budget, its evals and its checks are on its list",
       ctx do
    ask = %{
      "id" => "write",
      "group" => "main",
      "type" => "ai.generate",
      "name" => "Write",
      "settings" => %{"prompt" => "Write it."}
    }

    draft = Map.update!(@draft, "steps", &[ask | &1])
    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    master = create_user_with_permissions!(["*"], site_id: nil)

    # A day's budget is not a month's.
    budget!(ctx, workflow, :day)

    for actor <- [ctx.admin, master] do
      {:ok, read} = Page.read(workflow.id, actor)
      banner = Page.banner(read, actor)
      real = banner.items

      assert %{done: false, label: "Every AI step has a check"} =
               Enum.find(real, &(&1.key == "checks"))

      assert %{done: false} = Enum.find(real, &(&1.key == "budget"))
      assert %{done: false, label: label} = Enum.find(real, &(&1.key == "evals"))
      assert label =~ "Add an eval case"

      assert unmarked(banner.count) ==
               "#{Enum.count(real, & &1.done)} of #{length(real)} done"
    end

    view = open(ctx.conn, workflow)
    assert has_element?(view, "[data-testid=workflow-to-do-budget][data-done=false]")
    assert has_element?(view, "[data-testid=workflow-to-do-budget-action]", "Set it")
    refute has_element?(view, "[data-testid=workflow-to-do-budget] [data-role=sample]")

    assert has_element?(view, "[data-testid=workflow-to-do-checks-action]", "Add one")
    refute has_element?(view, "[data-testid=workflow-to-do-evals] [data-role=sample]")

    assert has_element?(
             view,
             "[data-testid=workflow-to-do-evals-action][href*='/automation/evals/']",
             "Open the suite"
           )

    budget!(ctx, workflow, :month)
    view = open(ctx.conn, workflow)
    assert has_element?(view, "[data-testid=workflow-to-do-budget][data-done=true]")
  end

  defp budget!(ctx, workflow, period) do
    attributes = %{scope: :workflow, scope_id: workflow.id, period: period, cap: 5}

    MishkaAutomation.Budget
    |> Ash.Changeset.for_create(:set, attributes, ctx.opts)
    |> Ash.create!()
  end

  test "Publish opens the drawer, closed while an item is open, then makes version 1 live",
       ctx do
    workflow = draft!(ctx)
    view = open(ctx.conn, workflow)

    view |> element("[data-testid=workflow-publish]") |> render_click()
    assert has_element?(view, "[data-testid=publish-item-sandbox]", words("Still open"))
    refute has_element?(view, "[data-testid=publish-go]")

    start_run!(%{workflow_id: workflow.id, sandbox: true}, ctx.opts)
    view = open(ctx.conn, workflow)
    view |> element("[data-testid=workflow-publish]") |> render_click()
    assert has_element?(view, "[data-testid=publish-note]", words("version 1 live"))

    publish(view)
    assert unmarked(render(view)) =~ "is live as version 1."
    assert has_element?(view, "[data-testid=workflow-version-chip]", words("v1 live"))
  end

  defp attr_of(view, at, name) do
    [value] =
      view |> element(at) |> render() |> LazyHTML.from_fragment() |> LazyHTML.attribute(name)

    value
  end

  # The button under the drawer sends the form in it.
  defp publish(view, asked \\ %{}) do
    at = "#workflow-publish-drawer [data-testid=publish-asked] form"
    button = "[data-testid=publish-go][type=submit][form='#{attr_of(view, at, "id")}']"
    assert has_element?(view, button)
    view |> form(at, %{"form" => asked}) |> render_submit()
  end

  describe "a live workflow with changes that are not published" do
    setup ctx do
      workflow = live!(ctx)
      changed = put_in(workflow.draft, ["steps", Access.at(0), "name"], "Fetch the news")
      %{workflow: MishkaAutomation.save_draft!(workflow, changed, ctx.opts)}
    end

    test "says that its settings changed when only who answers its cards did, and Compare names it",
         ctx do
      %{definition: live} = Ash.load!(ctx.workflow, :live_version, ctx.opts).live_version
      people = %{"cards" => %{"answered_by" => ["user:" <> ctx.admin.id]}}
      draft = Map.merge(ctx.workflow.draft, %{"steps" => live["steps"], "metadata" => people})
      workflow = MishkaAutomation.save_draft!(ctx.workflow, draft, ctx.opts)

      view = open(ctx.conn, workflow)
      view |> element("[data-testid=workflow-publish]") |> render_click()
      assert drawer_text(view, "publish-changes") =~ "Changes its settings"

      view = open(ctx.conn, workflow)
      view |> element("[data-testid=workflow-unpublished]") |> render_click()
      change = "[data-testid=version-drawer-live] [data-testid=version-change]"
      assert has_element?(view, change, words("Its settings"))
      assert has_element?(view, change, words("Who answers its cards"))

      MishkaAutomation.publish_workflow!(workflow, ctx.opts)
      view = open(ctx.conn, workflow, "?tab=versions")
      render_async(view)
      chips = "[data-testid=version-2] [data-testid=version-changes]"
      assert has_element?(view, chips, words("its settings changed"))
    end

    for who <- [:site_admin, :master] do
      test "is published from its own page by a #{who}: what changed, what is open, then v2",
           ctx do
        conn = if unquote(who) == :master, do: master_conn(ctx), else: ctx.conn
        view = open(conn, ctx.workflow)
        assert has_element?(view, "[data-testid=workflow-unpublished]")
        assert has_element?(view, "[data-testid=workflow-edit]")
        assert has_element?(view, "[data-testid=workflow-publish]", words("Publish v2"))

        view |> element("[data-testid=workflow-publish]") |> render_click()
        assert drawer_text(view, "publish-changes") =~ "Since v1"
        assert drawer_text(view, "publish-changes") =~ "Fetch the news"
        assert drawer_text(view, "publish-note") =~ "Until then v1 stays live."
        refute has_element?(view, "[data-testid=publish-go]")

        # What is open has its button here, since a live workflow's page draws no to-do list.
        view |> element("[data-testid=workflow-to-do-sandbox-action]") |> render_click()
        assert has_element?(view, "#workflow-run-window input[type=checkbox][checked]")

        start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
        view = open(conn, ctx.workflow)
        view |> element("[data-testid=workflow-publish]") |> render_click()
        assert drawer_text(view, "publish-note") =~ "makes version 2 live: new runs use it"

        publish(view)
        assert unmarked(render(view)) =~ "is live as version 2."
        refute has_element?(view, "[data-testid=workflow-unpublished]")
        refute has_element?(view, "[data-testid=workflow-publish]")
      end
    end

    for who <- [:site_admin, :master] do
      test "keeps the note of what changed that a model wrote for a #{who}, and needs none",
           ctx do
        stand_in = AI.stand_in!()
        AI.provider!(stand_in, ctx.opts)
        start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
        conn = if unquote(who) == :master, do: master_conn(ctx), else: ctx.conn

        view = open(conn, ctx.workflow)
        # The page reads nothing for the note before its window is opened.
        refute has_element?(view, "[data-testid=change-note]")
        view |> element("[data-testid=workflow-publish]") |> render_click()
        render_async(view)
        asked = "[data-testid=publish-asked] "
        refute has_element?(view, asked <> "textarea[required]")
        assert has_element?(view, asked <> "[data-testid=change-note-write][aria-disabled=false]")

        AI.expect_call(stand_in, {:object, %{"note" => "Fetches the news now."}})
        view |> element(asked <> "[data-testid=change-note-write]") |> render_click()
        render_async(view)
        writer = attr_of(view, asked <> "[data-testid=change-note]", "id")
        view |> with_target("#" <> writer) |> render_hook("put", %{})
        assert has_element?(view, asked <> "textarea", "Fetches the news now.")

        publish(view, %{"tell" => "false"})
        assert unmarked(render(view)) =~ "is live as version 2."

        assert %{number: 2, note: "Fetches the news now."} =
                 Ash.load!(ctx.workflow, :live_version, [reuse_values?: false] ++ ctx.opts).live_version
      end
    end

    test "a publish that is refused keeps what was written in its window", ctx do
      start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
      view = open(ctx.conn, ctx.workflow)
      view |> element("[data-testid=workflow-publish]") |> render_click()

      # Its try in the sandbox is no more, and the page was not told.
      Repo.query!("UPDATE mishka_automation_runs SET sandbox = false WHERE workflow_id = $1", [
        Ecto.UUID.dump!(ctx.workflow.id)
      ])

      publish(view, %{"note" => "Fetches the news", "tell" => "false"})
      refute unmarked(render(view)) =~ "is live as version"
      assert has_element?(view, "[data-testid=publish-asked] textarea", "Fetches the news")
    end

    test "stays paused when it is published while it is paused", ctx do
      start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
      MishkaAutomation.pause_workflow!(ctx.workflow, %{reason: "Holiday"}, ctx.opts)
      view = open(ctx.conn, ctx.workflow)
      view |> element("[data-testid=workflow-publish]") |> render_click()
      assert drawer_text(view, "publish-note") =~ "The workflow stays paused."
      publish(view)
      assert has_element?(view, "[data-testid=workflow-state]", "Paused")
    end

    test "offers no Publish to a viewer, nor when nothing changed", ctx do
      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        ctx.opts
      )

      view = open(log_in(build_conn_for_host(), viewer), ctx.workflow)
      assert has_element?(view, "[data-testid=workflow-unpublished]")
      refute has_element?(view, "[data-testid=workflow-publish]")
      refute has_element?(view, "#workflow-publish-drawer")

      refute has_element?(open(ctx.conn, live!(ctx)), "[data-testid=workflow-publish]")
    end

    defp master_conn(ctx) do
      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
      log_in(build_conn_for_host(), master)
    end

    defp drawer_text(view, testid),
      do:
        view
        |> element("#workflow-publish-drawer [data-testid=#{testid}]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> unmarked()
        |> String.split()
        |> Enum.join(" ")
  end

  test "Run now whose live version no longer builds says why in its window, with one warning",
       ctx do
    workflow = live!(ctx)

    StaleVersion.make!(workflow)

    view = open(ctx.conn, workflow)
    view |> element("[data-testid=workflow-run-now]") |> render_click()

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        view
        |> form("#workflow-run-window form", %{"form" => %{"input" => %{"input" => "x"}}})
        |> render_submit()
      end)

    assert has_element?(
             view,
             "#workflow-run-window [role=alert]",
             StaleVersion.refusal()
           )

    assert MishkaAutomation.list_runs!(ctx.opts) == []
    assert [_one] = Regex.scan(~r/\[warning\]/, log)
    assert log =~ "its live version #{workflow.live_version_id} does not build"
    refute log =~ "[error]"
  end

  test "Try it opens Run now with the sandbox on", ctx do
    workflow = draft!(ctx)
    view = open(ctx.conn, workflow)

    view |> element("[data-testid=workflow-to-do-sandbox-action]") |> render_click()
    assert has_element?(view, "[data-testid=run-note]", words("Level 2"))
    assert has_element?(view, "#workflow-run-window input[type=checkbox][checked]")
  end

  test "on a phone: the lane, Facts and Runs are the tabs, and the rest wait under More", ctx do
    workflow = live!(ctx)
    view = open(ctx.conn, workflow)

    tabs = fn ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=phone-tabs] [role=tab]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
    end

    assert [lane, facts, runs] = tabs.()
    assert {lane, facts} == {"The lane", "Facts"}
    assert runs =~ "Runs"
    assert has_element?(view, "#workflow-phone-more [data-testid=record-more]", "More")

    # The lane shows its own half of Overview, Facts the other; a wide screen shows both.
    assert has_element?(view, "[data-testid=phone-tabs-overview][aria-selected=true]")
    assert has_element?(view, "[data-testid=overview-facts][class*='max-[640px]:hidden']")
    view |> element("[data-testid=phone-tabs-facts]") |> render_click()
    assert has_element?(view, "[data-testid=phone-tabs-facts][aria-selected=true]")
    refute has_element?(view, "[data-testid=overview-facts][class*='max-[640px]:hidden']")
    assert has_element?(view, "[data-testid=record-tabs-overview][aria-selected=true]")

    for key <- ~w(versions trust checks settings) do
      view |> element("[data-testid=phone-tab-#{key}]") |> render_click()
      assert has_element?(view, "[data-testid=record-tabs-#{key}][aria-selected=true]")
      assert has_element?(view, "[data-testid=phone-tab-#{key}][aria-current=page]")
      refute has_element?(view, "[data-testid=phone-tabs] [aria-selected=true]")
    end

    # The open one names the button, so a phone says where it is.
    assert has_element?(view, "#workflow-phone-more [data-testid=record-more]", "Settings")
  end

  test "a long word of its name or its description breaks inside the head", ctx do
    view = open(ctx.conn, live!(ctx), "")
    breaks = ~s([class*="overflow-wrap:anywhere"])

    assert has_element?(view, "[data-testid=page-head] h1" <> breaks, "Weekly digest")
    assert has_element?(view, "[data-testid=workflow-head-description]" <> breaks)
  end

  test "on a phone: a tab under More asks before a typed form is lost", ctx do
    workflow = live!(ctx)
    view = open(ctx.conn, workflow, "?tab=settings")

    view
    |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
    |> render_change()

    render(view)
    view |> element("[data-testid=phone-tab-versions]") |> render_click()
    assert unmarked(render(view)) =~ "Discard your changes?"
    assert has_element?(view, "[data-testid=record-tabs-settings][aria-selected=true]")
  end

  test "on a phone: a status box, and Run now and Pause sit at the bottom",
       ctx do
    workflow = live!(ctx)
    run!(ctx, workflow, %{state: "succeeded", steps_done: 2})
    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=workflow-phone-status]", words("Healthy · Level 2"))
    assert has_element?(view, "[data-testid=workflow-phone-status]", words("Finished"))
    assert has_element?(view, "[data-testid=workflow-phone-actions]")
    refute has_element?(view, "[data-testid=workflow-phone-resume]")

    [head_run] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=workflow-run-now]")
      |> LazyHTML.attribute("class")

    assert unmarked(head_run) =~ "max-[640px]:hidden"

    view |> element("[data-testid=workflow-phone-run-now]") |> render_click()
    assert has_element?(view, "[data-testid=run-note]")

    view |> element("[data-testid=workflow-phone-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "On the train"})

    assert has_element?(view, "[data-testid=workflow-phone-status]", words("Paused"))
    assert has_element?(view, "[data-testid=workflow-phone-resume]")
    refute has_element?(view, "[data-testid=workflow-phone-run-now]")
  end

  test "on a phone a workflow archived after a pause says that nothing starts it", ctx do
    paused = MishkaAutomation.pause_workflow!(live!(ctx), %{reason: "Quiet"}, ctx.opts)
    archived = MishkaAutomation.archive_workflow!(paused, %{reason: "Old"}, ctx.opts)
    view = open(ctx.conn, archived)

    assert has_element?(view, "[data-testid=workflow-phone-status]", words("Archived"))
    assert has_element?(view, "[data-testid=workflow-phone-status]", "Nothing starts it")
    refute has_element?(view, "[data-testid=workflow-phone-status]", "On again")

    assert has_element?(view, "[data-testid=workflow-version-chip]", words("v1"))
    refute has_element?(view, "[data-testid=workflow-version-chip]", words("v1 live"))
  end

  test "healthy: Run now, Pause and Edit in the builder, and the green line", ctx do
    workflow = live!(ctx)
    run!(ctx, workflow, %{state: "succeeded", steps_done: 2})
    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=workflow-state]", words("Healthy"))
    assert has_element?(view, "[data-testid=workflow-version-chip]", words("v1 live"))
    assert has_element?(view, "[data-testid=workflow-run-now]")
    assert has_element?(view, "[data-testid=workflow-pause]")
    assert has_element?(view, "[data-testid=workflow-edit]")
    refute has_element?(view, "[data-testid=workflow-publish]")
    assert banner(view, "healthy")
    assert unmarked(render(view)) =~ "of its finished runs went well"
  end

  test "on a phone the builder is not offered, and a note says why", ctx do
    workflow = draft!(ctx)
    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=phone-builder-note].hidden", "needs a wide screen")
    assert has_element?(view, "[data-testid=workflow-open-builder].max-\\[640px\\]\\:hidden")
    assert has_element?(view, "[data-testid=workflow-to-do-sandbox-action]")
  end

  test "running: the run's number, its step and Follow the run", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "running", current_step_id: "fetch"})
    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=workflow-state]", words("Running"))
    assert banner(view, "running")

    assert has_element?(
             view,
             "[data-testid=workflow-banner]",
             words("Run #1 is at step 1 of 2: Fetch")
           )

    assert has_element?(
             view,
             ~s([data-testid=workflow-follow-run][href="/admin/dashboard/automation/runs/#{run.id}?follow=newest"])
           )
  end

  test "waiting: the step it waits at and Answer the card", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "waiting", current_step_id: "ask", steps_done: 1})

    Ash.Seed.seed!(MishkaAutomation.Wait, %{
      run_id: run.id,
      site_id: ctx.site.id,
      step_id: "ask",
      kind: :decision
    })

    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=workflow-state]", words("Waiting for you"))

    assert has_element?(
             view,
             "[data-testid=workflow-banner]",
             words("A run waits for a person at \"Ask\"")
           )

    assert has_element?(view, "[data-testid=workflow-answer-card]")
  end

  test "waiting: the banner says who asked, the card's person, else its step", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "waiting", current_step_id: "ask", steps_done: 1})

    card =
      Ash.Seed.seed!(MishkaAutomation.Wait, %{
        run_id: run.id,
        site_id: ctx.site.id,
        step_id: "ask",
        kind: :decision,
        decision: %{"prompt" => "Publish the post", "step_name" => "Ask the editor"}
      })

    view = open(ctx.conn, workflow)

    assert has_element?(
             view,
             "[data-testid=workflow-banner]",
             words("Publish the post. Asked by the step \"Ask the editor\".")
           )

    Ash.Seed.update!(card, %{
      decision: %{"prompt" => "Go up a level", "asked_by" => "Lena Fischer"}
    })

    view = open(ctx.conn, workflow)
    assert has_element?(view, "[data-testid=workflow-banner]", words("Asked by Lena Fischer."))
  end

  test "waiting: the banner names the step that asks, not the end of the group the run stands at",
       ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "waiting", current_step_id: "fetch", steps_done: 1})

    why =
      "This workflow is at level 1, and at this level this step waits for a person before it runs."

    Ash.Seed.seed!(MishkaAutomation.Wait, %{
      run_id: run.id,
      site_id: ctx.site.id,
      step_id: "ask",
      kind: :decision,
      decision: %{
        "level_gate" => true,
        "prompt" =>
          "At this workflow's level, \"Run a script\" waits for a person before it runs.",
        "why" => why,
        "step_name" => "Run a script"
      }
    })

    said =
      ctx.conn
      |> open(workflow)
      |> element("[data-testid=workflow-banner]")
      |> render()
      |> unmarked()

    assert said =~ "A run waits for a person at &quot;Run a script&quot;"
    assert said =~ why
    refute said =~ "At this workflow&#39;s level"
  end

  test "a stopped run's step that waited reads stopped in the lane, not running", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "cancelled", current_step_id: "ask"})

    Ash.Seed.seed!(MishkaAutomation.StepRun, %{
      run_id: run.id,
      site_id: ctx.site.id,
      step_id: "ask",
      type: "approval",
      state: :waiting,
      key: "ask",
      execution_id: "ask"
    })

    view = open(ctx.conn, workflow)
    assert has_element?(view, "[data-testid=lane-step-ask][data-state=stopped]")
    refute has_element?(view, "[data-testid=lane-step-ask]", "Running now")
  end

  test "the lane marks a step's loop round, its retry and a kept step", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "failed", current_step_id: "ask"})

    for {step_id, type, state, extra} <- [
          {"fetch", "http", :kept, %{}},
          {"ask", "approval", :succeeded, %{visit: 1}},
          {"ask", "approval", :failed, %{visit: 2, attempt: 3}}
        ] do
      Ash.Seed.seed!(
        MishkaAutomation.StepRun,
        Map.merge(
          %{
            run_id: run.id,
            site_id: ctx.site.id,
            step_id: step_id,
            type: type,
            state: state,
            key: "#{step_id}:#{map_size(extra)}:#{state}",
            execution_id: "#{step_id}:#{map_size(extra)}:#{state}"
          },
          extra
        )
      )
    end

    view = open(ctx.conn, workflow)

    assert has_element?(
             view,
             "[data-testid=lane-step-fetch][data-state=kept]",
             words("Kept from before")
           )

    assert has_element?(view, "[data-testid=lane-step-ask][data-state=fail]")
    assert has_element?(view, "[data-testid=lane-round-ask]", words("round 2"))
    assert has_element?(view, "[data-testid=lane-try-ask]", words("try 3"))
    refute has_element?(view, "[data-testid=lane-round-fetch]")
    refute has_element?(view, "[data-testid=lane-try-fetch]")
  end

  test "failing: where it stopped, the error, and the failed run", ctx do
    workflow = live!(ctx)

    run =
      run!(ctx, workflow, %{
        state: "failed",
        current_step_id: "fetch",
        error: "The site answered 500."
      })

    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=workflow-state]", "Failing")
    assert banner(view, "failing")
    assert has_element?(view, "[data-testid=workflow-error]", "The site answered 500.")
    assert has_element?(view, "[data-testid=workflow-run-again]")

    assert has_element?(
             view,
             ~s([data-testid=workflow-open-failed-run][href="/admin/dashboard/automation/runs/#{run.id}?step=fetch"])
           )
  end

  test "failing: Run it again opens with the failed run's input, but a hidden value", ctx do
    workflow = live!(ctx)

    run!(ctx, workflow, %{
      state: "failed",
      current_step_id: "fetch",
      input: %{"url" => "https://a.example/x", "password" => "s3cret-value"}
    })

    view = open(ctx.conn, workflow)
    view |> element("[data-testid=workflow-run-again]") |> render_click()

    form = "#workflow-run-window form"
    assert has_element?(view, ~s(#{form} input[value="https://a.example/x"]))
    assert has_element?(view, ~s(#{form} input[placeholder="Hidden, type it again"]))
    refute view |> element(form) |> render() =~ "s3cret-value"

    view |> element("[data-testid=workflow-run-now]") |> render_click()
    refute has_element?(view, ~s(#{form} input[value="https://a.example/x"]))
  end

  test "failing: the banner names the connection the step was refused by, and opens it", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "failed", current_step_id: "fetch"})

    connection =
      MishkaAutomation.create_connection!(
        %{
          name: "Warehouse API",
          kind: "api_key",
          base_url: "https://warehouse.example.com",
          secret: "wh-secret"
        },
        ctx.opts
      )

    Ash.create!(
      MishkaAutomation.ConnectionCall,
      %{
        connection_id: connection.id,
        run_id: run.id,
        workflow_id: workflow.id,
        step_id: "fetch",
        status: 401,
        outcome: :refused
      },
      action: :record,
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}}
    )

    view = open(ctx.conn, workflow)

    assert has_element?(
             view,
             "[data-testid=workflow-banner]",
             words(~s(The connection "Warehouse API" was refused with 401))
           )

    assert [href] = all_attr(view, "[data-testid=workflow-open-connection]", "href")
    assert unmarked(href) =~ "/settings/connections/#{connection.slug}"
    assert unmarked(URI.decode_query(URI.parse(href).query)["from"]) == "workflow:" <> workflow.id
  end

  test "failing: without a connection call the banner keeps its plain sentence", ctx do
    workflow = live!(ctx)
    run!(ctx, workflow, %{state: "failed", current_step_id: "fetch"})
    view = open(ctx.conn, workflow)

    assert has_element?(view, "[data-testid=workflow-banner]", "The latest run failed.")
    refute has_element?(view, "[data-testid=workflow-open-connection]")
  end

  test "failing: the dark box shows what the failed step wrote", ctx do
    workflow = live!(ctx)
    run = run!(ctx, workflow, %{state: "failed", current_step_id: "fetch"})

    step_run =
      Ash.create!(
        MishkaAutomation.StepRun,
        %{
          run_id: run.id,
          step_id: "fetch",
          type: "http",
          key: "fetch",
          execution_id: run.id
        },
        action: :record,
        authorize?: false,
        tenant: ctx.site.id
      )

    Repo.query!(
      "UPDATE mishka_automation_step_runs SET state = 'failed', output = $1, error = $2 WHERE id = $3",
      [%{"status" => 500}, "The site answered 500.", Ecto.UUID.dump!(step_run.id)]
    )

    view = open(ctx.conn, workflow)

    assert has_element?(
             view,
             "[data-testid=workflow-banner]",
             words("Failing: stopped at \"Fetch\"")
           )

    assert has_element?(view, "[data-testid=workflow-error-detail]", words(~s("status": 500)))
  end

  test "failing: the list's line and the banner name the run's own failed step and when it ended, in the site's zone",
       ctx do
    site_zone!(ctx, "Asia/Tokyo")

    workflow = live!(ctx)
    now = DateTime.utc_now()
    finished = DateTime.add(now, -2, :hour)

    run =
      run!(ctx, workflow, %{
        state: "failed",
        current_step_id: "ask",
        finished_at: DateTime.to_naive(finished),
        updated_at: DateTime.to_naive(DateTime.add(now, -1, :minute))
      })

    step_run =
      Ash.create!(
        MishkaAutomation.StepRun,
        %{run_id: run.id, step_id: "fetch", type: "http", key: "fetch", execution_id: run.id},
        action: :record,
        authorize?: false,
        tenant: ctx.site.id
      )

    Repo.query!("UPDATE mishka_automation_step_runs SET state = 'failed' WHERE id = $1", [
      Ecto.UUID.dump!(step_run.id)
    ])

    at = MishkaAutomationWeb.Run.Words.clock(finished, now, "Asia/Tokyo")

    view = open(ctx.conn, workflow)
    banner = view |> element("[data-testid=workflow-banner]") |> render()
    assert unmarked(banner) =~ "stopped at &quot;Ask&quot; · #{unmarked(at)}"
    refute banner =~ "Asia/Tokyo"

    {:ok, list, _html} = live(ctx.conn, @root)
    settled(list)
    line = list |> element("[data-testid=workflow-latest]") |> render()
    assert unmarked(line) =~ "Failed at &quot;Ask&quot; · #{unmarked(at)}"
  end

  test "paused: Turn on again instead of Run now and Pause; Pause asks, and Undo turns it on",
       ctx do
    workflow = live!(ctx)
    view = open(ctx.conn, workflow)

    view |> element("[data-testid=workflow-pause]") |> render_click()
    render_submit(view, "question_confirm", %{"reason" => "Redesign"})

    assert has_element?(view, "[data-testid=workflow-state]", "Paused")
    assert banner(view, "paused")
    assert has_element?(view, "[data-testid=workflow-banner]", "Redesign")
    assert has_element?(view, "[data-testid=workflow-resume]")
    refute has_element?(view, "[data-testid=workflow-run-now]")

    view |> element("[data-testid=workflow-banner-resume]") |> render_click()
    assert has_element?(view, "[data-testid=workflow-state]", "Not run yet")
  end

  test "the banner stays when the tab changes", ctx do
    workflow = draft!(ctx)
    view = open(ctx.conn, workflow, "?tab=nope")

    assert banner(view, "draft")
    assert has_element?(view, "[data-testid=workflow-overview]")
  end

  test "a viewer sees no button that writes and no More actions", ctx do
    workflow = live!(ctx)

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
      ctx.opts
    )

    conn = log_in(build_conn_for_host(), viewer)
    view = open(conn, workflow)

    assert has_element?(view, "h1", "Weekly digest")

    for button <- ~w(workflow-run-now workflow-pause workflow-edit workflow-publish) do
      refute has_element?(view, "[data-testid=#{button}]"), button
    end

    refute has_element?(view, "#workflow-more")
  end

  test "More actions: Duplicate makes a draft copy, Archive asks why", ctx do
    workflow = live!(ctx)
    view = open(ctx.conn, workflow)

    view |> element("[data-testid=workflow-menu-duplicate]") |> render_click()
    assert unmarked(render(view)) =~ "A copy was made as a draft at level 1."
    assert {:ok, workflows} = MishkaAutomation.list_workflows(ctx.opts)
    [copy] = Enum.reject(workflows, &(&1.id == workflow.id))

    assert has_element?(
             view,
             ~s(a[href="/admin/dashboard/automation/workflows/#{copy.id}"]),
             words("See it")
           )

    view |> element("[data-testid=workflow-menu-archive]") |> render_click()
    assert unmarked(render(view)) =~ "Archive &quot;Weekly digest&quot;?"
  end

  test "Duplicate copies how it runs and its memory limit, and starts the copy at level 1", ctx do
    {:ok, _on} = MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])

    workflow =
      ctx |> live!() |> Ash.Seed.update!(%{run_mode: :memory, memory_at_once: 40, level: 2})

    copy = MishkaAutomation.duplicate_workflow!(workflow.id, ctx.opts)
    assert {copy.run_mode, copy.memory_at_once, copy.level} == {:memory, 40, 1}

    {:ok, _off} = MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [])
    copy = MishkaAutomation.duplicate_workflow!(workflow.id, ctx.opts)
    assert copy.run_mode == :durable
  end

  describe "several runs at once" do
    defp older!(ctx, workflow, set, minutes),
      do:
        run!(
          ctx,
          workflow,
          Map.put(set, :inserted_at, DateTime.add(DateTime.utc_now(), -minutes, :minute))
        )

    test "the banner opens the card that waits longest, also behind many newer runs", ctx do
      workflow = live!(ctx)

      [oldest | _newer] =
        for minutes <- [9, 6, 3] do
          run = older!(ctx, workflow, %{state: "waiting", current_step_id: "ask"}, minutes)

          Ash.Seed.seed!(MishkaAutomation.Wait, %{
            run_id: run.id,
            site_id: ctx.site.id,
            step_id: "ask",
            kind: :decision,
            decision: %{"prompt" => "Send it?", "step_name" => "Ask"},
            inserted_at: DateTime.add(DateTime.utc_now(), -minutes, :minute)
          })
        end

      for _newer <- 1..6, do: run!(ctx, workflow, %{state: "held"})
      view = open(ctx.conn, workflow)

      assert has_element?(
               view,
               "[data-testid=workflow-answer-card][href$='/decisions?card=#{oldest.id}']"
             )
    end

    test "a card on an older run shows the workflow waiting while a newer run runs", ctx do
      workflow = live!(ctx)
      older = older!(ctx, workflow, %{state: "waiting", current_step_id: "ask", steps_done: 1}, 5)

      Ash.Seed.seed!(MishkaAutomation.Wait, %{
        run_id: older.id,
        site_id: ctx.site.id,
        step_id: "ask",
        kind: :decision
      })

      newer = run!(ctx, workflow, %{state: "running", current_step_id: "fetch"})
      view = open(ctx.conn, workflow)

      assert has_element?(view, "[data-testid=workflow-state]", words("Waiting for you"))

      assert has_element?(
               view,
               "[data-testid=workflow-banner]",
               words("A run waits for a person at \"Ask\"")
             )

      assert has_element?(view, "[data-testid=workflow-answer-card]")

      assert has_element?(
               view,
               ~s([data-testid=lane-run-#{newer.id}][aria-current=true]),
               words("newest")
             )

      assert has_element?(view, "[data-testid=lane-run-#{older.id}]", words("Waits for a person"))
    end

    test "a run that waits on no person leaves the newer run's state", ctx do
      workflow = live!(ctx)
      older!(ctx, workflow, %{state: "succeeded"}, 5)
      run!(ctx, workflow, %{state: "running", current_step_id: "fetch"})
      view = open(ctx.conn, workflow)

      assert has_element?(view, "[data-testid=workflow-state]", "Running")
      refute has_element?(view, "[data-testid=lane-runs]")
    end

    test "pressing a run shows its lane; the banner keeps speaking of the newest", ctx do
      workflow = live!(ctx)
      older = older!(ctx, workflow, %{state: "running", current_step_id: "fetch"}, 5)
      newer = run!(ctx, workflow, %{state: "running", current_step_id: "ask", steps_done: 1})
      view = open(ctx.conn, workflow)

      view |> element("[data-testid=lane-run-#{older.id}]") |> render_click()

      assert_patch(view, "#{@root}/#{workflow.id}?tab=overview&run=#{older.id}")
      assert has_element?(view, ~s([data-testid=lane-run-#{older.id}][aria-current=true]))
      assert has_element?(view, "[data-testid=lane-run-#{newer.id}]", words("newest"))

      assert has_element?(
               view,
               "[data-testid=workflow-banner]",
               words("Run #2 is at step 2 of 2: Ask")
             )
    end

    test "a run of another workflow in the address is not shown", ctx do
      workflow = live!(ctx)
      other = live!(ctx)
      theirs = run!(ctx, other, %{state: "running"})
      run!(ctx, workflow, %{state: "running"})
      view = open(ctx.conn, workflow, "?run=#{theirs.id}")

      refute has_element?(view, "[data-testid=lane-run-#{theirs.id}]")
    end

    test "past five runs that have not ended, the rest is one link to the Runs page", ctx do
      workflow = live!(ctx)
      for minutes <- 1..6, do: older!(ctx, workflow, %{state: "running"}, minutes)
      view = open(ctx.conn, workflow)

      assert has_element?(view, "[data-testid=lane-runs] a[data-testid^=lane-run-]", "newest")
      assert view |> element("[data-testid=lane-runs]") |> render() =~ "1 more not ended"

      assert has_element?(
               view,
               ~s([data-testid=lane-runs-more][href="/admin/dashboard/automation/runs?workflow=#{workflow.id}&state=running"])
             )
    end
  end

  describe "the Overview tab" do
    test "a workflow that never ran: the lane not tried, No run yet and Try it in the sandbox",
         ctx do
      workflow = draft!(ctx)
      view = open(ctx.conn, workflow)
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=lane-step-fetch][data-state=untried]",
               "Not tried yet"
             )

      assert has_element?(view, "[data-testid=latest-none]", "No run yet")
      assert has_element?(view, "[data-testid=latest-try]")
      assert has_element?(view, "[data-testid=fact-project]", "Content")
      assert has_element?(view, "[data-testid=fact-version]", "Draft · not published yet")
    end

    test "the activity legend names failed runs beside a swatch in their bars' colour", ctx do
      view = open(ctx.conn, live!(ctx))
      html = view |> settled() |> render() |> LazyHTML.from_fragment()
      fill = &(html |> LazyHTML.query(&1) |> LazyHTML.attribute("class") |> hd() |> bg())

      assert has_element?(view, "[data-testid=activity-legend-failed]", "Failed runs")

      assert fill.("[data-testid=activity-legend-swatch]") ==
               fill.("[data-testid=activity-failed]")

      refute has_element?(view, "[data-testid=activity-legend]", "Rose")
    end

    defp bg(class), do: class |> String.split() |> Enum.find(&String.starts_with?(&1, "bg-"))

    test "a workflow with no AI step: its cost, its spend this month, its tools and the proof",
         ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow)
      render_async(view)

      assert has_element?(view, "[data-testid=activity-cost]", words("n/a"))
      assert has_element?(view, "[data-testid=fact-budget]", words("$0.00, no budget set"))

      assert has_element?(
               view,
               "[data-testid=uses-tools] [data-testid=uses-chip]",
               words("Call a web address")
             )

      assert has_element?(view, "[data-testid=uses-models]", words("None. It has no AI step."))

      assert has_element?(
               view,
               "[data-testid=uses-knowledge]",
               words("None. It has no Search Knowledge step.")
             )

      assert has_element?(view, "[data-testid=proof-evals]", words("none"))
      assert has_element?(view, "[data-testid=proof-step-checks]", "None")

      assert has_element?(
               view,
               ~s([data-testid=proof-checks][href="#{@root}/#{workflow.id}?tab=checks"])
             )
    end

    test "a step that uses a Library tool names that tool, linked to its Tool page", ctx do
      step = %{
        "id" => "use",
        "group" => "fetch",
        "type" => "cms.tool_call",
        "name" => "Use",
        "settings" => %{"tool" => "runtime:redirect:create", "args" => %{}}
      }

      draft = Map.update!(@draft, "steps", &(&1 ++ [step]))
      workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
      view = open(ctx.conn, workflow)
      render_async(view)

      assert has_element?(
               view,
               ~s([data-testid=uses-tools] [data-testid=uses-chip][href="#{MishkaAutomationWeb.Routes.tool_path("runtime:redirect:create")}"]),
               "Create a redirect"
             )
    end

    test "an AI step's prompt, skills and the models that answer it are its own", ctx do
      stand_in = MishkaAutomation.Test.AI.stand_in!()
      %{models: models} = MishkaAutomation.Test.AI.provider!(stand_in, ctx.opts)

      ai = fn id, settings ->
        %{
          "id" => id,
          "group" => "fetch",
          "type" => "ai.generate",
          "name" => id,
          "settings" => settings
        }
      end

      steps = [
        ai.("write", %{"prompt" => "Write about tea", "skills" => ["house-style"]}),
        ai.("again", %{"prompt" => "Again", "model_id" => models["stand-in-large"].id}),
        ai.("later", %{"prompt" => "Later", "job" => "writing"}),
        ai.("mine", %{"prompt" => "Mine", "work" => "mine"}),
        %{
          ai.("hand", %{"task" => "Read it", "agent" => "opencode", "skills" => ["shop-style"]})
          | "type" => "agent.session"
        }
      ]

      draft = Map.update!(@draft, "steps", &(&1 ++ steps))
      workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
      view = open(ctx.conn, workflow)
      render_async(view)

      agents = ["Any coding agent", "OpenCode"]

      for name <- ["stand-in-small", "stand-in-large", "Writing (no model yet)" | agents],
          do: assert(has_element?(view, "[data-testid=uses-models]", words(name)), name)

      for skill <- ~w(house-style shop-style),
          do:
            assert(
              has_element?(
                view,
                "[data-testid=uses-skills] [data-testid=uses-chip][href$='/skills/#{skill}']",
                skill
              )
            )

      view |> element("[data-testid=lane-step-write]") |> render_click()
      assert has_element?(view, "[data-testid=step-drawer-prompt]", "Write about tea")

      lane =
        MishkaAutomationWeb.Workflow.Page.lane(%{
          draft: draft,
          shown_state: :draft,
          latest_run: nil
        })

      {_models, asked} =
        MishkaAutomation.Test.Case.queries(fn ->
          MishkaAutomationWeb.Workflow.Page.ai_models(lane, ctx.site.id)
        end)

      assert [_, _] = asked
    end

    test "activity: 14 days from one grouped read, today's runs and failures apart", ctx do
      workflow = live!(ctx)
      run!(ctx, workflow, %{state: "succeeded"})
      run!(ctx, workflow, %{state: "failed"})
      view = open(ctx.conn, workflow)

      days =
        view
        |> settled()
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=activity-day]")

      assert Enum.count(days) == 14
      assert has_element?(view, "[data-testid=activity-day][data-runs='2'][data-failed='1']")
      assert has_element?(view, "[data-testid=activity-today]", "2")
      assert has_element?(view, "[data-testid=activity-well]", "50%")

      assert view
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-testid=latest-run]")
             |> Enum.count() == 2
    end

    test "a step opens its drawer, its type a link to One step type", ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow)

      view |> element("[data-testid=lane-step-fetch]") |> render_click()
      assert has_element?(view, "[data-testid=step-drawer]")

      assert has_element?(
               view,
               ~s([data-testid=step-drawer-type][href="/admin/dashboard/automation/library/steps/http"])
             )

      assert has_element?(view, "[data-testid=step-drawer-builder]")
    end
  end

  describe "the Runs tab" do
    defp rows(view) do
      view
      |> settled()
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=run-row]")
      |> Enum.count()
    end

    test "Finished well counts every run that finished well, a person asked or not", ctx do
      workflow = live!(ctx)
      run!(ctx, workflow, %{state: "succeeded"})
      run!(ctx, workflow, %{state: "succeeded", asked: true})
      view = open(ctx.conn, workflow, "?tab=runs")
      assert rows(view) == 2

      assert has_element?(view, "[data-testid=runs-result-ok]", "2")
      assert has_element?(view, "[data-testid=runs-result-asked]", "1")
      view |> element("[data-testid=runs-result-asked]") |> render_click()
      assert rows(view) == 1
      view |> element("[data-testid=runs-result-ok]") |> render_click()
      assert rows(view) == 2
    end

    test "Waits for a person keeps the runs a person has a card of", ctx do
      workflow = live!(ctx)
      waits = run!(ctx, workflow, %{state: "waiting", current_step_id: "ask"})
      run!(ctx, workflow, %{state: "running"})

      Ash.Seed.seed!(MishkaAutomation.Wait, %{
        run_id: waits.id,
        site_id: ctx.site.id,
        step_id: "ask",
        kind: :decision,
        decision: %{"prompt" => "Go?"}
      })

      view = open(ctx.conn, workflow, "?tab=runs")
      assert rows(view) == 2
      assert has_element?(view, "[data-testid=runs-result-wait]", "1")
      view |> element("[data-testid=runs-result-wait]") |> render_click()
      assert rows(view) == 1
    end

    test "the Runs page's table kept to this workflow, a count on each result, one result chosen",
         ctx do
      workflow = live!(ctx)
      other = MishkaAutomation.publish_workflow!(draft!(ctx), ctx.opts)
      run!(ctx, workflow, %{state: "succeeded"})
      run!(ctx, workflow, %{state: "failed", current_step_id: "fetch"})
      run!(ctx, other, %{state: "succeeded"})
      view = open(ctx.conn, workflow, "?tab=runs")

      assert rows(view) == 2

      assert has_element?(
               view,
               "[data-testid=workflow-runs-foot]",
               words("Showing the latest 2.")
             )

      assert has_element?(
               view,
               "[data-testid=workflow-runs-sub]",
               words("wait for a person or are running come first, then the newest")
             )

      assert has_element?(view, "[data-testid=run-stands-at]", words("ran to the end"))
      refute has_element?(view, "[data-testid=run-workflow]")
      assert has_element?(view, "[data-testid=record-tabs-runs-count]", words("2"))
      assert has_element?(view, "[data-testid=runs-result-all]", words("2"))
      assert has_element?(view, "[data-testid=runs-result-fail]", words("1"))
      assert has_element?(view, "[data-testid=runs-result-ok]", words("1"))
      assert has_element?(view, "[data-testid=runs-result-sandbox]", words("0"))

      view |> element("[data-testid=runs-result-fail]") |> render_click()
      assert rows(view) == 1
      assert has_element?(view, "[data-testid=run-row]", words("Fetch"))

      assert has_element?(
               view,
               "[data-testid=workflow-runs-foot]",
               words("Showing the latest 1.")
             )

      view |> element("[data-testid=runs-result-sandbox]") |> render_click()
      assert rows(view) == 0
      refute has_element?(view, "[data-testid=workflow-runs-foot]", words("Showing"))

      assert has_element?(
               view,
               "[data-testid=workflow-runs-foot]",
               words("Older runs are kept for")
             )

      assert has_element?(
               view,
               ~s([data-testid=runs-all][href="/admin/dashboard/automation/runs?workflow=#{workflow.id}"])
             )
    end

    test "every sandbox run reads its outcome and a Sandbox tag, and the Sandbox choice keeps them all",
         ctx do
      workflow = live!(ctx)
      run!(ctx, workflow, %{state: "succeeded"})
      run!(ctx, workflow, %{state: "succeeded", sandbox: true})
      run!(ctx, workflow, %{state: "failed", sandbox: true, current_step_id: "fetch"})
      view = open(ctx.conn, workflow, "?tab=runs")

      assert rows(view) == 3
      assert has_element?(view, "[data-testid=runs-result-sandbox]", "2")
      assert has_element?(view, "[data-testid=runs-result-ok]", "1")
      assert has_element?(view, "[data-testid=runs-result-fail]", "0")

      tags = all_attr(view, "[data-testid=run-row] [data-testid=run-sandbox]", "title")
      assert [_, _] = tags
      states = all_attr(view, "[data-testid=run-row] [data-testid=run-state]", "data-testid")
      assert [_, _, _] = states
      refute render(view) =~ ~r/data-testid="run-state"[^>]*>\s*<span[^>]*><\/span>\s*Sandbox/

      view |> element("[data-testid=runs-result-sandbox]") |> render_click()
      assert rows(view) == 2
      assert has_element?(view, "[data-testid=run-row]", "Failed")
      assert has_element?(view, "[data-testid=run-row]", "Finished well")

      view |> element("[data-testid=runs-result-fail]") |> render_click()
      assert rows(view) == 0
    end

    test "a run that starts while the tab is open comes in at the top, and the page counts it",
         ctx do
      workflow = live!(ctx)
      run!(ctx, workflow, %{state: "succeeded"})
      site_conn = narrow_conn(ctx.site, ["admin:dashboard:automation:*"])

      view = open(site_conn, workflow, "?tab=runs")
      assert rows(view) == 1
      assert has_element?(view, "[data-testid=record-tabs-runs-count]", words("1"))

      started = start_run!(%{workflow_id: workflow.id}, ctx.opts)
      render_async(view)

      assert rows(view) == 2
      assert has_element?(view, "[data-testid=run-row]", words("##{started.number}"))

      assert has_element?(
               view,
               "[data-testid=workflow-runs-foot]",
               words("Showing the latest 2.")
             )

      assert has_element?(view, "[data-testid=record-tabs-runs-count]", words("2"))
    end

    test "a workflow that never ran has no row and no way to all its runs", ctx do
      view = open(ctx.conn, draft!(ctx), "?tab=runs")
      assert rows(view) == 0
      assert has_element?(view, "[data-testid=workflow-runs-sub]", "It has not run yet.")
      refute has_element?(view, "[data-testid=runs-all]")
    end
  end

  defp shown_versions(view) do
    for card <-
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("[data-testid=workflow-versions] section") do
      [id] = LazyHTML.attribute(card, "data-testid")
      tag = card |> LazyHTML.query("[data-testid=version-tag]") |> LazyHTML.text()
      {id, String.trim(tag)}
    end
  end

  describe "the Versions tab" do
    test "a change of its description or settings is a chip of its own" do
      before = %{"meta" => %{"description" => "Old"}, "limits" => %{}, "steps" => []}

      now = %{
        "meta" => %{"description" => "New"},
        "limits" => %{"max_run_seconds" => 60},
        "steps" => []
      }

      assert VersionChanges.diff(before, now) == [
               %{kind: :settings_changed, count: 1},
               %{kind: :about_changed, count: 1}
             ]

      assert VersionChanges.diff(before, before) == []
    end

    test "a draft that was never published is one Draft card with its steps added", ctx do
      view = open(ctx.conn, draft!(ctx), "?tab=versions")
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=version-draft]",
               "The first draft. It was never published."
             )

      assert has_element?(view, "[data-testid=version-draft]", "2 steps added")
    end

    test "a pipe's condition is no step: what was added is what the version has", ctx do
      condition = %{"value" => "input.go", "is" => "eq", "compared_with" => "yes"}

      draft =
        @draft
        |> Map.put("groups", [
          %{"key" => "main", "name" => "Main"},
          %{"key" => "later", "name" => "Later"}
        ])
        |> put_in(["steps", Access.at(1), "group"], "later")
        |> Map.put("pipes", [%{"from" => "main", "to" => "later", "condition" => condition}])

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> create_workflow!(ctx.opts)
        |> MishkaAutomation.publish_workflow!(ctx.opts)

      view = open(ctx.conn, workflow, "?tab=versions")
      render_async(view)

      chips = view |> element("[data-testid=version-1] [data-testid=version-changes]") |> render()
      assert unmarked(chips) =~ "2 steps added"
      assert unmarked(chips) =~ ~r/2 steps\s*</
    end

    test "cards newest first with what changed; six, then six more", ctx do
      workflow = live!(ctx)
      changed = put_in(@draft, ["steps", Access.at(0), "name"], "Fetch it")
      {:ok, workflow} = MishkaAutomation.save_draft(workflow, changed, ctx.opts)

      workflow =
        Enum.reduce(1..6, workflow, fn _n, w ->
          MishkaAutomation.publish_workflow!(w, ctx.opts)
        end)

      view = open(ctx.conn, workflow, "?tab=versions")
      render_async(view)

      assert has_element?(view, "[data-testid=record-tabs-versions-count]", words("7"))

      assert has_element?(
               view,
               "[data-testid=version-7] [data-testid=version-tag]",
               words("Live")
             )

      assert has_element?(view, "[data-testid=version-2]", words("1 step changed"))

      # A version nothing asked an example for says nothing of its evals.
      refute has_element?(view, "[data-testid=version-2] [data-testid=version-evals]")

      assert has_element?(
               view,
               "[data-testid=versions-foot]",
               words("Showing the newest 6 of 7 versions.")
             )

      ref = watch_telemetry([Repo.config()[:telemetry_prefix] ++ [:query]])
      view |> element("[data-testid=versions-older] button") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=version-1]", words("2 steps added"))
      assert length(shown_versions(view)) == 7
      refute has_element?(view, "[data-testid=versions-older]")

      # Only the seventh was read, not the six shown with it.
      versions = "mishka_automation_versions"
      assert_received {_query, ^ref, _took, %{source: ^versions, result: {:ok, %{num_rows: 1}}}}
      refute_received {_query, ^ref, _took, %{source: ^versions, result: {:ok, %{num_rows: 7}}}}
    end

    test "a version published or restored elsewhere comes in at the top, live, while the tab is open",
         ctx do
      workflow = live!(ctx)
      view = ctx.conn |> open(workflow, "?tab=versions") |> settled()
      assert shown_versions(view) == [{"version-1", "Live"}]

      MishkaAutomation.publish_workflow!(workflow, ctx.opts)
      settled(view)
      assert shown_versions(view) == [{"version-2", "Live"}, {"version-1", "Older"}]

      assert has_element?(
               view,
               "[data-testid=versions-foot]",
               words("the newest 2 of 2 versions")
             )

      assert has_element?(view, "[data-testid=version-1-back]")
      refute has_element?(view, "[data-testid=version-2-back]")
    end

    test "a master on All sites reads the same cards: what changed, who and when", ctx do
      workflow = live!(ctx)
      MishkaAutomation.publish_workflow!(workflow, ctx.opts)
      master = create_user_with_permissions!(["*"], site_id: nil)

      [card, theirs] =
        for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
          view = conn |> open(workflow, "?tab=versions") |> settled()
          assert shown_versions(view) == [{"version-2", "Live"}, {"version-1", "Older"}]
          assert has_element?(view, "[data-testid=version-1-back]")
          view |> element("[data-testid=version-1]") |> render() |> unmarked()
        end

      assert card =~ "2 steps added"
      assert card =~ MishkaAutomation.People.display(ctx.admin)
      assert theirs == card
    end

    test "who may not publish it reads the cards and gets no Roll back; of an archived one it rests",
         ctx do
      workflow = live!(ctx)
      workflow = MishkaAutomation.publish_workflow!(workflow, ctx.opts)
      view = ctx.conn |> open(workflow, "?tab=versions") |> settled()
      assert has_element?(view, "[data-testid=version-1-back]:not([disabled])")

      MishkaAutomation.archive_workflow!(workflow, %{reason: "Old"}, ctx.opts)
      settled(view)
      assert has_element?(view, "[data-testid=version-1-back][disabled]")

      areas = ["admin:dashboard:automation:workflow"]
      reader = create_user_with_permissions!(areas, site_id: ctx.site.id)
      member = %{project_id: ctx.project.id, user_id: reader.id, role: :viewer}
      MishkaAutomation.add_member!(member, ctx.opts)

      view =
        build_conn_for_host()
        |> log_in(reader)
        |> open(workflow, "?tab=versions")
        |> settled()

      assert [_, _] = shown_versions(view)
      refute has_element?(view, "[data-testid=version-1-back]")
    end

    test "a version of before an update of Automation says only what a person changed", ctx do
      workflow = live!(ctx)
      :ok = StaleVersion.older!(workflow)
      changed = put_in(@draft, ["steps", Access.at(0), "name"], "Fetch it")

      workflow =
        workflow
        |> MishkaAutomation.save_draft!(changed, ctx.opts)
        |> MishkaAutomation.publish_workflow!(ctx.opts)

      [second, first] =
        MishkaAutomation.Version
        |> Ash.Query.for_read(:for_workflow, %{workflow_id: workflow.id})
        |> Ash.Query.sort(number: :desc)
        |> Ash.Query.load(:changes)
        |> Ash.read!(ctx.opts)

      only = [%{kind: :steps_changed, count: 1}]
      assert second.changes == only
      workflow = Ash.load!(workflow, :live_version, ctx.opts)

      assert %{against_live: [%{kind: :steps_changed, name: name, fields: [field]}]} =
               Page.version(workflow, first.id, ctx.admin)

      assert %{before: "Fetch it", now: ^name, hidden?: false} = field

      compared =
        MishkaAutomation.Builder.CompareVersions
        |> Ash.Changeset.for_create(
          :compare,
          %{workflow_id: workflow.id, older: first.id, newer: second.id},
          ctx.opts
        )
        |> Ash.create!()

      assert [%{kind: :steps_changed, name: "Fetch it", fields: [field]}] = compared.changes
      assert %{label: "Name", before: "Fetch", now: "Fetch it"} = field
    end

    test "Compare with live opens the drawer; Roll back asks why and makes a new version", ctx do
      workflow = live!(ctx)
      workflow = MishkaAutomation.publish_workflow!(workflow, ctx.opts)
      view = open(ctx.conn, workflow, "?tab=versions")
      render_async(view)

      view |> element("[data-testid=version-1-open]") |> render_click()
      assert has_element?(view, "[data-testid=version-drawer]")

      view |> element("[data-testid=version-2-open]") |> render_click()

      assert has_element?(
               view,
               "[data-testid=version-drawer-live]",
               words("This is the live version.")
             )

      view |> element("[data-testid=version-1-back]") |> render_click()
      assert unmarked(render(view)) =~ "Roll back to v1?"
      render_submit(view, "question_confirm", %{"reason" => "The new one was worse"})

      assert unmarked(render(view)) =~ "Rolled back: v1 is live again as v3."
      assert has_element?(view, "[data-testid=workflow-version-chip]", words("v3 live"))
    end

    test "Roll back of a version that is gone says so in a sentence, not the atom", ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow, "?tab=versions")
      render_async(view)

      render_hook(view, "roll_back", %{"id" => Ecto.UUID.generate()})

      toast = view |> element("[data-role=gervaz-toast][data-tone=error]") |> render()
      assert toast =~ "no longer here"
      refute toast =~ "not_found"
      refute toast =~ "An error occurred"
    end
  end

  describe "the Settings tab" do
    defp settings(conn, workflow) do
      view = open(conn, workflow, "?tab=settings")
      render_async(view)
      view
    end

    defp save_settings(view, values),
      do: view |> form("[id^=workflow-settings] form", %{"form" => values}) |> render_submit()

    # Picks a record in one of the form's search comboboxes, as a click on its option does.
    defp pick(view, field, id, label) do
      view
      |> element("[id^=search-select-workflow-settings][id$=-#{field}]")
      |> render_hook("relation_select", %{"filter" => field, "id" => id, "label" => label})

      view
    end

    defp search(view, field, text) do
      view
      |> element("[id^=search-select-workflow-settings][id$=-#{field}]")
      |> render_hook("relation_search", %{"filter" => field, "value" => text})

      view
    end

    defp offers?(view, field, text),
      do: has_element?(view, "[id^=workflow-settings][id$=-field-#{field}]", text)

    test "saves in place, says when nothing changed, and Discard with nothing to drop", ctx do
      workflow = live!(ctx)
      view = settings(ctx.conn, workflow)

      save_settings(view, %{"keep_days" => "365", "max_run_seconds" => "600"})
      assert unmarked(render(view)) =~ "The settings of &quot;Weekly digest&quot; are saved."
      saved = MishkaAutomation.get_workflow!(workflow.id, ctx.opts)
      assert {saved.keep_days, saved.max_run_seconds} == {365, 600}

      view = settings(ctx.conn, saved)
      save_settings(view, %{})
      assert unmarked(render(view)) =~ "Nothing changed."

      view |> element("[data-testid=settings-discard]") |> render_click()
      assert unmarked(render(view)) =~ "There is nothing to discard."
    end

    defp beside(ctx, permissions \\ ["admin:dashboard:automation:*"]) do
      other = create_user_with_permissions!(permissions, site_id: ctx.site.id)
      {other, log_in(build_conn_for_host(), other)}
    end

    defp type_settings(view, values),
      do: view |> form("[id^=workflow-settings] form", %{"form" => values}) |> render_change()

    defp field_text(view, field),
      do:
        view |> element("[id^=workflow-settings][id$=-field-#{field}]") |> render() |> unmarked()

    test "a save elsewhere is told at once to who has unsaved words, and both keep what is theirs",
         ctx do
      workflow = live!(ctx)
      {other, conn} = beside(ctx)
      [view, tab, hers] = for conn <- [ctx.conn, ctx.conn, conn], do: settings(conn, workflow)

      type_settings(view, %{"name" => "Monthly digest"})
      refute has_element?(view, "[data-testid=settings-saved-by]")

      save_settings(hers, %{"description" => "Sums the month up", "keep_days" => "365"})

      said = view |> element("[data-testid=settings-saved-by]") |> render() |> unmarked()

      assert said =~
               MishkaAutomation.People.display(other) <> " saved this while you had it open."

      assert said =~ "What you typed is kept, and what you did not touch takes their values"
      # Who typed nothing follows it, with nothing to be told; and so does who saved it.
      for quiet <- [tab, hers], do: refute(has_element?(quiet, "[data-testid=settings-saved-by]"))

      save_settings(view, %{"name" => "Monthly digest"})
      assert unmarked(render(view)) =~ "The settings of &quot;Monthly digest&quot; are saved."
      refute has_element?(view, "[data-testid=settings-saved-by]")

      saved = MishkaAutomation.get_workflow!(workflow.id, ctx.opts)
      assert {unmarked(saved.name), saved.keep_days} == {"Monthly digest", 365}
      assert saved.draft["meta"]["description"] == "Sums the month up"
    end

    test "what both changed is asked: the other's words stand under it, and a second save keeps mine",
         ctx do
      workflow = live!(ctx)
      {_other, conn} = beside(ctx)
      [view, hers] = for conn <- [ctx.conn, conn], do: settings(conn, workflow)

      sentence = fn ->
        MishkaAutomation.get_workflow!(workflow.id, ctx.opts).draft["meta"]["description"]
      end

      type_settings(view, %{"description" => "Mine"})
      save_settings(hers, %{"description" => "Hers", "keep_days" => "365"})
      save_settings(view, %{"description" => "Mine"})

      assert sentence.() == "Hers"
      assert field_text(view, "description") =~ "Somebody changed this to “Hers” meanwhile."
      assert unmarked(render(view)) =~ "What you typed is kept and nothing is saved yet."
      assert has_element?(view, "[id^=workflow-settings] [name='form[description]'][value=Mine]")
      # What only she changed is taken in.
      assert has_element?(view, "[id^=workflow-settings] option[value='365'][selected]")

      save_settings(view, %{"description" => "Mine"})
      assert sentence.() == "Mine"
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).keep_days == 365
    end

    test "another tab of my own is told as mine", ctx do
      workflow = live!(ctx)
      [view, tab] = for _tab <- 1..2, do: settings(ctx.conn, workflow)
      type_settings(view, %{"name" => "Monthly digest"})
      save_settings(tab, %{"keep_days" => "365"})
      said = view |> element("[data-testid=settings-saved-by]") |> render()
      assert unmarked(said) =~ "You saved this in another tab"

      view |> element("[data-testid=settings-discard]") |> render_click()
      refute has_element?(view, "[data-testid=settings-saved-by]")
    end

    test "its name and its sentence hold at once, so nothing waits for a publish", ctx do
      workflow = live!(ctx)
      view = settings(ctx.conn, workflow)
      save_settings(view, %{"name" => "Monthly digest", "description" => "Sums the month up"})

      refute unmarked(render(view)) =~ "Changes not published"
      refute unmarked(render(view)) =~ "Publish v2"
      refute MishkaAutomation.get_workflow!(workflow.id, ctx.opts).unpublished

      # The way it runs holds from the next publish, so its tries do ask for one.
      save_settings(view, %{"step_retries" => "5"})
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).unpublished
    end

    test "a rename's toast names the workflow by its new name", ctx do
      workflow = live!(ctx)
      view = settings(ctx.conn, workflow)

      save_settings(view, %{"name" => "Monthly digest"})

      html = render(view)
      assert unmarked(html) =~ "The settings of &quot;Monthly digest&quot; are saved."
      refute unmarked(html) =~ "The settings of &quot;Weekly digest&quot;"

      assert unmarked(MishkaAutomation.get_workflow!(workflow.id, ctx.opts).name) ==
               "Monthly digest"
    end

    test "a workflow of a site's admin with no role in its project saves for whoever opens it",
         ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      workflow = ctx |> live!() |> Ash.Seed.update!(%{owner_id: owner.id})
      picking = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(picking, ctx.site.id)

      for {person, days} <- [{picking, 30}, {ctx.admin, 365}, {owner, 90}] do
        view = build_conn_for_host() |> log_in(person) |> settings(workflow)
        save_settings(view, %{"keep_days" => to_string(days)})
        assert unmarked(render(view)) =~ "The settings of &quot;Weekly digest&quot; are saved."
        saved = MishkaAutomation.get_workflow!(workflow.id, ctx.opts)
        assert {saved.keep_days, saved.owner_id} == {days, owner.id}
      end
    end

    test "the owner may be given to who holds all of Automation, and by a master to anyone of the site",
         ctx do
      workflow = live!(ctx)
      holds_all = create_user_with_permissions!(["admin:*"], site_id: ctx.site.id)
      outsider = create_user_with_permissions!([], site_id: ctx.site.id)
      elsewhere = create_user_with_permissions!(["admin:*"], site_id: create_site!().id)

      picking =
        ["*"]
        |> create_user_with_permissions!()
        |> MishkaCmsCore.Accounts.AdminSite.acting(ctx.site.id)

      given = fn owner, actor ->
        workflow
        |> Ash.Changeset.for_update(:update_settings, %{owner_id: owner.id},
          actor: actor,
          tenant: ctx.site.id
        )
        |> Ash.update()
      end

      assert {:ok, %{owner_id: id}} = given.(holds_all, ctx.admin)
      assert id == holds_all.id

      for {owner, actor} <- [{outsider, ctx.admin}, {elsewhere, ctx.admin}, {elsewhere, picking}] do
        assert {:error, refused} = given.(owner, actor)
        assert Exception.message(refused) =~ "The owner must hold a role in the project."
      end

      assert {:ok, %{owner_id: id}} = given.(outsider, picking)
      assert id == outsider.id
    end

    test "a workflow told in a chat keeps that choice shown, so its other settings still save",
         ctx do
      workflow = ctx |> live!() |> Ash.Seed.update!(%{tell_owner: :chat})
      view = settings(ctx.conn, workflow)

      assert has_element?(
               view,
               "[id^=workflow-settings] select[name='form[tell_owner]'] option[value=chat][selected]"
             )

      save_settings(view, %{"keep_days" => "30"})
      assert unmarked(render(view)) =~ "The settings of &quot;Weekly digest&quot; are saved."
      saved = MishkaAutomation.get_workflow!(workflow.id, ctx.opts)
      assert {saved.keep_days, saved.tell_owner} == {30, :chat}
    end

    @answered "[id^=workflow-settings][id$=-field-answered_by]"
    @chips @answered <> " [data-role=gervaz-multi-selected]"

    @opens "admin:dashboard:automation:decision"

    defp person!(ctx, email, site \\ nil, holds \\ [@opens]),
      do: create_user_with_permissions!(holds, site_id: (site || ctx.site).id, email: email)

    # A press on a person of the picker's list, which puts them in or takes them out.
    defp toggle(view, id, label) do
      view
      |> element("[id^=multi-select-workflow-settings][id$=-answered_by]")
      |> render_hook("relation_toggle", %{
        "filter" => "answered_by",
        "id" => id,
        "label" => label
      })

      view
    end

    defp answering!(ctx, people) do
      workflow = live!(ctx)

      {:ok, workflow} =
        MishkaAutomation.Scope.update(
          workflow,
          :update_settings,
          %{answered_by: Enum.map(people, & &1.id)},
          ctx.admin
        )

      MishkaAutomation.publish_workflow!(workflow, ctx.opts)
    end

    defp answerers(ctx, workflow) do
      MishkaAutomation.get_workflow!(workflow.id, ctx.opts).draft
      |> MishkaAutomation.Workflow.Answerers.people()
    end

    test "who answers its cards shows today's people, changes, and says it holds from the next publish",
         ctx do
      [ann, bob, cleo] =
        for name <- ~w(ann.one bob.two cleo.three), do: person!(ctx, name <> "@site.test")

      stranger = person!(ctx, "sam.far@site.test", create_site!())
      workflow = answering!(ctx, [ann])
      master = create_user_with_permissions!(["*"], site_id: nil)
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      for {person, now, next} <- [{ctx.admin, ann, bob}, {master, bob, cleo}] do
        view = build_conn_for_host() |> log_in(person) |> settings(workflow)

        assert has_element?(view, @chips, MishkaAutomation.People.display(now.email))
        said = field_text(view, "answered_by")
        assert said =~ "Steps that name nobody ask these people."
        assert said =~ "A change here counts from the next publish."

        view
        |> element("[id^=multi-select-workflow-settings][id$=-answered_by]")
        |> render_hook("relation_search", %{"filter" => "answered_by", "value" => "site.test"})

        assert has_element?(
                 view,
                 @answered <> " [role=option]",
                 MishkaAutomation.People.display(next.email)
               )

        refute has_element?(
                 view,
                 @answered <> " [role=option]",
                 MishkaAutomation.People.display(stranger.email)
               )

        view |> toggle(next.id, "Next") |> toggle(now.id, "Now") |> save_settings(%{})

        assert unmarked(render(view)) =~
                 "The settings of &quot;Weekly digest&quot; are saved. Who answers its cards changes with the next publish."

        assert unmarked(render(view)) =~ "Changes not published"
        assert answerers(ctx, workflow) == [next.id]
        assert has_element?(view, @chips, MishkaAutomation.People.display(next.email))
        refute has_element?(view, @chips, MishkaAutomation.People.display(now.email))
      end
    end

    test "who answers its cards offers only who can open Decisions, and says so when nobody matches",
         ctx do
      can = for {name, held} <- [ann: @opens, bob: "admin:dashboard:*"], do: {name, [held]}

      cannot = [
        carl: [],
        dora: ["admin:dashboard:blog:post"],
        emil: ["admin:api:automation:decision"],
        fred: ["admin:dashboard:automation:run"]
      ]

      for {name, held} <- can ++ cannot, do: person!(ctx, "#{name}.one@site.test", nil, held)
      master = create_user_with_permissions!(["*"], site_id: nil, email: "gus.one@site.test")
      create_user_with_permissions!([], site_id: nil, email: "hank.one@site.test")
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
      workflow = live!(ctx)

      for {person, found} <- [{ctx.admin, ~w(ann bob)}, {master, ~w(ann bob gus)}] do
        view = build_conn_for_host() |> log_in(person) |> settings(workflow)

        search = fn text ->
          view
          |> element("[id^=multi-select-workflow-settings][id$=-answered_by]")
          |> render_hook("relation_search", %{"filter" => "answered_by", "value" => text})
        end

        search.("one@site.test")

        assert Enum.filter(
                 ~w(ann bob carl dora emil fred gus hank),
                 &has_element?(
                   view,
                   @answered <> " [role=option]",
                   String.capitalize(&1) <> " One"
                 )
               ) == found

        search.("carl")

        assert field_text(view, "answered_by") =~
                 "Nobody who can open Decisions matches. Give a person access on People first."
      end
    end

    test "somebody who can no longer open Decisions stays named, is told as such, and is counted",
         ctx do
      [ann, bob, cleo] =
        for name <- ~w(ann.one bob.two cleo.three), do: person!(ctx, name <> "@site.test")

      workflow = answering!(ctx, [ann, bob])
      view = settings(ctx.conn, workflow)
      refute field_text(view, "answered_by") =~ "cannot open Decisions now"

      ann
      |> Ash.Changeset.for_update(:assign_permissions, %{permission_ids: []},
        authorize?: false,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      view = build_conn_for_host() |> log_in(ctx.admin) |> settings(workflow)
      chips = view |> element(@chips) |> render() |> unmarked()
      assert [chip] = Regex.scan(~r/>\s*([^<>]*), cannot open Decisions now/, chips)
      assert List.last(chip) =~ "Ann One"

      assert field_text(view, "answered_by") =~
               "1 of them cannot open Decisions now, so their cards wait for the others or a full admin."

      view |> toggle(cleo.id, "Cleo") |> save_settings(%{})
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([ann.id, bob.id, cleo.id])

      render_async(view)
      view |> toggle(ann.id, "Ann") |> save_settings(%{})
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([bob.id, cleo.id])
      render_async(view)
      refute field_text(view, "answered_by") =~ "cannot open Decisions now"

      view |> toggle(ann.id, "Ann") |> save_settings(%{})
      assert field_text(view, "answered_by") =~ "Pick people who can open Decisions."
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([bob.id, cleo.id])
    end

    test "the Version fact tells when the live version was published, whatever wrote the row since",
         ctx do
      workflow = live!(ctx)
      hours_ago = DateTime.add(DateTime.utc_now(), -3, :hour)

      workflow
      |> Ash.load!([:live_version], ctx.opts)
      |> Map.fetch!(:live_version)
      |> Ash.Seed.update!(%{published_at: hours_ago})

      fact = "[data-testid=fact-version]"

      {:ok, workflow} =
        MishkaAutomation.Scope.update(workflow, :update_settings, %{keep_days: 90}, ctx.admin)

      view = open(ctx.conn, workflow)
      assert has_element?(view, fact, words("v1 · published 3 hr. ago"))
      refute has_element?(view, fact, words("draft has changes"))

      {:ok, workflow} =
        MishkaAutomation.Scope.update(
          workflow,
          :update_settings,
          %{answered_by: [ctx.admin.id]},
          ctx.admin
        )

      view = open(ctx.conn, workflow)
      assert has_element?(view, fact, words("v1 · published 3 hr. ago · draft has changes"))
    end

    test "a save says in the activity log who changed which settings, and none when nothing changed",
         ctx do
      workflow = draft!(ctx)

      lines = fn more ->
        %{site_id: ctx.site.id, limit: 20, resource: to_string(MishkaAutomation.Workflow)}
        |> Map.merge(more)
        |> MishkaCmsCore.Activity.Query.page()
      end

      view = build_conn_for_host() |> log_in(ctx.admin) |> settings(workflow)
      save_settings(view, %{})
      assert lines.(%{}) == []

      save_settings(view, %{"description" => "Every Monday.", "keep_days" => "30"})
      assert [line] = lines.(%{})
      assert {line.action, line.severity} == {:workflow_settings_changed, :info}
      assert line.user_id == ctx.admin.id

      assert unmarked(line.message) ==
               "Weekly digest: its settings were changed: What it does, Keep run records for."

      assert line.link == MishkaAutomationWeb.Routes.workflow_path(workflow.id, "settings")
      assert [_line] = lines.(%{severity: "info"})
      assert lines.(%{severity: "warn"}) == []
    end

    test "a save keeps the draft the builder saved after the page was read", ctx do
      read = draft!(ctx)
      newer = put_in(read.draft, ["steps", Access.at(0), "name"], "Renamed step")
      {:ok, _newer} = MishkaAutomation.Scope.update(read, :save_draft, %{draft: newer}, ctx.admin)

      {:ok, saved} =
        MishkaAutomation.Scope.update(
          read,
          :update_settings,
          %{name: "Monday digest", description: "Sends it."},
          ctx.admin
        )

      assert %{"steps" => [%{"name" => "Renamed step"}, _ask], "meta" => meta} = saved.draft
      assert %{"name" => "Monday digest", "description" => "Sends it."} = meta
      assert saved.name == "Monday digest"
    end

    test "who answers its cards can be emptied, and a draft says nothing of a publish", ctx do
      ann = person!(ctx, "ann.one@site.test")

      {:ok, workflow} =
        ctx
        |> draft!()
        |> MishkaAutomation.Scope.update(:update_settings, %{answered_by: [ann.id]}, ctx.admin)

      view = settings(ctx.conn, workflow)
      refute field_text(view, "answered_by") =~ "next publish"

      view |> toggle(ann.id, "Ann") |> save_settings(%{})
      assert unmarked(render(view)) =~ "The settings of &quot;Weekly digest&quot; are saved."
      refute unmarked(render(view)) =~ "Who answers its cards changes"
      assert answerers(ctx, workflow) == []

      save_settings(view, %{})
      assert unmarked(render(view)) =~ "Nothing changed."
    end

    test "somebody who left is shown as such, holds no other save up, and can be taken out",
         ctx do
      [ann, bob] = for email <- ~w(ann.one@site.test bob.two@site.test), do: person!(ctx, email)
      workflow = answering!(ctx, [ann, bob])
      other = create_site!()

      Ash.destroy!(ann, authorize?: false, tenant: ctx.site.id)

      MishkaAutomation.Repo.query!("UPDATE users SET site_id = $1 WHERE id = $2", [
        Ecto.UUID.dump!(other.id),
        Ecto.UUID.dump!(bob.id)
      ])

      view = build_conn_for_host() |> log_in(ctx.admin) |> settings(workflow)
      assert has_element?(view, @chips, "No longer here")
      assert has_element?(view, @chips, words("no longer of this site"))

      # Only a master reads who a person of another site is.
      for told <- ["bob.two", "Bob Two"], do: refute(has_element?(view, @chips, told))
      master = settings(ctx.conn, workflow)
      assert has_element?(master, @chips, "Bob Two")
      assert has_element?(master, @chips, words("no longer of this site"))

      save_settings(view, %{"keep_days" => "365"})
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([ann.id, bob.id])
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).keep_days == 365

      render_async(view)
      view |> toggle(ann.id, "Ann") |> toggle(bob.id, "Bob") |> save_settings(%{})
      assert answerers(ctx, workflow) == []
    end

    test "who answers its cards is read only in an archived workflow and for a lower role", ctx do
      ann = person!(ctx, "ann.one@site.test")
      workflow = answering!(ctx, [ann])

      member =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: member.id, role: :editor},
        ctx.opts
      )

      shut = "fieldset[disabled] " <> @chips
      view = build_conn_for_host() |> log_in(member) |> settings(workflow)
      assert has_element?(view, shut, "Ann One")
      refute has_element?(view, "[data-testid=settings-save]")

      refute has_element?(settings(ctx.conn, workflow), shut)
      archived = MishkaAutomation.archive_workflow!(workflow, ctx.opts)
      view = settings(ctx.conn, archived)
      assert has_element?(view, shut, "Ann One")
      assert has_element?(view, "[data-testid=settings-save][disabled]")
    end

    test "two tabs that change who answers its cards ask, and one that did not takes theirs",
         ctx do
      [ann, bob, cleo] =
        for name <- ~w(ann.one bob.two cleo.three), do: person!(ctx, name <> "@site.test")

      workflow = answering!(ctx, [ann])
      [view, tab, other] = for _tab <- 1..3, do: settings(ctx.conn, workflow)

      type_settings(tab, %{"name" => "Monthly digest"})
      toggle(view, bob.id, "Bob")
      other |> toggle(cleo.id, "Cleo") |> save_settings(%{})

      save_settings(tab, %{"name" => "Monthly digest"})
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([ann.id, cleo.id])

      save_settings(view, %{})
      assert field_text(view, "answered_by") =~ "Somebody changed this meanwhile."
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([ann.id, cleo.id])

      save_settings(view, %{})
      assert Enum.sort(answerers(ctx, workflow)) == Enum.sort([ann.id, bob.id])
    end

    test "How it runs offers memory only where a master turned it on, says what it gives up, and saves",
         ctx do
      field = "[id^=workflow-settings][id$=-field-run_mode]"
      view = settings(ctx.conn, live!(ctx))

      assert has_element?(view, field <> " option[value='durable']")
      refute has_element?(view, field <> " option[value='memory']")
      assert has_element?(view, field, "lost if the server stops")

      {:ok, _on} =
        MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])

      workflow = live!(ctx)
      view = settings(ctx.conn, workflow)
      assert has_element?(view, field <> " option[value='memory']")

      save_settings(view, %{"run_mode" => "memory"})

      assert %{run_mode: :memory, live_mode: :durable} =
               MishkaAutomation.get_workflow!(workflow.id, ctx.opts)

      refute has_element?(view, field <> " option[value='']")

      {:ok, _off} = MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [])
      view = settings(ctx.conn, workflow)
      assert has_element?(view, field <> " option[value='memory']", "it runs durable until")
    end

    test "the parallel-runs help says every run over the limit waits its turn", ctx do
      view = settings(ctx.conn, live!(ctx))
      field = "[id^=workflow-settings][id$=-field-max_parallel_runs]"

      assert has_element?(view, field, "from a trigger or started by hand, wait their turn")
      refute has_element?(view, field, "starts at once")
    end

    test "a card waits for the site default first, named with the site's own hours, saved empty",
         ctx do
      MishkaCmsCore.Settings.put(MishkaAutomation.Decisions.Settings.keys().ends_after, 4,
        site_id: ctx.site.id
      )

      MishkaCmsCore.Settings.put(MishkaAutomation.Decisions.Settings.keys().remind_after, 120,
        site_id: ctx.site.id
      )

      workflow =
        MishkaAutomation.update_workflow_settings!(live!(ctx), %{card_wait_hours: 72}, ctx.opts)

      view = settings(ctx.conn, workflow)
      wait = "[id^=workflow-settings][id$=-field-card_wait_hours]"

      assert has_element?(view, wait <> " option[value='']", words("The site default, 4 hours"))
      assert has_element?(view, wait <> " option[value='72'][selected]")

      for field <- ~w(card_wait_hours remind_after_minutes refused_before_skip max_run_seconds) do
        refute has_element?(
                 view,
                 "[id^=workflow-settings][id$=-field-#{field}] option",
                 words("Select...")
               )
      end

      assert has_element?(
               view,
               "[id^=workflow-settings][id$=-field-remind_after_minutes] option[value='']",
               words("The site default, 2 hours")
             )

      save_settings(view, %{"card_wait_hours" => ""})
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).card_wait_hours == nil
    end

    test "its cards are kept out of people's own chats with one switch", ctx do
      workflow = live!(ctx)
      save = fn values -> ctx.conn |> settings(workflow) |> save_settings(values) end
      kept = fn -> MishkaAutomation.get_workflow!(workflow.id, ctx.opts).cards_in_chat end

      save.(%{"card_wait_hours" => "24"})
      assert kept.()
      save.(%{"cards_in_chat" => "false"})
      refute kept.()
      save.(%{"card_wait_hours" => "72"})
      refute kept.()
    end

    test "a site default saved elsewhere shows in its choices without a reload", ctx do
      ends_after = MishkaAutomation.Decisions.Settings.keys().ends_after
      MishkaCmsCore.Settings.put(ends_after, 4, site_id: ctx.site.id)
      view = settings(ctx.conn, live!(ctx))
      wait = "[id^=workflow-settings][id$=-field-card_wait_hours] option[value='']"
      assert has_element?(view, wait, words("The site default, 4 hours"))

      MishkaCmsCore.Settings.put(ends_after, 6, site_id: ctx.site.id)
      settled(view)

      assert has_element?(view, wait, words("The site default, 6 hours"))
    end

    test "its project renamed shows in its head without a reload", ctx do
      view = open(ctx.conn, live!(ctx))
      render_async(view)
      ref = watch_telemetry([LivePage.settled_event()])

      MishkaAutomation.update_project!(ctx.project, %{name: "Newsroom"}, ctx.opts)

      assert_receive {_event, ^ref, _measurements, _metadata}
      assert render(view) =~ "Newsroom"
    end

    test "the run limit says when the site's shorter limit ends runs first, and only then", ctx do
      MishkaCmsCore.Settings.put(
        MishkaAutomation.Settings.Defaults.setting_keys().max_seconds,
        3600,
        site_id: ctx.site.id
      )

      field = "[id^=workflow-settings][id$=-field-max_run_seconds]"
      note = "Your site stops runs after 1 hour, so runs end then."
      with_own = fn own -> ctx |> live!() |> Ash.Seed.update!(%{max_run_seconds: own}) end

      for {own, shown?} <- [{86_400, true}, {0, true}, {600, false}, {nil, false}] do
        view = settings(ctx.conn, with_own.(own))
        assert has_element?(view, field, words(note)) == shown?, "own limit #{inspect(own)}"
      end

      view = settings(ctx.conn, with_own.(600))

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"max_run_seconds" => "0"}})
      |> render_change()

      assert has_element?(view, field, words(note))

      MishkaCmsCore.Settings.put(
        MishkaAutomation.Settings.Defaults.setting_keys().max_seconds,
        0,
        site_id: ctx.site.id
      )

      refute has_element?(settings(ctx.conn, with_own.(0)), field, words("Your site stops runs"))
    end

    test "a card wait says when the run's time ends it first, as the site counts waiting", ctx do
      keys = MishkaAutomation.Settings.Defaults.setting_keys()
      MishkaCmsCore.Settings.put(keys.max_seconds, 3600, site_id: ctx.site.id)
      field = "[id^=workflow-settings][id$=-field-card_wait_hours]"

      note =
        "Your site counts time waiting for a person, so a card ends when its run's 1 hour runs out."

      workflow =
        MishkaAutomation.update_workflow_settings!(live!(ctx), %{card_wait_hours: 24}, ctx.opts)

      refute has_element?(settings(ctx.conn, workflow), field, words(note))

      MishkaCmsCore.Settings.put(keys.count_waiting, true, site_id: ctx.site.id)
      assert has_element?(settings(ctx.conn, workflow), field, words(note))

      hour = MishkaAutomation.update_workflow_settings!(workflow, %{card_wait_hours: 1}, ctx.opts)
      refute has_element?(settings(ctx.conn, hour), field, words(note))
    end

    test "a tab change while the settings hold changes asks first", ctx do
      workflow = live!(ctx)
      view = settings(ctx.conn, workflow)
      path = MishkaAutomationWeb.Routes.workflow_path(workflow.id)

      assert has_element?(view, "a[data-testid=record-tabs-overview]")

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
      |> render_change()

      render(view)
      overview = element(view, "button[data-testid=record-tabs-overview]")
      render_click(overview)
      assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")

      render_click(view, "question_cancel", %{})
      assert has_element?(view, "[data-testid=workflow-settings]")

      render_click(overview)
      render_submit(view, "question_confirm", %{})
      assert_patch(view, path <> "?tab=overview")
      refute has_element?(view, "[data-testid=workflow-settings]")
    end

    test "a link off the page asks first while the settings hold changes, and goes at once after",
         ctx do
      workflow = live!(ctx)
      runs = MishkaAutomationWeb.Routes.runs_path()
      view = settings(ctx.conn, workflow)
      armed = "#admin-leave-guard[data-armed=true]"
      refute has_element?(view, armed)

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
      |> render_change()

      assert has_element?(view, "[data-testid=settings-dirty]")
      assert has_element?(view, armed)
      Leaving.leave(view, runs)
      assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
      refute has_element?(view, armed)
      render_click(view, "question_cancel", %{})
      assert has_element?(view, armed)

      for outside <- ["https://evil.test/", "//evil.test", "/\\evil.test"] do
        Leaving.leave(view, outside)
        refute has_element?(view, "[data-role=gervaz-question]")
      end

      save_settings(view, %{"keep_days" => "365"})
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).keep_days == 365
      _heard = render(view)
      refute has_element?(view, armed)

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "30"}})
      |> render_change()

      assert has_element?(view, armed)
      Leaving.leave(view, runs)
      render_submit(view, "question_confirm", %{})
      assert_redirect(view, runs)
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).keep_days == 365

      view = settings(ctx.conn, workflow)
      Leaving.leave(view, runs)
      assert_redirect(view, runs)
    end

    test "Back asks first while the settings hold changes, then takes the browser's own step",
         ctx do
      workflow = live!(ctx)
      path = MishkaAutomationWeb.Routes.workflow_path(workflow.id)
      view = settings(ctx.conn, workflow)
      guard = "#admin-leave-guard[data-forms=true]"

      Leaving.leave(view, path, step: true, patch: true)
      assert_push_event(view, "pb:leave-step", %{})
      refute Leaving.asks?(view)

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
      |> render_change()

      # The same tab at another address keeps the form, and a page load of it does not.
      Leaving.leave(view, path <> "?tab=settings&range=week", step: true, patch: true)
      assert_push_event(view, "pb:leave-step", %{})
      refute Leaving.asks?(view)

      Leaving.leave(view, path <> "?tab=settings", step: true, patch: false)
      assert Leaving.asks?(view)
      assert has_element?(view, guard <> "[data-asking=true][data-armed=false]")
      render_click(view, "question_cancel", %{})
      assert has_element?(view, guard <> "[data-asking=false][data-armed=true]")
      refute_push_event(view, "pb:leave-step", %{}, 0)

      Leaving.leave(view, path <> "?tab=overview", step: true, patch: true)
      assert Leaving.asks?(view)
      render_submit(view, "question_confirm", %{})
      assert_push_event(view, "pb:leave-step", %{})
      assert has_element?(view, "[data-testid=workflow-settings]")
    end

    test "a second Back over the open question goes, and the question with it", ctx do
      workflow = live!(ctx)
      path = MishkaAutomationWeb.Routes.workflow_path(workflow.id)
      view = settings(ctx.conn, workflow)

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
      |> render_change()

      Leaving.leave(view, path <> "?tab=overview", step: true, patch: true)
      assert Leaving.asks?(view)

      render_patch(view, path <> "?tab=overview")
      refute Leaving.asks?(view)
      refute Leaving.armed?(view)
    end

    test "a tab pressed before the page heard the last key asks as the others do", ctx do
      workflow = live!(ctx)
      path = MishkaAutomationWeb.Routes.workflow_path(workflow.id)
      view = settings(ctx.conn, workflow)

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
      |> render_change()

      Leaving.leave(view, path <> "?tab=overview", patch: true)
      assert Leaving.asks?(view)
      render_submit(view, "question_confirm", %{})
      assert_patch(view, path <> "?tab=overview")
      refute Leaving.armed?(view)
    end

    test "a new project asks first, then moves it and saves", ctx do
      workflow = live!(ctx)
      other = create_project!(%{name: "Marketing"}, ctx.opts)
      view = settings(ctx.conn, workflow)

      view |> pick("project_id", other.id, other.name) |> save_settings(%{"keep_days" => "30"})
      assert unmarked(render(view)) =~ "Move &quot;Weekly digest&quot; to Marketing?"
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).project_id == ctx.project.id
      refute has_element?(view, "[id^=workflow-settings][id$=-form-errors]")
      assert has_element?(view, "[data-testid=settings-dirty]")

      render_submit(view, "question_confirm", %{})
      moved = MishkaAutomation.get_workflow!(workflow.id, ctx.opts)
      assert {moved.project_id, moved.keep_days} == {other.id, 30}

      # Saved, so nothing is left to lose, and the form begins again from what is kept.
      refute view |> settled() |> has_element?("[data-testid=settings-dirty]")
      refute Leaving.armed?(view)

      view
      |> form("[id^=workflow-settings] form", %{"form" => %{"keep_days" => "365"}})
      |> render_change()

      assert has_element?(view, "[data-testid=settings-dirty]")
      assert Leaving.armed?(view)
    end

    test "a move between two projects of one name says which is which", ctx do
      general = create_project!(%{name: "General"}, ctx.opts)
      twin = twin_project!(general, ctx.opts)
      workflow = live!(ctx)
      MishkaAutomation.move_workflow!(workflow, general.id, ctx.opts)
      view = settings(ctx.conn, workflow)

      view |> pick("project_id", twin.id, "General (2)") |> save_settings(%{})
      asked = unmarked(render(view))
      assert asked =~ "Move &quot;Weekly digest&quot; to General (2)?"
      assert asked =~ "People who have a role only in General lose access to it."
    end

    test "Project and Owner search their records; a site admin's owner is one of its project's people, a master's anyone of the site",
         ctx do
      workflow = live!(ctx)
      create_project!(%{name: "Marketing"}, ctx.opts)

      member =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      outsider = create_user_with_permissions!([], site_id: ctx.site.id)
      other_master = create_user_with_permissions!(["*"])

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: member.id, role: :editor},
        ctx.opts
      )

      view = settings(ctx.conn, workflow)

      for field <- ~w(project_id owner_id) do
        assert has_element?(
                 view,
                 "[id^=workflow-settings] [role=combobox][phx-value-filter=#{field}]"
               )

        refute has_element?(view, "[id^=workflow-settings] select[name='form[#{field}]']")
      end

      assert view |> search("project_id", "Mark") |> offers?("project_id", "Marketing")
      search(view, "owner_id", "@")
      assert offers?(view, "owner_id", MishkaAutomation.People.display(member.email))
      assert offers?(view, "owner_id", MishkaAutomation.People.display(outsider.email))
      assert offers?(view, "owner_id", MishkaAutomation.People.display(other_master.email))

      admin_view = settings(log_in(build_conn_for_host(), ctx.admin), workflow)
      search(admin_view, "owner_id", "@")
      assert offers?(admin_view, "owner_id", MishkaAutomation.People.display(member.email))
      refute offers?(admin_view, "owner_id", MishkaAutomation.People.display(outsider.email))
      refute offers?(admin_view, "owner_id", MishkaAutomation.People.display(other_master.email))

      view |> pick("owner_id", member.id, to_string(member.email)) |> save_settings(%{})
      assert unmarked(render(view)) =~ "The settings of &quot;Weekly digest&quot; are saved."
      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).owner_id == member.id
    end

    test "Delete needs the name typed, and a workflow with runs must be archived first", ctx do
      workflow = draft!(ctx)
      view = settings(ctx.conn, workflow)
      assert has_element?(view, "[data-testid=danger-delete-text]", "It has no runs")

      view |> element("[data-testid=danger-delete]") |> render_click()
      assert render(view) =~ "Type the name of the workflow to confirm"

      render_submit(view, "question_confirm", %{})
      assert {:ok, _still} = MishkaAutomation.get_workflow(workflow.id, ctx.opts)

      render_change(view, "question_typed", %{"answer" => "Weekly digest"})
      render_submit(view, "question_confirm", %{})
      assert {:error, _gone} = MishkaAutomation.get_workflow(workflow.id, ctx.opts)

      ran = live!(ctx)
      run!(ctx, ran, %{})
      view = settings(ctx.conn, ran)

      assert has_element?(
               view,
               "[data-testid=danger-delete][disabled][title*='Archive it first']"
             )

      render_click(view, "delete", %{})
      assert render(view) =~ "It has runs, so it must be archived first."

      render_click(view, "question_cancel", %{})
      view |> element("[data-testid=danger-archive]") |> render_click()
      assert render(view) =~ "Its run is kept."
    end

    test "the question before an archive says nothing of runs when it never ran", ctx do
      view = open(ctx.conn, live!(ctx))
      render_click(view, "archive", %{})
      asked = render(view)
      assert asked =~ "starts nothing. You can restore it from the Archived view."
      refute asked =~ "runs are kept"
    end

    test "archived with runs, a publisher waits for the day while a full admin and a master delete it at once",
         ctx do
      ran = live!(ctx)
      run!(ctx, ran, %{})
      archived = MishkaAutomation.archive_workflow!(ran, %{reason: "Old"}, ctx.opts)
      until = archived.archived_at |> DateTime.add(90, :day) |> Localized.date(:MMMd)

      publisher =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.People.AccessForm
      |> Ash.Changeset.for_create(
        :save,
        %{user_id: publisher.id, project_id: archived.project_id, role: :publisher},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

      waiting_view = settings(log_in(build_conn_for_host(), publisher), archived)
      refute has_element?(waiting_view, "[data-testid=danger-archive]")

      assert has_element?(
               waiting_view,
               "[data-testid=danger-delete-text]",
               words("It has 1 run. It can be deleted on #{until}.")
             )

      assert has_element?(waiting_view, "[data-testid=danger-delete][aria-disabled=true]")

      admin_view = settings(log_in(build_conn_for_host(), ctx.admin), archived)

      assert has_element?(
               admin_view,
               "[data-testid=danger-delete-text]",
               words("You can delete it now, with its run.")
             )

      view = settings(ctx.conn, archived)

      assert has_element?(
               view,
               "[data-testid=danger-delete-text]",
               words("You can delete it now, with its run.")
             )

      view |> element("[data-testid=danger-delete]") |> render_click()
      assert unmarked(render(view)) =~ "Its 1 run is deleted with it"
      render_change(view, "question_typed", %{"answer" => "Weekly digest"})
      render_submit(view, "question_confirm", %{})

      assert {:error, _gone} = MishkaAutomation.get_workflow(archived.id, ctx.opts)
    end

    test "brought back, its banner names who did it: you, the name, or a master", ctx do
      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
      [local, _domain] = ctx.admin.email |> to_string() |> String.split("@")
      conns = Map.new([ctx.admin, master], &{&1.id, log_in(build_conn_for_host(), &1)})

      for {doer, reader, who} <- [
            {ctx.admin, ctx.admin, "you"},
            {ctx.admin, master, String.capitalize(local)},
            {master, master, "you"},
            {master, ctx.admin, "A master"}
          ] do
        workflow = ctx |> live!() |> MishkaAutomation.archive_workflow!(%{}, ctx.opts)
        view = open(conns[doer.id], workflow)
        view |> element("[data-testid=workflow-restore]") |> render_click()

        view = open(conns[reader.id], workflow)

        assert view |> element("[data-testid=workflow-banner]") |> render() |> unmarked() =~
                 "Paused by #{who} just now"
      end
    end

    test "archived, its banner says who, when and why, also in a tab that was open, and brings it back",
         ctx do
      [never, ran] = [live!(ctx), live!(ctx)]
      start_run!(%{workflow_id: ran.id}, ctx.opts)

      member =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      [local, _domain] = ctx.admin.email |> to_string() |> String.split("@")

      [view, other_tab] =
        for person <- [ctx.admin, member],
            do: person |> then(&log_in(build_conn_for_host(), &1)) |> open(ran)

      render_click(view, "archive", %{})
      render_submit(view, "question_confirm", %{"reason" => "Replaced by a newer one"})

      for {tab, who} <- [{view, "you"}, {settled(other_tab), String.capitalize(local)}] do
        assert banner(tab, "archived")
        said = tab |> element("[data-testid=workflow-banner]") |> render() |> unmarked()
        assert said =~ "Archived by #{who} just now"
        assert said =~ "Replaced by a newer one. Nothing starts it while it is archived."
        assert said =~ "Its runs are kept."
      end

      MishkaAutomation.archive_workflow!(never, %{}, ctx.opts)
      quiet = open(ctx.conn, never)
      said = quiet |> element("[data-testid=workflow-banner]") |> render() |> unmarked()
      assert said =~ "No reason was given. Nothing starts it while it is archived."
      refute said =~ "runs"

      view |> element("[data-testid=workflow-banner-restore]") |> render_click()
      assert banner(view, "paused")
      assert other_tab |> settled() |> banner("paused")
    end

    test "archived, its page says so and offers only Restore, which brings it back paused", ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow)

      render_click(view, "archive", %{})
      render_submit(view, "question_confirm", %{"reason" => "Replaced by a newer workflow"})

      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).state == :archived
      assert render(view) =~ "Archived"

      reopened = open(ctx.conn, workflow)
      assert render(reopened) =~ "Archived"
      assert has_element?(reopened, "[data-testid=workflow-restore]")

      for gone <- ~w(workflow-run-now workflow-pause workflow-edit workflow-more) do
        refute has_element?(reopened, "[data-testid=#{gone}], ##{gone}")
      end

      reopened |> element("[data-testid=workflow-restore]") |> render_click()

      assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).state == :paused
      assert has_element?(reopened, "[data-testid=workflow-resume]")
      refute has_element?(reopened, "[data-testid=workflow-restore]")
    end
  end

  describe "the Checks and evals tab" do
    test "no check on its steps, Add a check in the builder, and no eval suite without AI",
         ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow, "?tab=checks")

      assert has_element?(view, "[data-testid=record-tabs-checks]", "Checks and evals")
      assert has_element?(view, "[data-testid=record-tabs-trust]", "Trust and budget")
      refute has_element?(view, "[data-testid=record-tabs-checks-count]")
      refute has_element?(view, "[data-testid=checks-row]")
      assert has_element?(view, "[data-testid=checks-none]", "so nothing needs one")
      assert has_element?(view, "[data-testid=checks-add][href='#{@root}/#{workflow.id}/edit']")
      assert has_element?(view, "[data-testid=checks-no-suite]", "No eval suite")
    end
  end

  defp rename!(from, to), do: Repo.query!("ALTER TABLE #{from} RENAME TO #{to}")

  describe "the Checks and evals tab of a workflow with an AI step" do
    test "its suite has no case yet, says so, and opens on its own page", ctx do
      step = %{
        "id" => "write",
        "group" => "main",
        "type" => "ai.generate",
        "name" => "Write",
        "settings" => %{"job" => "default", "prompt" => "A title about {{input.about}}"}
      }

      draft = update_in(@draft, ["steps"], &(&1 ++ [step]))
      workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)

      view = open(ctx.conn, workflow)
      refute has_element?(view, "[data-testid=record-tabs-checks-count]")
      render_async(view)
      assert has_element?(view, "[data-testid=proof-evals]", "no case yet")
      assert has_element?(view, "[data-testid=proof-step-checks]", "None")
      add = "[href='#{@root}/#{workflow.id}/edit?step=write&chip=checks']"
      assert has_element?(view, add, "Add one")

      view = open(ctx.conn, workflow, "?tab=checks")
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=checks-none]",
               "What its AI steps make goes on unread"
             )

      assert has_element?(view, "[data-testid=checks-add]" <> add)
      refute has_element?(view, "[data-testid=suite-sample]")
      assert has_element?(view, "[data-testid=checks-suite-sub]", "No case yet")
      refute has_element?(view, "[data-testid=checks-run-suite]")
      assert has_element?(view, "[data-testid=checks-open-suite][href*='/automation/evals/']")

      # Cases that can't be read say so, and are read again in place.
      suite =
        MishkaAutomation.EvalSuite
        |> Ash.Query.filter(workflow_id == ^workflow.id)
        |> Ash.read_one!(ctx.opts)

      Ash.Seed.seed!(MishkaAutomation.EvalCase, %{
        suite_id: suite.id,
        site_id: ctx.site.id,
        name: "The mugs"
      })

      rename!("mishka_automation_eval_results", "mishka_automation_eval_results_gone")
      ExUnit.CaptureLog.capture_log(fn -> send(self(), {:view, checks(ctx, workflow)}) end)
      assert_received {:view, view}
      failed = "[data-testid=checks-suite] [data-testid=panel-proof-error]"
      assert has_element?(view, failed, "Its eval suite could not be read.")
      refute has_element?(view, "[data-testid=checks-case]")

      rename!("mishka_automation_eval_results_gone", "mishka_automation_eval_results")
      view |> element("[data-testid=panel-proof-retry]", "Try again") |> render_click()
      render_async(view)
      refute has_element?(view, failed)
      assert has_element?(view, "[data-testid=checks-case]", "The mugs")
    end
  end

  defp checks(ctx, workflow), do: ctx.conn |> open(workflow, "?tab=checks") |> settled()

  # Earns the site's rule for level 3 with finished runs, then asks for it with `reason`.
  defp level_card!(ctx, workflow, reason) do
    %{rows: [[last]]} =
      Repo.query!(
        "SELECT COALESCE(MAX(number), 0) FROM mishka_automation_runs WHERE site_id = $1",
        [Ecto.UUID.dump!(workflow.site_id)]
      )

    for number <- (last + 1)..(last + MishkaAutomation.Workflow.Trust.rule(nil).runs) do
      Repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
        VALUES ($1, $2, 'succeeded', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
        """,
        [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), number]
      )
    end

    fresh =
      Ash.get!(MishkaAutomation.Workflow, workflow.id,
        tenant: workflow.site_id,
        authorize?: false
      )

    {:ok, _asked} =
      MishkaAutomation.Scope.update(
        fresh,
        :ask_level,
        %{to_id: ctx.admin.id, reason: reason},
        ctx.admin
      )

    MishkaAutomation.Wait
    |> Ash.Query.filter(workflow_id == ^workflow.id and purpose == :level and state == :open)
    |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)
  end

  defp wait_state(card),
    do: Ash.get!(MishkaAutomation.Wait, card.id, tenant: card.site_id, authorize?: false).state

  describe "the Trust tab" do
    test "its level, what each kind of step does at each level, and its own history; Lower it",
         ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow, "?tab=trust")
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=trust-level]",
               words("Level 2: Asks before outside or permanent steps")
             )

      assert has_element?(view, "[data-testid=trust-ladder-2][data-current=true]")
      assert has_element?(view, "[data-testid=workflow-trust-matrix]", words("Outside action"))
      assert has_element?(view, "[data-testid=workflow-trust-matrix]", words("Permanent change"))

      assert has_element?(
               view,
               "[data-testid=workflow-trust-budget]",
               words("this month, no budget set")
             )

      assert has_element?(view, "#workflow-trust-history", words("No level changed yet"))
      refute has_element?(view, "#workflow-trust-history", words("Clear filters"))
      assert has_element?(view, "#workflow-trust-requests", words("Nobody asks to go up"))

      rule = MishkaAutomation.Workflow.Trust.rule(nil)

      assert has_element?(
               view,
               "[data-testid=trust-evidence][data-tone=warn]",
               words("It can't ask for level 3 yet.")
             )

      assert has_element?(
               view,
               "[data-testid=trust-check][data-met=false]",
               words("0 runs at this level (needs #{rule.runs}): #{rule.runs} more to go.")
             )

      assert has_element?(
               view,
               "[data-testid=trust-check][data-met=true]",
               words("No run failed in the last 7 days.")
             )

      raise_why = "It can't ask for level 3 yet. 0 runs at this level (needs #{rule.runs})"

      assert Enum.any?(
               attribute_words(view, "[data-testid=trust-raise]", "title"),
               &String.starts_with?(&1, raise_why)
             )

      view |> element("[data-testid=trust-raise][data-ready=false]") |> render_click()

      assert has_element?(
               view,
               "[data-role=gervaz-toast][data-tone=warn]",
               words("It can't ask for level 3 yet. 0 runs at this level (needs #{rule.runs})")
             )

      refute has_element?(view, "[data-testid=ask-evidence]")

      view |> element("[data-testid=trust-lower]") |> render_click()

      view
      |> form("[id^=workflow-lower-form] form", %{
        "form" => %{"level" => "1", "reason" => "A check started to fail"}
      })
      |> render_submit()

      assert unmarked(render(view)) =~ "is at level 1 now."
      render_async(view)

      assert has_element?(
               view,
               "#workflow-trust-history [data-testid=trust-history-what][data-kind=dropped]",
               words("Lowered from level 2 to level 1")
             )

      assert has_element?(
               view,
               "#workflow-trust-history [data-testid=trust-history-why]",
               words("A check started to fail")
             )

      view |> element("[data-testid=trust-lower]") |> render_click()
      assert unmarked(render(view)) =~ "It is already at level 1, the lowest."
    end

    @anyway "[data-testid=trust-raise-anyway]"

    defp anyway(view), do: view |> element("button#{@anyway}") |> render_click()

    defp raise_form(view, reason) do
      view
      |> form("[id^=workflow-raise-form] form", %{"form" => %{"reason" => reason}})
      |> render_submit()
    end

    # Opens the form's calendar at the month of `day`; the days of it are buttons.
    defp calendar(view, shown, day) do
      view |> element("[id^=workflow-raise-form] button[id$=form_until]") |> render_click()
      months = (day.year - shown.year) * 12 + day.month - shown.month

      for _month <- Enum.take(1..12, months) do
        view
        |> element(
          "[id^=workflow-raise-form] button[phx-click*=picker_month][phx-click*='\"1\"']"
        )
        |> render_click()
      end

      view
    end

    defp day(date), do: "[id^=workflow-raise-form] button[id$=day-#{date}]"

    defp level(ctx, workflow),
      do: Map.take(MishkaAutomation.get_workflow!(workflow.id, ctx.opts), [:level, :level_until])

    defp publisher!(ctx, raise_to) do
      person =
        create_user_with_permissions!(
          ["admin:dashboard:automation:workflow", "admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      member =
        MishkaAutomation.add_member!(
          %{project_id: ctx.project.id, user_id: person.id, role: :publisher},
          ctx.opts
        )

      Ash.Seed.update!(member, %{raise_to: raise_to})
      person
    end

    test "the site's owner raises it without full evidence, with why and an end day, and takes it back",
         ctx do
      workflow = live!(ctx)
      view = build_conn_for_host() |> log_in(ctx.admin) |> open(workflow, "?tab=trust")
      anyway(view)

      window = "#workflow-raise-window"
      assert has_element?(view, window, words("From level 2 to level 3"))

      # It opens at its top: the focus starts above the text, never in the form's first field.
      assert has_element?(
               view,
               "#{window}-body > [data-panel-focus]:nth-child(2) > [tabindex='-1']"
             )

      rule = MishkaAutomation.Workflow.Trust.rule(nil)

      for line <- [
            "0 runs at this level (needs #{rule.runs})",
            "Not on record: What it may touch",
            "Not on record: What can go wrong",
            "Not on record: Undo was tested"
          ] do
        assert has_element?(view, "[data-testid=raise-anyway-missing]", words(line))
      end

      assert has_element?(
               view,
               "[data-testid=raise-anyway-steps][data-way=alone][data-count='1']"
             )

      assert has_element?(view, "[data-testid=raise-anyway-steps][data-way=ask][data-count='1']")

      today = MishkaAutomation.SiteClock.today(ctx.site.id)
      week = Date.add(today, 7)
      assert all_attr(view, "[name='form[until]']", "value") == [Date.to_iso8601(week)]

      raise_form(view, "")
      assert has_element?(view, window, words("Please say why, in a few words."))
      assert level(ctx, workflow).level == 2

      last = Date.shift(today, month: 3)
      calendar(view, week, last)
      assert has_element?(view, day(last) <> ":not([disabled])")

      if Date.add(last, 1).month == last.month,
        do: assert(has_element?(view, day(Date.add(last, 1)) <> "[disabled]"))

      view |> element(day(last)) |> render_click()

      raise_form(view, "Launch week")
      assert unmarked(render(view)) =~ "is at level 3 now, until the end of"
      assert %{level: 3, level_until: until} = level(ctx, workflow)

      assert MishkaAutomation.SiteClock.text(until, "%Y-%m-%d %H:%M", ctx.site.id) ==
               "#{last} 23:59"

      day = Localized.date(until, :yMMMd, time_zone: MishkaAutomation.SiteClock.zone(ctx.site.id))

      assert has_element?(
               view,
               "[data-testid=trust-level-until]",
               words("It has this level until the end of #{day}.")
             )

      [entry | _older] = MishkaAutomation.level_history!(workflow.id, ctx.opts)
      assert {entry.kind, entry.anyway, entry.by_id} == {:raised, "Launch week", ctx.admin.id}
      assert ~w(runs scope failures undo) -- entry.evidence["missing"] == []

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      assert unmarked(render(view)) =~ "is at level 2 again."
      assert level(ctx, workflow) == %{level: 2, level_until: nil}

      raised = entry.id

      assert [%{kind: :undone, evidence: %{"undoes" => ^raised}} | _older] =
               MishkaAutomation.level_history!(workflow.id, ctx.opts)
    end

    test "the window says when the level it is at is itself raised until a day, and only then",
         ctx do
      workflow = live!(ctx)
      line = "[data-testid=raise-anyway-until]"
      view = open(ctx.conn, workflow, "?tab=trust")
      anyway(view)
      refute has_element?(view, line)

      until = DateTime.add(DateTime.utc_now(), 9, :day)
      Ash.Seed.update!(workflow, %{level_until: until})
      view = open(ctx.conn, workflow, "?tab=trust")
      anyway(view)
      day = MishkaAutomationWeb.Trust.When.until(until, ctx.site.id)

      assert has_element?(
               view,
               line,
               words(
                 "Level 2 is itself raised #{unmarked(day)}. When this raise ends, the workflow goes back to level 2 until then, or lower if that day has passed."
               )
             )
    end

    test "the history's Undo takes back a raise made with no request, and its whole reason is there to read",
         ctx do
      workflow = live!(ctx)
      why = String.duplicate("The launch needs it, a person watches each run, ", 5) <> "so be it."
      until = DateTime.add(DateTime.utc_now(), 9, :day)
      day = Localized.date(until, :yMMMd, time_zone: MishkaAutomation.SiteClock.zone(ctx.site.id))

      raised =
        MishkaAutomation.raise_workflow_level!(
          workflow,
          %{level: 3, until: until, anyway: why},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      view = build_conn_for_host() |> log_in(ctx.admin) |> open(raised, "?tab=trust")
      history = "#workflow-trust-history"

      assert has_element?(
               view,
               "#{history} [data-testid=trust-history-title]",
               words("Raised from level 2 to level 3 before its rule was met, until #{day}")
             )

      assert has_element?(
               view,
               "#{history} [data-testid=trust-history-why]",
               words(why <> " Missing then")
             )

      refute has_element?(view, "#{history} [class*=line-clamp]")
      refute has_element?(view, "#{history} [data-testid=trust-history-title][class*=truncate]")

      view |> element("#{history} [data-testid=trust-history-undo]") |> render_click()
      assert unmarked(render(view)) =~ "is at level 2 again."
      assert level(ctx, workflow) == %{level: 2, level_until: nil}
      refute has_element?(view, "[data-testid=trust-level-until]")

      # The line that it was taken back hides the raise's Undo as it comes in.
      settled(view)

      [_undone, %{id: entry_id, kind: :raised} | _older] =
        MishkaAutomation.level_history!(workflow.id, ctx.opts)

      undo = "trust-history-undo-#{entry_id}"
      assert has_element?(view, "button##{undo}")

      assert has_element?(
               view,
               "[data-testid=trust-history-row][data-kind=undone] [phx-mounted*='hide'][phx-mounted*='##{undo}']"
             )

      view |> element("#{history} [data-testid=trust-history-undo]") |> render_click()
      assert unmarked(render(view)) =~ "Its level changed since."
      assert level(ctx, workflow).level == 2
    end

    test "Raise anyway is offered to nobody but a master or the owner, and says so to a publisher",
         ctx do
      workflow = live!(ctx)

      for raise_to <- [nil, 4] do
        conn = log_in(build_conn_for_host(), publisher!(ctx, raise_to))
        view = open(conn, workflow, "?tab=trust")

        refute has_element?(view, @anyway)

        assert has_element?(
                 view,
                 "[data-testid=trust-raise-anyway-who]",
                 words("Only a master or the site's owner may raise it before its rule is met.")
               )

        render_click(view, "raise_anyway", %{})
        refute has_element?(view, "#workflow-raise-window")
      end

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      view = build_conn_for_host() |> log_in(reader) |> open(workflow, "?tab=trust")
      refute has_element?(view, @anyway)
      refute has_element?(view, "[data-testid=trust-raise-anyway-who]")
    end

    test "a master raises it anyway on its own page", ctx do
      workflow = live!(ctx)
      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = build_conn_for_host() |> log_in(master) |> open(workflow, "?tab=trust")
      anyway(view)

      raise_form(view, "Launch week")
      assert level(ctx, workflow).level == 3
    end

    test "Raise anyway rests while it is failing, and is not there with a request open, at level 4 or paused",
         ctx do
      failing = live!(ctx)
      run!(ctx, failing, %{"state" => "failed"})
      view = open(ctx.conn, failing, "?tab=trust")

      assert has_element?(
               view,
               "[title='It is failing now. Fix it first.'] button#{@anyway}[disabled]"
             )

      render_click(view, "raise_anyway", %{})
      refute has_element?(view, "#workflow-raise-window")

      asked = live!(ctx)
      level_card!(ctx, asked, "Ready for more")

      top = ctx |> live!() |> at_level!(4)
      paused = live!(ctx)
      {:ok, _paused} = MishkaAutomation.pause_workflow(paused, %{reason: "Busy"}, ctx.opts)

      for workflow <- [asked, top, paused] do
        refute ctx.conn |> open(workflow, "?tab=trust") |> has_element?(@anyway)
      end
    end

    test "the window warns of a drop by itself in the last day, and a raise its page did not see is refused",
         ctx do
      workflow =
        ctx
        |> live!()
        |> Ash.Seed.update!(%{
          level: 3,
          level_until: DateTime.add(DateTime.utc_now(), -1, :minute)
        })

      workflow
      |> Ash.Changeset.for_update(:drop_level, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      view = open(ctx.conn, workflow, "?tab=trust")
      anyway(view)

      assert has_element?(
               view,
               "[data-testid=raise-anyway-dropped]",
               words("It dropped from level 3 to level 2 in the last 24 hours.")
             )

      Ash.Seed.update!(MishkaAutomation.get_workflow!(workflow.id, ctx.opts), %{level: 3})
      raise_form(view, "Launch week")

      assert unmarked(render(view)) =~
               "It is at level 3 already: somebody changed its level meanwhile."

      assert level(ctx, workflow).level == 3

      waiting = live!(ctx)
      view = open(ctx.conn, waiting, "?tab=trust")
      anyway(view)
      refute has_element?(view, "[data-testid=raise-anyway-dropped]")
      {:ok, _paused} = MishkaAutomation.pause_workflow(waiting, %{reason: "Busy"}, ctx.opts)
      raise_form(view, "Launch week")
      assert unmarked(render(view)) =~ "It is paused. Turn it on again first."
      assert level(ctx, waiting).level == 2
    end

    test "the window counts a step that only steers the run or writes to the log as one that runs alone",
         ctx do
      workflow = live!(ctx)

      steps =
        for {id, type} <- [{"if", "condition"}, {"say", "flow.log"}],
            do: %{"id" => id, "type" => type, "name" => id, "group" => "main"}

      Repo.query!(
        "UPDATE mishka_automation_versions SET definition = jsonb_set(definition, '{steps}', $1) WHERE id = $2",
        [steps, Ecto.UUID.dump!(workflow.live_version_id)]
      )

      view = open(ctx.conn, workflow, "?tab=trust")
      anyway(view)

      assert has_element?(
               view,
               "[data-testid=raise-anyway-steps][data-way=alone]",
               words("2 steps run alone.")
             )

      # Its boxes stand at the form's own edge: the window's body has the padding.
      refute has_element?(view, "[data-testid=raise-anyway-says][class*='px-']")
    end

    test "the window counts each step of the live version by the engine's gate", ctx do
      post = fn id, fields ->
        Map.merge(
          %{
            "id" => id,
            "type" => "http",
            "name" => id,
            "group" => "main",
            "settings" => %{"url" => "https://example.com", "method" => "POST"}
          },
          fields
        )
      end

      steps = [
        post.("send", %{}),
        post.("pay", %{"risk_class" => "payments"}),
        post.("look", %{"review" => "before"}),
        post.("low", %{"level" => 2}),
        %{"id" => "if", "type" => "condition", "name" => "If", "group" => "main"}
      ]

      workflow = %{site_id: ctx.site.id, live_version: %{definition: %{"steps" => steps}}}
      steps = &MishkaAutomationWeb.Workflow.RaiseWindow.steps(workflow, &1)

      assert steps.(3) == %{alone: 1, ask: 4}
      assert steps.(4) == %{alone: 2, ask: 3}

      {:ok, _rule} = MishkaAutomation.block_step("http", "Never.", ctx.opts)
      assert steps.(4) == %{alone: 1, blocked: 4}
    end

    test "its open request opens the Trust page's panel, and Refuse with Undo works there",
         ctx do
      workflow = live!(ctx)
      other = live!(ctx)
      card = level_card!(ctx, workflow, "Ready for more")
      _other_card = level_card!(ctx, other, "Not this one")

      view = open(ctx.conn, workflow, "?tab=trust")
      render_async(view)

      assert has_element?(
               view,
               "#workflow-trust-requests [data-testid=trust-request-move]",
               words("Level 2 → 3")
             )

      refute has_element?(view, "#workflow-trust-requests", words("Not this one"))

      view
      |> element("#workflow-trust-requests [data-role=gervaz-row-button]")
      |> render_click()

      render_async(view)
      assert has_element?(view, "[data-testid=trust-request-panel-name]", words(workflow.name))
      assert has_element?(view, "[data-testid=trust-measured-runs]")
      assert has_element?(view, "[data-testid=trust-check-scope][data-done=false]")

      view |> element("[data-testid=trust-request-refuse]") |> render_click()

      view
      |> form("[id^=reject-form] form", %{
        "form" => %{"reason_kind" => "not_now", "note" => "Not yet"}
      })
      |> render_submit()

      assert unmarked(render(view)) =~ "stays at level 2."
      assert wait_state(card) == :answered

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      assert unmarked(render(view)) =~ "is open again."
      assert wait_state(card) == :open
    end

    test "a failed run names itself as the one that broke the runs in a row, and a stopped one neither counts nor breaks it",
         ctx do
      workflow = live!(ctx)
      rule = MishkaAutomation.Workflow.Trust.rule(nil)

      Repo.query!(
        "UPDATE mishka_automation_level_changes SET inserted_at = inserted_at - interval '1 day' WHERE workflow_id = $1",
        [Ecto.UUID.dump!(workflow.id)]
      )

      for {number, state, ago} <- [
            {1, "succeeded", 4},
            {2, "failed", 3},
            {3, "cancelled", 2},
            {4, "succeeded", 1}
          ] do
        Repo.query!(
          """
          INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
          VALUES ($1, $2, $3, false, $4, (now() AT TIME ZONE 'UTC') - make_interval(hours => $5), now() AT TIME ZONE 'UTC')
          """,
          [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), state, number, ago]
        )
      end

      view = open(ctx.conn, workflow, "?tab=trust")

      assert has_element?(
               view,
               "[data-testid=trust-check][data-met=false]",
               words(
                 "1 run in a row finished well (needs #{rule.in_a_row}). Run #2 failed 3 hr. ago, so the count starts again after it."
               )
             )

      assert has_element?(
               view,
               "[data-testid=trust-check][data-met=false]",
               words("3 runs at this level (needs #{rule.runs})")
             )
    end

    test "a run that finished with a warning breaks the runs in a row and is named, to the site's admin and to a master",
         ctx do
      workflow = live!(ctx)
      rule = MishkaAutomation.Workflow.Trust.rule(nil)

      Repo.query!(
        "UPDATE mishka_automation_level_changes SET inserted_at = inserted_at - interval '1 day' WHERE workflow_id = $1",
        [Ecto.UUID.dump!(workflow.id)]
      )

      for {number, warned, ago} <- [{1, false, 4}, {2, true, 3}, {3, false, 1}] do
        Repo.query!(
          """
          INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, warned, inserted_at, updated_at)
          VALUES ($1, $2, 'succeeded', false, $3, $4, (now() AT TIME ZONE 'UTC') - make_interval(hours => $5), now() AT TIME ZONE 'UTC')
          """,
          [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), number, warned, ago]
        )
      end

      master = create_user_with_permissions!(["*"], site_id: nil)

      for actor <- [ctx.admin, master] do
        view = build_conn_for_host() |> log_in(actor) |> open(workflow, "?tab=trust")

        assert has_element?(
                 view,
                 "[data-testid=trust-check][data-met=false]",
                 words(
                   "1 run in a row finished well (needs #{rule.in_a_row}). Run #2 finished with a warning 3 hr. ago, so the count starts again after it."
                 )
               )

        assert has_element?(view, "[data-testid=trust-check]", words("3 runs at this level"))
      end
    end

    test "Ask to go up sends the request with its evidence to the person chosen, once", ctx do
      workflow = live!(ctx)
      rule = MishkaAutomation.Workflow.Trust.rule(nil)

      for number <- 1..rule.runs do
        Repo.query!(
          """
          INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
          VALUES ($1, $2, 'succeeded', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
          """,
          [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), number]
        )
      end

      view = open(ctx.conn, workflow, "?tab=trust")

      assert has_element?(
               view,
               "[data-testid=trust-evidence][data-tone=ok]",
               words("Ready to ask for level 3")
             )

      refute has_element?(view, "[data-testid=trust-raise][title]")
      view |> element("[data-testid=trust-raise][data-ready=true]") |> render_click()

      assert has_element?(
               view,
               "[data-testid=ask-evidence]",
               words("#{rule.runs} runs at this level")
             )

      view
      |> form("[id^=workflow-ask-form] form", %{
        "form" => %{"reason" => "Weeks without a wrong action", "to_id" => ctx.admin.id}
      })
      |> render_submit()

      assert unmarked(render(view)) =~ "The request was sent to the person you chose."

      [card] =
        MishkaAutomation.Wait
        |> Ash.Query.filter(workflow_id == ^workflow.id and purpose == :level)
        |> Ash.read!(tenant: workflow.site_id, authorize?: false)

      assert card.asked == ["user:" <> ctx.admin.id]
      assert unmarked(card.decision["prompt"]) == "Weeks without a wrong action"

      assert has_element?(view, "[data-testid=trust-evidence]", words("It asked to go up."))
      view |> element("[data-testid=trust-raise][data-ready=false]") |> render_click()
      refute unmarked(render(view)) =~ "workflow-ask-form-"

      assert has_element?(
               view,
               "[data-role=gervaz-toast][data-tone=warn]",
               words("It asked to go up.")
             )

      Repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
        VALUES ($1, $2, 'failed', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
        """,
        [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), rule.runs + 1]
      )

      view = open(ctx.conn, workflow, "?tab=trust")

      assert has_element?(
               view,
               "[data-testid=trust-evidence][data-tone=bad]",
               words("Its request to go up stays open, but its rule is not met now")
             )

      refute unmarked(render(view)) =~ "It can&#39;t ask to go up while its latest run failed"
    end

    test "the may-do pills of its own level carry a thin border in their tone, never a ring",
         ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow, "?tab=trust")

      cells =
        view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=trust-cell]")

      current = LazyHTML.filter(cells, "[data-current=true]")

      assert Enum.count(current) * 4 == Enum.count(cells)
      refute Enum.any?(LazyHTML.attribute(cells, "class"), &(&1 =~ "ring-"))
      refute Enum.any?(LazyHTML.attribute(current, "class"), &(&1 =~ "border-transparent"))
    end
  end

  describe "live and plugged" do
    test "a run starting elsewhere moves the banner and the lane without a reload", ctx do
      workflow = live!(ctx)
      view = open(ctx.conn, workflow)
      assert has_element?(view, "[data-testid=workflow-state]", "Not run yet")

      ref = watch_telemetry([LivePage.settled_event()])
      start_run!(%{workflow_id: workflow.id}, ctx.opts)

      settled(view)
      assert_received {[:mishka_cms, :live_page, :settled], ^ref, _measures, _meta}

      assert has_element?(view, "[data-testid=workflow-state]", "Running")
      assert banner(view, "running")
    end

    test "another extension's More actions entry is drawn and pressed through its handle", ctx do
      Installer.register!(MishkaAutomation.Test.WorkflowMenu, PageParts.event())
      view = open(ctx.conn, live!(ctx))

      view |> element("[data-testid=workflow-menu-test_extension\\.template]") |> render_click()
      assert render(view) =~ "Saved as a template."
    end
  end
end
