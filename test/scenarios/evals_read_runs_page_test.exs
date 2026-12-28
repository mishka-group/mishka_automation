# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsReadRunsPageTest do
  @moduledoc """
  "Read your runs" on a workflow's eval suite by hand (#331): two runs of "A URL to a draft blog post,
  with approval" read in the drawer without their private details, one kept as good and one as not good
  with what was wrong, the check offered for it, a refused card whose reason is filled in already, and
  the examples in the suite. As a site admin, and as a master.

  The page serves `localhost`, so this module runs on its own
  (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]

  import MishkaAutomation.Test.Evals,
    only: [examples: 1, workflow_suite!: 2]

  import MishkaAutomation.Test.UrlToDraft
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Test.{BlogDesk, Leaving}
  alias MishkaAutomationWeb.Routes

  @long "Mugs in blue, green and red are back in our shop since Monday"

  setup :set_req_test_to_shared

  setup ctx do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    ctx =
      ctx
      |> Map.merge(%{admin: admin, project: create_project!(actor: admin, tenant: ctx.site.id)})
      |> Map.merge(models!(ctx.site, admin, %{}))

    workflow = made!(ctx)
    suite = workflow_suite!(workflow, admin)

    Map.merge(ctx, %{
      workflow: workflow,
      suite: suite,
      conn: log_in(build_conn_for_host(), admin),
      path: Routes.eval_suite_path(suite.id)
    })
  end

  defp ran!(ctx, title, reason) do
    page!("<html><body><h1>Mugs</h1><p>Ask desk@shop.co.</p></body></html>")
    facts!(ctx)
    writes!(ctx, "<p>Write to desk@shop.co for one.</p>", title)

    answer!(ctx, run!(ctx, ctx.workflow), %{
      "answer" => "rejected",
      "reason_kind" => reason,
      "note" => "The title is too long"
    })
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp body(view), do: view |> element("[data-testid=eval-read-body]") |> render() |> unmarked()

  defp said_wrong!(view, values) do
    press(view, "eval-read-not-good")

    view
    |> element("[data-testid=eval-read-form] form")
    |> render_submit(%{"form" => Map.merge(%{"mark" => "not_good"}, values)})
  end

  test "two runs are read and marked, and what was wrong becomes a check", ctx do
    ran!(ctx, @long, "not_now")
    ran!(ctx, "Mugs are back", "not_now")

    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    assert body(view) =~ "Mugs are back"
    assert body(view) =~ "Write to [email] for one."
    refute render(view) =~ "desk@shop.co"
    refute body(view) =~ "tokens_in"

    press(view, "eval-read-good")
    assert body(view) =~ @long
    said_wrong!(view, %{"kind" => "__new", "problem" => "The title is too long"})
    assert has_element?(view, "[data-testid=eval-read-over]")

    press(view, "eval-read-done")
    assert view |> element("#eval-check-window") |> render() |> unmarked() =~ "at most 13 letters"

    view
    |> element("#eval-check-window form")
    |> render_submit(%{"form" => %{"pick" => "0"}})

    refute has_element?(view, "#eval-check-window form")

    assert [2, 2] = for(kase <- examples(ctx.suite), do: length(kase.expect))
  end

  test "no kind is picked before the person does, and the last window counts none after it",
       ctx do
    ran!(ctx, @long, "not_now")
    ran!(ctx, "Mugs are back", "not_now")

    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    said_wrong!(view, %{"kind" => "__new", "problem" => "The price is missing"})

    said_wrong!(view, %{})
    assert view |> element("[data-testid=eval-read-form]") |> render() =~ "Pick what was wrong"
    refute has_element?(view, "[data-testid=eval-read-form] input[name$='[kind]'][checked]")
    refute has_element?(view, "[data-testid=eval-read-form] input[name$='[problem]']")

    view
    |> element("[data-testid=eval-read-form] form")
    |> render_change(%{"form" => %{"mark" => "not_good", "kind" => "__new"}})

    view
    |> element("[data-testid=eval-read-form] form")
    |> render_submit(%{
      "form" => %{"mark" => "not_good", "kind" => "__new", "problem" => "Too long"}
    })

    press(view, "eval-read-done")
    assert check_window(view) =~ "1 more kind after this"
    view |> element("#eval-check-window form") |> render_submit(%{"form" => %{"pick" => "none"}})
    refute check_window(view) =~ "false"
    refute check_window(view) =~ "after this"
  end

  test "a problem left without a check is offered again, and its rule is the person's own", ctx do
    ran!(ctx, "Red mugs", "not_now")

    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    said_wrong!(view, %{"kind" => "__new", "problem" => "It mentions flowers"})

    # The page is left before "Done for now", and no run waits any more.
    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    press(view, "eval-read-check")
    wrong = "You called this wrong: \"It mentions flowers\"."
    assert view |> check_window() |> unmarked() =~ wrong
    window = "#eval-check-window form"
    typed = view |> element(window) |> render() |> LazyHTML.from_fragment()
    assert typed |> LazyHTML.query("textarea") |> LazyHTML.text() |> String.trim() == ""

    take = fn rule ->
      view |> element(window) |> render_submit(%{"form" => %{"pick" => "words", "words" => rule}})
    end

    take.("it mentions flowers.")
    assert check_window(view) =~ "Write what a good answer does."
    assert [[]] = Enum.map(examples(ctx.suite), &judged/1)

    take.("It names no flower")
    refute has_element?(view, window)

    assert [[%{"rule" => "It names no flower", "problem" => "It mentions flowers"}]] =
             Enum.map(examples(ctx.suite), &judged/1)

    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    refute has_element?(view, "[data-testid=eval-read-check]")
  end

  defp judged(kase),
    do: for(%{"check" => "judge.written", "options" => options} <- kase.expect, do: options)

  defp check_window(view) do
    view
    |> element("#eval-check-window")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  test "Escape and Back ask over a typed mark and a typed check, and a save asks nothing", ctx do
    ran!(ctx, @long, "not_now")
    wrong = %{"mark" => "not_good", "kind" => "__new", "problem" => "It mentions flowers"}
    mark_form = "[data-testid=eval-read-form] form"
    back = Routes.overview_path()

    type = fn view, form, values ->
      view |> element(form) |> render_change(%{"form" => values})
      assert Leaving.armed?(view)
    end

    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    press(view, "eval-read-not-good")
    refute Leaving.armed?(view)

    # "Back" of the form itself puts it away, and nothing typed is left to ask for.
    type.(view, mark_form, wrong)
    press(view, "eval-read-back")
    refute Leaving.armed?(view)

    press(view, "eval-read-not-good")
    type.(view, mark_form, wrong)
    Leaving.assert_close_asks(view, "eval-read-drawer")
    Leaving.assert_window_held(view, back, mark_form)

    press(view, "eval-suite-read")
    press(view, "eval-read-not-good")
    type.(view, mark_form, wrong)
    view |> element(mark_form) |> render_submit(%{"form" => wrong})
    refute Leaving.armed?(view)

    press(view, "eval-read-done")
    check_form = "#eval-check-window form"
    refute Leaving.armed?(view)
    type.(view, check_form, %{"pick" => "words", "words" => "It names no flower"})
    press(view, "eval-check-later")
    assert Leaving.asks?(view)
    render_click(view, "question_cancel", %{})
    Leaving.assert_close_asks(view, "eval-check-window")
    Leaving.assert_window_held(view, back, check_form)

    view = open(ctx.conn, ctx.path)
    press(view, "eval-suite-read")
    press(view, "eval-read-check")
    given = %{"pick" => "words", "words" => "It names no flower"}
    type.(view, check_form, given)
    view |> element(check_form) |> render_submit(%{"form" => given})
    refute has_element?(view, check_form)
    refute Leaving.armed?(view)
  end

  test "a refused card's reason is filled in, and a run can be left out", ctx do
    ran!(ctx, @long, "wrong")
    ran!(ctx, "Cups", "should_not")

    view = open(ctx.conn, ctx.path <> "?show=wait")
    assert render(view) =~ "Wait for you"
    assert has_element?(view, "[data-testid=eval-candidate][data-why=rejected]")

    press(view, "eval-cases-read")
    press(view, "eval-read-not-good")

    assert view |> element("[data-testid=eval-read-form]") |> render() =~ "The title is too long"
    press(view, "eval-read-back")
    press(view, "eval-read-skip")
    assert body(view) =~ @long
    press(view, "eval-read-cannot-tell")
    assert examples(ctx.suite) == []
  end

  test "a master reads another site's runs, and a workflow that never ran offers its template's",
       ctx do
    master = create_user_with_permissions!(["*"], site_id: nil)
    view = open(log_in(build_conn_for_host(), master), ctx.path)

    press(view, "eval-suite-read")
    assert has_element?(view, "[data-testid=eval-read-sandbox]")
    press(view, "eval-read-template")
    assert length(examples(ctx.suite)) == 5

    ran!(ctx, "Cups", "wrong")
    render_async(view)
    view = open(log_in(build_conn_for_host(), master), ctx.path <> "?show=wait")
    press(view, "eval-cases-read")
    press(view, "eval-read-good")
    assert length(examples(ctx.suite)) == 6
  end
end
