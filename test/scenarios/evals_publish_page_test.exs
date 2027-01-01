# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsPublishPageTest do
  @moduledoc """
  The person who publishes a changed prompt (#332): the builder's publish window says which step changed
  and what its examples cost, tries them, shows the one that got worse with its answer before and now,
  and lets the site's owner publish it anyway with a reason, which the version's row then names. The
  drawer of a workflow that was never published asks the same. The model is the stand-in.

  The page serves `localhost`, which the node caches, so this module runs on its own
  (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals,
    only: [workflow_suite!: 3, example!: 3, examples: 1, tried!: 1]

  import MishkaAutomation.Test.UrlToDraft, only: [models!: 3]
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Test.{AI, Leaving}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Workflow.Parts, as: WorkflowParts

  setup :set_req_test_to_shared

  setup ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    prices = %{"stand-in-small" => {"1", "5"}, "stand-in-large" => {"1", "5"}}
    models = models!(ctx.site, admin, prices)
    project = create_project!(actor: admin, tenant: ctx.site.id)

    ctx
    |> Map.merge(models)
    |> Map.merge(%{admin: admin, project: project, conn: log_in(build_conn_for_host(), admin)})
  end

  @publish "[data-testid=builder-publish-window] [data-testid=builder-window-save]"

  defp titles(prompt) do
    %{
      "meta" => %{"name" => "Titles"},
      "metadata" => %{"sandbox_first" => false},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Write a title",
          "settings" => %{"job" => "default", "prompt" => prompt <> " about {{input.about}}"}
        }
      ]
    }
  end

  defp workflow!(ctx, count \\ 6) do
    input = [
      name: "Titles",
      project_id: ctx.project.id,
      draft: titles("Write a title")
    ]

    workflow = create_workflow!(input ++ opts(ctx))
    suite = workflow_suite!(workflow, ctx.admin, tries: 1)

    for n <- 1..count do
      example!(suite, "Post #{n}",
        input: %{"start" => %{"about" => "mug #{n}"}},
        expect: [
          {"rule.length", %{path: "steps.write.output.text", unit: "letters", most: 20},
           must: true}
        ]
      )
    end

    {workflow, suite}
  end

  # "Write freely" makes the model write a long title for the third post, and short ones otherwise.
  defp answers!(ctx, count) do
    for _call <- 1..count//1 do
      AI.expect_call(
        ctx.stand_in,
        {:by,
         fn body ->
           asked = JSON.encode!(body)
           long? = asked =~ "Write freely" and asked =~ "mug 3"
           text = if(long?, do: "All the mugs you can ever want", else: "Mugs")
           {:text, text, usage: %{in: 100, out: 20}}
         end}
      )
    end
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    _first = render_async(view)
    view
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp text(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> LazyHTML.text()
    |> unmarked()
    |> String.split()
    |> Enum.join(" ")
  end

  test "the builder tries a changed prompt, shows what got worse, and the owner publishes it anyway",
       ctx do
    {workflow, suite} = workflow!(ctx)
    MishkaAutomation.publish_workflow!(workflow, %{unchecked: true}, opts(ctx))

    workflow.id
    |> MishkaAutomation.get_workflow!(opts(ctx))
    |> MishkaAutomation.save_draft!(titles("Write freely"), opts(ctx))

    view = open(ctx.conn, Routes.builder_path(workflow.id))
    render_click(view, "stage_publish", %{})

    assert has_element?(view, "[data-testid=publish-examples][data-state=to_try]")

    assert text(view, "publish-examples-line") =~
             ~r/The step "Write a title" changed\. Its 6 examples/

    # Not checked holds the publish, with the way on: its button waits for what is decided above it.
    assert has_element?(view, @publish <> "[disabled]")
    press(view, "publish-examples-unchecked")
    render(view)
    refute has_element?(view, @publish <> "[disabled]")
    press(view, "publish-examples-undo")
    render(view)
    assert has_element?(view, @publish <> "[disabled]")

    note = %{"form" => %{"note" => "Writes more freely"}}
    view |> form("[data-testid=builder-publish-window] form", note) |> render_submit()
    assert text(view, "publish-refused") =~ "without the check"

    answers!(ctx, 12)
    press(view, "publish-examples-try")
    run = tried!(suite)
    render_async(view)

    assert has_element?(view, "[data-testid=publish-examples][data-said=stop]")

    assert text(view, "publish-examples-line") =~
             "The new version fails 1 of the 6 examples it was asked, and that one must pass."

    worse = text(view, "publish-examples-worse")
    assert worse =~ ~r/Post 3 must pass.*Before ?Mugs ?Now ?All the mugs/
    assert has_element?(view, "[data-testid=publish-examples-all][href*='run=#{run.id}']")

    press(view, "publish-examples-anyway")

    view
    |> form("[data-testid=publish-examples-reason] form", %{
      "form" => %{"reason" => "The rule is 30 letters now."}
    })
    |> render_submit()

    assert text(view, "publish-examples-choice") =~ "The rule is 30 letters now."

    view
    |> form("[data-testid=builder-publish-window] form")
    |> render_submit()

    refute has_element?(view, "[data-testid=builder-publish-window]")

    versions = open(ctx.conn, Routes.workflow_path(workflow.id, "versions"))

    assert has_element?(
             versions,
             "[data-testid=version-2] [data-testid=version-evals][data-said=stop]"
           )

    assert text(versions, "version-evals") =~ "5 of 6 passed"

    # The run's own page opens it, and the suite counts it as its own from now on.
    page = open(ctx.conn, Routes.eval_suite_path(suite.id, "runs") <> "&run=#{run.id}")
    assert text(page, "eval-run-said") =~ "The new version fails 1 of the 6 examples"
    refute has_element?(page, "[data-testid=eval-suite-out-of-date]")

    # Another prompt goes live with no check: what the suite says is of the one before.
    workflow.id
    |> MishkaAutomation.get_workflow!(opts(ctx))
    |> MishkaAutomation.save_draft!(titles("Write briefly"), opts(ctx))
    |> MishkaAutomation.publish_workflow!(%{unchecked: true}, opts(ctx))

    later = open(ctx.conn, Routes.eval_suite_path(suite.id, "runs"))
    assert has_element?(later, "[data-testid=eval-suite-out-of-date]")
  end

  test "a publish stopped by an example that is wrong is tried again once it is marked", ctx do
    {workflow, suite} = workflow!(ctx, 7)
    MishkaAutomation.publish_workflow!(workflow, %{unchecked: true}, opts(ctx))

    workflow.id
    |> MishkaAutomation.get_workflow!(opts(ctx))
    |> MishkaAutomation.save_draft!(titles("Write freely"), opts(ctx))

    answers!(ctx, 20)
    view = open(ctx.conn, Routes.builder_path(workflow.id))
    render_click(view, "stage_publish", %{})
    press(view, "publish-examples-try")
    tried!(suite)
    render_async(view)

    # The same examples again would only try their luck.
    assert has_element?(view, "[data-testid=publish-examples][data-said=stop]")
    refute has_element?(view, "[data-testid=publish-examples-try]")

    suite
    |> Ash.load!(:cases, opts(ctx))
    |> Map.fetch!(:cases)
    |> Enum.find(&(&1.name == "Post 3"))
    |> Scope.update(:mark_wrong, %{wrong_why: "This post needs a long title."}, ctx.admin)

    view = open(ctx.conn, Routes.builder_path(workflow.id))
    render_click(view, "stage_publish", %{})
    assert text(view, "publish-examples-try") =~ "Try them again"
    press(view, "publish-examples-try")
    tried!(suite)
    render_async(view)

    assert has_element?(view, "[data-testid=publish-examples][data-said=open]")

    view
    |> form("[data-testid=builder-publish-window] form", %{"form" => %{"note" => "Freely"}})
    |> render_submit()

    refute has_element?(view, "[data-testid=builder-publish-window]")
  end

  test "afterwards the version says why it went live, and its run puts both answers side by side",
       ctx do
    {workflow, suite} = workflow!(ctx)
    MishkaAutomation.publish_workflow!(workflow, %{unchecked: true}, opts(ctx))

    draft =
      workflow.id
      |> MishkaAutomation.get_workflow!(opts(ctx))
      |> MishkaAutomation.save_draft!(titles("Write freely"), opts(ctx))

    answers!(ctx, 12)
    suite |> Ash.Changeset.for_update(:ask, %{draft: true}, opts(ctx)) |> Ash.update!()
    run = tried!(suite)
    MishkaAutomation.publish_workflow!(draft, %{anyway: "The rule is 30 letters now."}, opts(ctx))

    versions = open(ctx.conn, Routes.workflow_path(workflow.id, "versions"))
    press(versions, "version-2-open")
    said = text(versions, "version-drawer-evals")
    assert said =~ "5 of 6 passed, 1 got worse."
    assert text(versions, "version-drawer-worst") =~ ~r/Post 3.*20/
    assert text(versions, "version-drawer-anyway") =~ "The rule is 30 letters now."

    page = open(ctx.conn, Routes.eval_suite_path(suite.id, "runs") <> "&run=#{run.id}")
    render_async(page)
    assert text(page, "eval-beside-counts") =~ ~r"6 / 6 ?5 / 6"

    assert page
           |> element("[data-testid=eval-beside-case]:first-child")
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.text()
           |> String.split()
           |> Enum.join(" ") =~ ~r/^Post 3 got worse.*Before.*Mugs.*Now.*All the mugs/
  end

  test "a held-back example that got worse is one count, in the window and on its run", ctx do
    {workflow, suite} = workflow!(ctx)
    MishkaAutomation.publish_workflow!(workflow, %{unchecked: true}, opts(ctx))
    held = suite |> examples() |> Enum.find(&(&1.name == "Post 3"))
    MishkaAutomation.hold_eval_case!(held, %{held: true}, opts(ctx))

    workflow.id
    |> MishkaAutomation.get_workflow!(opts(ctx))
    |> MishkaAutomation.save_draft!(titles("Write freely"), opts(ctx))

    answers!(ctx, 12)
    suite |> Ash.Changeset.for_update(:ask, %{draft: true}, opts(ctx)) |> Ash.update!()
    run = tried!(suite)

    view = open(ctx.conn, Routes.builder_path(workflow.id))
    render_click(view, "stage_publish", %{})

    assert text(view, "publish-examples-worse") ==
             "Held-back examples must pass 1 of them fails on every try."

    page = open(ctx.conn, Routes.eval_suite_path(suite.id, "runs") <> "&run=#{run.id}")
    render_async(page)
    assert text(page, "eval-beside-counts") =~ ~r"6 / 6 ?5 / 6"

    assert text(page, "eval-beside-held") ==
             "Held back, so not shown one by one: 0 of 1 pass, 1 got worse."

    refute text(page, "eval-beside") =~ "Post 3"
  end

  test "a workflow never published tries its examples in its drawer first, or goes live without",
       ctx do
    {workflow, suite} = workflow!(ctx)
    {:ok, view, _html} = live(ctx.conn, Routes.workflow_path(workflow.id))
    press(view, "workflow-publish")

    assert has_element?(view, "[data-testid=publish-examples][data-state=to_try]")
    assert has_element?(view, "[data-testid=publish-go][disabled]")
    press(view, "publish-examples-unchecked")
    refute has_element?(view, "[data-testid=publish-go][disabled]")
    press(view, "publish-examples-undo")
    assert has_element?(view, "[data-testid=publish-go][disabled]")

    answers!(ctx, 6)
    press(view, "publish-examples-try")
    tried!(suite)
    render_async(view)

    assert has_element?(view, "[data-testid=publish-examples][data-said=open]")
    view |> form("[data-testid=publish-asked] form") |> render_submit()
    assert unmarked(render(view)) =~ "is live as version 1."
  end

  test "Escape and Back ask over a typed reason in the drawer, and a given one asks nothing",
       ctx do
    {workflow, suite} = workflow!(ctx)
    MishkaAutomation.save_draft!(workflow, titles("Write freely"), opts(ctx))
    {:ok, view, _html} = live(ctx.conn, Routes.workflow_path(workflow.id))
    press(view, "workflow-publish")
    answers!(ctx, 12)
    press(view, "publish-examples-try")
    tried!(suite)
    render_async(view)

    reason = "[data-testid=publish-examples-reason] form"
    given = %{"form" => %{"reason" => "The rule is 30 letters now."}}

    type = fn ->
      press(view, "publish-examples-anyway")
      refute Leaving.armed?(view)
      view |> form(reason) |> render_change(given)
    end

    type.()
    Leaving.assert_close_asks(view, WorkflowParts.publish_drawer_id())
    Leaving.assert_window_held(view, Routes.overview_path(), reason)

    press(view, "workflow-publish")
    render_async(view)
    refute has_element?(view, reason)
    type.()
    view |> form(reason, given) |> render_submit()
    assert text(view, "publish-examples-choice") =~ "The rule is 30 letters now."
    refute Leaving.armed?(view)
  end

  test "a model that did not pass Safety shows in the publish window, with no way around it",
       ctx do
    {workflow, _suite} = workflow!(ctx)
    MishkaAutomation.publish_workflow!(workflow, %{unchecked: true}, opts(ctx))

    workflow.id
    |> MishkaAutomation.get_workflow!(opts(ctx))
    |> MishkaAutomation.save_draft!(titles("Write freely"), opts(ctx))

    ids =
      MishkaAutomation.Model
      |> Ash.read!(tenant: ctx.site.id, authorize?: false, page: false)
      |> Enum.map(& &1.id)

    :ok = MishkaAutomation.Evals.Safety.keep(ids, ctx.site.id, {:failed, "A tool is held"})

    view = open(ctx.conn, Routes.builder_path(workflow.id))
    render_click(view, "stage_publish", %{})
    assert has_element?(view, "[data-testid=publish-examples][data-state=unsafe][data-said=stop]")
    assert text(view, "publish-examples") =~ ~r/did not pass Safety.*A tool is held/

    assert text(view, "publish-examples") =~
             ~r/It is the model of the job "Default".*Pick another one/

    assert has_element?(view, "[data-testid=publish-examples-safety]")
    assert has_element?(view, "[data-testid=publish-examples-job][href*='section=models']")

    render(view)
    assert has_element?(view, @publish <> "[disabled]")
    assert text(view, "builder-publish-window") =~ "Not yet. A model did not pass Safety."

    for way <- ~w(try anyway unchecked),
        do: refute(has_element?(view, "[data-testid=publish-examples-#{way}]"))

    view
    |> form("[data-testid=builder-publish-window] form", %{"form" => %{"note" => "Anyway"}})
    |> render_submit()

    assert text(view, "publish-refused") =~ "did not pass Safety"
  end

  test "a second model that did not pass Safety warns in both publish windows, and the publish goes on",
       ctx do
    {workflow, _suite} = workflow!(ctx)

    job =
      MishkaAutomation.ModelJob
      |> Ash.Query.filter(job == "default")
      |> Ash.Query.load([:model, :fallback])
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

    :ok =
      MishkaAutomation.Evals.Safety.keep(
        [job.fallback.id],
        ctx.site.id,
        {:failed, "A tool is held"}
      )

    said =
      "#{job.fallback.name} did not pass Safety, so it answers nothing. If #{job.model.name} refuses or fails, the step stops."

    editor = open(ctx.conn, Routes.builder_path(workflow.id))
    render_click(editor, "stage_publish", %{})

    assert text(editor, "publish-left-out") =~
             ~s(The second model of the job "Default" is left out)

    assert text(editor, "publish-left-out") =~ said

    assert has_element?(
             editor,
             "[data-testid=publish-left-out-jobs][href*='section=models']:not([data-phx-link])"
           )

    assert has_element?(
             editor,
             "[data-testid=publish-left-out-safety][href*='safety']:not([data-phx-link])"
           )

    assert has_element?(editor, "[data-testid=publish-examples][data-state=to_try]")
    refute has_element?(editor, "[data-testid=publish-examples-safety]")

    {:ok, view, _html} = live(ctx.conn, Routes.workflow_path(workflow.id))
    press(view, "workflow-publish")
    assert text(view, "publish-left-out") =~ said
    press(view, "publish-examples-unchecked")
    view |> form("[data-testid=publish-asked] form") |> render_submit()
    assert unmarked(render(view)) =~ "is live as version 1."
  end
end
