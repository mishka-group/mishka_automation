# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.CheckedStepTest do
  @moduledoc """
  An editor puts two checks on the writing step of "A URL to a draft blog post, with approval"
  (#336): the title has at most 60 letters, and every link of the text answers. The model writes a
  dead link, is told which one and in which paragraph, and writes it anew; only then the editor's
  card opens, and it says that both checks passed. One run and One workflow show the same. In the
  sandbox the same happens and nothing is held.
  """
  # The blog, the stand-in's provider and the net's stub are the node's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.UrlToDraft
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{StepCheck, Usage}
  alias MishkaAutomation.Test.{AI, BlogDesk, Judge, UrlToDraft}
  alias MishkaAutomationWeb.Routes

  @base "http://93.184.215.14"
  @dead ~s(<p>The blue mug is back.</p><p>Read <a href="#{@base}/gone">the news</a>.</p>)
  @right ~s(<p>The blue mug is back.</p><p>Read <a href="#{@base}/news/mugs">the news</a>.</p>)
  @checks [
    %{
      "check" => "rule.length",
      "options" => %{"path" => "output.title", "unit" => "letters", "most" => 60}
    },
    %{"check" => "text.links", "options" => %{"path" => "output.text"}}
  ]

  setup [:set_req_test_to_shared, :serve_localhost!]

  setup %{site: site} do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    %{admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    |> Map.merge(models!(site, admin))
  end

  # `tried` puts the steps before the card on "Run it for real" in the sandbox.
  defp checked!(ctx, tried \\ [], checks \\ @checks) do
    answers = %{"approver" => "user:" <> ctx.admin.id}

    workflow =
      MishkaAutomation.create_from_template!("url_to_draft", %{answers: answers}, opts(ctx))

    draft =
      update_in(
        workflow.draft,
        ["steps"],
        &Enum.map(&1, fn step -> step(step, tried, checks) end)
      )

    saved = MishkaAutomation.save_draft!(workflow, draft, opts(ctx))
    assert saved.draft_problems == []
    {:ok, published} = MishkaAutomation.publish_workflow(saved, %{}, opts(ctx))
    at_level!(published, 2)
  end

  defp step(%{"id" => id} = step, tried, checks) do
    step = if(id == "write", do: Map.put(step, "checks", checks), else: step)
    if id in tried, do: Map.put(step, "sandbox", %{"mode" => "run"}), else: step
  end

  defp net! do
    stub_net(fn conn ->
      case conn.request_path do
        "/gone" ->
          Plug.Conn.send_resp(conn, 404, "")

        _page ->
          Plug.Conn.send_resp(
            conn,
            200,
            "<html><body><h1>Blue mugs</h1><p>Back on Monday.</p></body></html>"
          )
      end
    end)
  end

  test "a dead link goes back to the model, and the editor's card says both checks passed", ctx do
    net!()
    facts!(ctx)
    writes!(ctx, @dead)
    writes!(ctx, @right)
    workflow = checked!(ctx)
    run = run!(ctx, workflow, UrlToDraft.url())

    _read = asked(ctx)
    {first, _system} = asked(ctx)
    refute first =~ "/gone"
    {second, _system} = asked(ctx)
    assert unmarked(second) =~ "paragraph 2: #{@base}/gone returns 404"

    assert %{purpose: :step, decision: decision} = card!(ctx, run)
    assert "2 checks passed" in Enum.map(decision["chips"], &unmarked/1)
    assert decision["look"]["text"] == @right

    conn = log_in(build_conn_for_host(), ctx.admin)
    {:ok, view, _html} = live(conn, Routes.run_path(run.id) <> "?step=write")
    render_async(view)

    assert has_element?(view, "[data-testid=run-checks]", words("2 of 2 checks passed"))
    assert has_element?(view, "[data-testid=run-checks] h3", ~r/ · round .?2/u)
    assert has_element?(view, "[data-testid=run-step-round]", ~r/round .?2/u)
    assert has_element?(view, "[data-check='text.links'][data-state=pass]")
    before = "[data-testid=run-checks-before] [data-check='text.links'][data-state=fail]"
    assert has_element?(view, before, words("#{@base}/gone returns 404"))
    held = "[data-testid=run-step-result][data-tone=warn]"
    assert has_element?(view, held, words("Held by its checks: Links resolve: "))

    {:ok, view, _html} = live(conn, Routes.workflow_path(workflow.id, "checks"))
    # The page reads the workflow, then its tab reads the rates.
    render_async(view)
    render_async(view)
    row = "[data-testid=checks-row][data-step=write]"
    assert has_element?(view, row, "Links resolve")
    assert has_element?(view, row <> " [data-testid=checks-rate]", words("75%"))
    view |> element(row) |> render_click()
    assert has_element?(view, "[data-testid=step-drawer-checks]", "60")

    {:ok, view, _html} = live(conn, Routes.workflow_path(workflow.id, "trust"))
    render_async(view)
    went = "answered 4 times in the last 30 days: 3 passed, 1 failed, 0 unknown"
    assert has_element?(view, "[data-testid=trust-step-checks]", words(went))

    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded
    assert [%{content: @right}] = BlogDesk.posts(ctx.site.id)
  end

  describe "a rule in a person's words" do
    @rule "It says nothing the page does not say"
    @failed "[data-check='judge.written'][data-state=fail]"
    @reads [
      %{"check" => "judge.written", "options" => %{"rule" => @rule}, "when_fails" => "ask"}
    ]

    setup ctx do
      judge = AI.stand_in!()

      AI.provider!(judge,
        actor: ctx.admin,
        tenant: ctx.site.id,
        models: ["judge-model"],
        prices: %{"judge-model" => {"1", "5"}},
        job: "judge",
        fallback: false
      )

      net!()
      facts!(ctx)
      writes!(ctx, "<p>The blue mug is back on Friday.</p>")
      said = %{verdict: "no", why: "Friday is not on the page.", words: "back on Friday"}
      AI.expect_call(judge, {:text, JSON.encode!(said), usage: %{in: 200, out: 20}})
      %{judge: judge}
    end

    test "a judge with no record writes down what it found, and its cost is the run's", ctx do
      run = run!(ctx, checked!(ctx, [], @reads), UrlToDraft.url())
      assert %{purpose: :step} = card!(ctx, run)

      assert [%{check: "judge.written", status: :fail, when_fails: :note, source: :judge} = row] =
               StepCheck |> Ash.read!(opts(ctx)) |> Enum.filter(&(&1.run_id == run.id))

      assert row.reason == "Friday is not on the page."
      assert Decimal.gt?(row.cost, 0)

      assert [%{kind: :model, run_id: run_id, cost: cost}] =
               Usage |> Ash.read!(opts(ctx)) |> Enum.filter(&(&1.model == "judge-model"))

      assert run_id == run.id and Decimal.equal?(cost, row.cost)

      %{body: body} = AI.assert_asked(ctx.judge)
      sent = JSON.encode!(body)
      for given <- [@rule, "Back on Monday.", "back on Friday"], do: assert(sent =~ given)
      refute sent =~ "stand-in"

      view = read_page(ctx, run)
      assert has_element?(view, @failed, words("Friday is not on the page."))
      assert has_element?(view, "[data-testid=run-check-warns]", "it does not hold the step")
    end

    test "a proven judge has a person asked, who lets it go on", ctx do
      Judge.record!(ctx.site.id, @rule, {16, 16}, {24, 25})
      run = run!(ctx, checked!(ctx, [], @reads), UrlToDraft.url())

      assert %{decision: %{"review" => "checks"} = decision} = card!(ctx, run)
      assert unmarked(decision["body"]) =~ "Friday is not on the page."
      assert BlogDesk.posts(ctx.site.id) == []

      # The person reads on the run's page what the judge found, and lets it go on there.
      view = read_page(ctx, run)
      assert has_element?(view, @failed, words("Friday is not on the page."))
      refute has_element?(view, "[data-testid=run-check-warns]")
      view |> element("[data-testid=run-approve]") |> render_click()
      render_async(view)
      drain()
      assert %{purpose: :step, decision: next} = card!(ctx, run)
      refute next["review"] == "checks"
    end

    defp read_page(ctx, run) do
      conn = log_in(build_conn_for_host(), ctx.admin)
      {:ok, view, _html} = live(conn, Routes.run_path(run.id) <> "?step=write")
      render_async(view)
      view
    end
  end

  test "the words of a person at Try again stand at the round they began", ctx do
    net!()
    facts!(ctx)
    for _round <- 1..3, do: writes!(ctx, @dead)
    writes!(ctx, @right)
    run = run!(ctx, checked!(ctx), UrlToDraft.url())
    assert %{decision: %{"review" => "checks"}} = card!(ctx, run)

    again = %{"answer" => "changes", "back_to" => "write", "note" => "Link the page of the shop."}
    run = answer!(ctx, run, again)
    conn = log_in(build_conn_for_host(), ctx.admin)
    {:ok, view, _html} = live(conn, Routes.run_path(run.id) <> "?step=write")
    render_async(view)

    said = "[data-testid=run-checks] > [data-testid=run-checks-words]"
    assert has_element?(view, said, "Sent back by a person:")
    assert view |> element(said) |> render() |> unmarked() =~ "Link the page of the shop."
    refute has_element?(view, "[data-testid=run-checks-before] [data-testid=run-checks-words]")
  end

  test "a step a person let go on says so, and the run finished with a warning wherever it is read",
       ctx do
    net!()
    facts!(ctx)
    for _round <- 1..3, do: writes!(ctx, @dead)
    workflow = checked!(ctx)
    run = run!(ctx, workflow, UrlToDraft.url())
    assert %{decision: %{"review" => "checks"}} = card!(ctx, run)

    run = answer!(ctx, run, %{"answer" => "approved"})
    run = answer!(ctx, run, %{"answer" => "approved"})
    assert run.state == :succeeded

    conn = log_in(build_conn_for_host(), ctx.admin)
    {:ok, view, _html} = live(conn, Routes.run_path(run.id))
    render_async(view)

    assert has_element?(view, "[data-testid=run-state]", "Finished with a warning")
    assert has_element?(view, "[data-testid=run-panel-title]", "Finished with a warning")
    left = words("went on with 1 check that did not pass.")
    assert has_element?(view, "[data-testid=run-ended-on]", left)
    let_on = "Went on, its checks still open"
    assert has_element?(view, "[data-testid=run-lane-step-write]", let_on)

    assert has_element?(
             view,
             "[data-testid=run-step-result][data-tone=warn]",
             words(let_on <> ": Links")
           )

    {:ok, view, _html} = live(conn, Routes.workflow_path(workflow.id))
    render_async(view)
    assert has_element?(view, "[data-testid=workflow-lane]", let_on)
    refute render(view) =~ "Held by its checks"
  end

  test "in the sandbox the step is fixed the same way, and what is left open holds nothing",
       ctx do
    net!()
    facts!(ctx)
    for _round <- 1..3, do: writes!(ctx, @dead)
    workflow = checked!(ctx, ["facts", "write"])

    run =
      start_run!(
        %{workflow_id: workflow.id, input: %{"url" => UrlToDraft.url()}, sandbox: true},
        opts(ctx)
      )

    drain()
    run = reload(ctx, run)
    assert run.data["checked"]["write"] == %{"open" => 1, "passed" => 1, "round" => 3}
    refute match?(%{purpose: :review}, card!(ctx, run))
    assert BlogDesk.posts(ctx.site.id) == []
  end
end
