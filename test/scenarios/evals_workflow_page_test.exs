# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsWorkflowPageTest do
  @moduledoc """
  The owner of "A URL to a draft blog post, with approval" proves its AI steps by hand (#330): from
  the workflow's Checks and evals tab to its suite, a case typed in the workflow's own start form with
  its rules, a run that says before it starts what it may cost, each try in the case's drawer, that case
  run again, its page fetched again, and the tab with the result. The model is the stand-in.

  The page serves `localhost`, which the node caches, so this module runs on its own
  (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals, only: [workflow_suite!: 2, tried!: 1, without_shipped!: 0]
  import MishkaAutomation.Test.UrlToDraft, only: [made!: 1, models!: 3]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalCase, Evals}
  alias MishkaAutomation.Evals.{FullRuns, Overview}
  alias MishkaAutomation.Test.{AI, BlogDesk}
  alias MishkaAutomationWeb.Routes

  @url "http://93.184.215.14/news/mugs"
  @page "<html><head><title>Blue mugs are back</title></head><body><h1>Blue mugs are back</h1><p>In stock again.</p></body></html>"

  setup :set_req_test_to_shared

  setup ctx do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: ctx.site.id
      )

    prices = %{"stand-in-small" => {"1", "5"}, "stand-in-large" => {"1", "5"}}
    models = models!(ctx.site, admin, prices)
    project = create_project!(actor: admin, tenant: ctx.site.id)
    ctx = ctx |> Map.merge(%{admin: admin, project: project}) |> Map.merge(models)
    test = self()

    MishkaAutomation.Test.Case.stub_net(fn conn ->
      send(test, {:fetched, conn.request_path})
      Plug.Conn.send_resp(conn, 200, @page)
    end)

    workflow = made!(ctx)
    conn = log_in(build_conn_for_host(), admin)
    Map.merge(ctx, %{workflow: workflow, conn: conn})
  end

  @rules %{
    "0" => %{"rule" => "holds", "path" => "steps.write.output.title", "value" => "Blue mugs"},
    "1" => %{
      "rule" => "words_most",
      "path" => "steps.write.output.title",
      "value" => "8",
      "soft" => "true"
    }
  }

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map_join(
      " ",
      &(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" "))
    )
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp answers!(ctx, count, title) do
    for _call <- 1..count//1 do
      AI.expect_call(
        ctx.stand_in,
        {:by,
         fn body ->
           if String.contains?(JSON.encode!(body), "last_draft"),
             do: {:text, JSON.encode!(%{title: title, text: "<p>They are back.</p>"})},
             else: {:text, JSON.encode!(%{title: title, points: ["In stock"], language: "en"})}
         end}
      )
    end
  end

  defp add!(view, name, rules) do
    press(view, "eval-suite-add")

    view
    |> element("#eval-case-window form")
    |> render_submit(%{
      "form" => %{
        "name" => name,
        "typed" => "form",
        "input" => %{"url" => @url},
        "rules" => rules,
        "held" => "false"
      }
    })
  end

  defp mugs!(ctx) do
    suite = workflow_suite!(ctx.workflow, ctx.admin)
    view = open(ctx.conn, Routes.eval_suite_path(suite.id))
    add!(view, "The mugs", @rules)
    [kase] = MishkaAutomation.Test.Evals.examples(suite)
    render_async(view)
    {suite, kase, view}
  end

  defp ran!(ctx, suite, view) do
    answers!(ctx, 6, "Blue mugs are back")
    press(view, "eval-suite-run")
    tried!(suite)
  end

  test "the owner adds a case, and a rule that says too little is refused by its number", ctx do
    suite = workflow_suite!(ctx.workflow, ctx.admin)
    tab = open(ctx.conn, Routes.workflow_path(ctx.workflow.id, "checks"))
    assert text(tab, "[data-testid=checks-suite-sub]") =~ "No case yet"
    refute has_element?(tab, "[data-testid=checks-run-suite]")

    assert has_element?(
             tab,
             ~s([data-testid=checks-open-suite][href="#{Routes.eval_suite_path(suite.id)}"])
           )

    view = open(ctx.conn, Routes.eval_suite_path(suite.id))

    assert has_element?(
             view,
             ~s([data-testid=eval-suite-workflow][href="#{Routes.workflow_path(ctx.workflow.id, "checks")}"])
           )

    refute has_element?(view, "[data-testid=eval-suite-at-most]")

    # A rule that says too little is refused in words, by its number.
    add!(view, "The mugs", %{"0" => %{"rule" => "holds", "path" => "steps.write.output.title"}})
    assert text(view, "#eval-case-window") =~ "Rule 1: write the texts, one a line."

    # The reader is moved to the refused rules, whose reason stands above their first box.
    assert has_element?(view, "#eval-case-window [phx-mounted*='-field-rules']")
    assert has_element?(view, "#eval-case-window [id$='-field-rules'] div[class*='order-1']")

    add!(view, "The mugs", @rules)

    assert [%{name: "The mugs", input: %{"start" => %{"url" => @url}}} = kase] =
             Ash.read!(EvalCase, tenant: ctx.site.id, authorize?: false)
             |> Enum.filter(&(&1.suite_id == suite.id))

    assert [
             %{"check" => "rule.holds", "must" => true, "options" => %{"texts" => ["Blue mugs"]}},
             %{
               "check" => "rule.length",
               "must" => false,
               "options" => %{"most" => 8, "unit" => "words"}
             }
           ] = kase.expect

    render_async(view)
    assert text(view, "[data-testid=eval-suite-at-most]") =~ ~r/^A run costs at most \$0\.\d+$/
  end

  test "a run tries the case three times, and its drawer shows each try", ctx do
    {suite, kase, view} = mugs!(ctx)

    # Three tries: the page is read once and kept.
    ran!(ctx, suite, view)
    assert_received {:fetched, "/news/mugs"}
    refute_received {:fetched, _path}

    # The page that was open all along reads the case's new result, with no reload.
    render_async(view)
    assert has_element?(view, "[data-testid=eval-case][data-state=pass]")

    view = open(ctx.conn, Routes.eval_suite_path(suite.id) <> "?case=" <> kase.id)
    assert text(view, "[data-testid=eval-suite-pill]") == "1 of 1 pass"

    assert text(view, "[data-testid=eval-suite-banner-passed]") =~
             ~r/It took .+ and cost <?\$0\.\d+/

    drawer = "[data-testid=eval-case-drawer-body]"
    assert text(view, "#{drawer} [data-testid=eval-case-input]") =~ @url
    assert has_element?(view, "#{drawer} [data-testid=eval-case-try][data-status=pass]", "Try")
    assert text(view, drawer) =~ "title has at most 8 words."
    assert text(view, drawer) =~ "Try 3"
    assert text(view, drawer) =~ "would accept it"
    assert text(view, "[data-testid=eval-case-history]") =~ "1 passed"
    assert has_element?(view, "[data-testid=eval-case-kept]")
  end

  test "one case is fetched again and run by itself, and the suite's own result stays", ctx do
    {suite, kase, view} = mugs!(ctx)
    ran!(ctx, suite, view)
    assert_received {:fetched, "/news/mugs"}
    drawer = "[data-testid=eval-case-drawer-body]"

    view = open(ctx.conn, Routes.eval_suite_path(suite.id) <> "?case=" <> kase.id)
    press(view, "eval-case-fetch")
    refute has_element?(view, "[data-testid=eval-case-kept]")

    answers!(ctx, 6, "Mugs are back")
    press(view, "eval-case-run")
    tried!(suite)
    assert_received {:fetched, "/news/mugs"}

    view = open(ctx.conn, Routes.eval_suite_path(suite.id) <> "?case=" <> kase.id)
    assert text(view, "[data-testid=eval-suite-pill]") == "1 of 1 pass"
    assert has_element?(view, "#{drawer} [data-testid=eval-case-try][data-status=fail]")
    assert text(view, drawer) =~ ~r/does not hold "Blue mugs"/

    runs = open(ctx.conn, Routes.eval_suite_path(suite.id, "runs"))
    assert text(runs, "[data-testid=eval-run]") =~ "One case: it does not pass"
    assert text(runs, "[data-testid=eval-run]") =~ ~r/1 of 1 pass.*\$0\.\d+/

    tab = open(ctx.conn, Routes.workflow_path(ctx.workflow.id, "checks"))
    assert text(tab, "[data-testid=checks-suite-sub]") =~ "1 of 1 pass. Last run:"
    since = "One case was run by itself since, and does not pass."
    assert text(tab, "[data-testid=checks-suite-sub]") =~ since
    assert text(view, "[data-testid=eval-suite-banner-passed]") =~ since
    assert has_element?(tab, "[data-testid=checks-case][data-state=fail]", "The mugs")

    assert BlogDesk.posts(ctx.site.id) == []
  end

  test "a run at the suite's cap says how many cases ran, and is no pass", ctx do
    {suite, _kase, view} = mugs!(ctx)
    one = Evals.at_most(suite)
    add!(view, "The mugs again", @rules)

    MishkaAutomation.configure_eval_suite!(suite, %{cap: one},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    ran!(ctx, suite, view)
    view = open(ctx.conn, Routes.eval_suite_path(suite.id))
    assert text(view, "[data-testid^=eval-suite-banner]") =~ "It ran 1 of 2. The cap was reached."
    refute has_element?(view, "[data-testid=eval-suite-banner-passed]")
  end

  test "the tab of an archived workflow rests its run button with the words of the suite's page",
       ctx do
    {suite, _kase, _view} = mugs!(ctx)
    MishkaAutomation.archive_workflow!(ctx.workflow, actor: ctx.admin, tenant: ctx.site.id)
    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    why = ~s([title="#{MishkaAutomationWeb.Evals.Words.cannot(%{rests?: true})}"] )
    page = open(ctx.conn, Routes.eval_suite_path(suite.id))
    assert has_element?(page, why <> "[data-testid=eval-suite-run][disabled]")

    for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
      tab = open(conn, Routes.workflow_path(ctx.workflow.id, "checks"))
      assert has_element?(tab, why <> "[data-testid=checks-run-suite][disabled]")
      tab |> with_target("[data-testid=workflow-checks]") |> render_click("run_suite", %{})
      assert unmarked(render(tab)) =~ "Its workflow is archived. Restore the workflow to run"
    end
  end

  test "the suite of an archived workflow rests, and comes back with it", ctx do
    without_shipped!()
    {suite, kase, _view} = mugs!(ctx)
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    row = ~s([data-testid=evals-row][data-suite="#{suite.id}"])
    assert has_element?(open(ctx.conn, Routes.evals_path()), row)
    assert %{suites: 1, cases: 1} = FullRuns.count(ctx.admin, ctx.site.id)

    archived = MishkaAutomation.archive_workflow!(ctx.workflow, opts)

    refute has_element?(open(ctx.conn, Routes.evals_path()), row)
    assert %{suites: 0, cases: 0} = FullRuns.count(ctx.admin, ctx.site.id)
    assert FullRuns.suites(:night, ctx.site.id) == []
    assert %{cases: %{all: 0}, views: %{workflows: 0}} = Overview.numbers(ctx.admin)

    page = open(ctx.conn, Routes.eval_suite_path(suite.id))
    assert text(page, "[data-testid=eval-suite-banner-unready]") =~ "Its workflow is archived"
    assert has_element?(page, "[data-testid=eval-suite-run][disabled]")

    assert page |> element("[data-testid=eval-suite-remedy]") |> render() =~
             Routes.workflow_path(ctx.workflow.id)

    for button <- ["eval-suite-add", "eval-suite-read"],
        do: refute(has_element?(page, "[data-testid=#{button}]"))

    render_hook(page, "eval_add", %{})
    refute has_element?(page, "#eval-case-window form")

    given = %{suite_id: suite.id, name: "Late", input: kase.input, expect: kase.expect}

    for actor <- [ctx.admin, create_user_with_permissions!(["*"])] do
      assert {:error, refused} =
               MishkaAutomation.Scope.create(EvalCase, :add, given, actor, ctx.site.id)

      assert Exception.message(refused) =~ "Restore the workflow to add or change its cases."
    end

    assert {:error, refused} = MishkaAutomation.ask_eval_run(suite, opts)
    assert Exception.message(refused) =~ "Its workflow is archived."

    MishkaAutomation.unarchive_workflow!(archived, opts)
    assert has_element?(open(ctx.conn, Routes.evals_path()), row)
    assert %{suites: 1, cases: 1} = FullRuns.count(ctx.admin, ctx.site.id)

    refute has_element?(
             open(ctx.conn, Routes.eval_suite_path(suite.id)),
             "[data-testid=eval-suite-run][disabled]"
           )

    assert has_element?(
             open(ctx.conn, Routes.eval_suite_path(suite.id)),
             "[data-testid=eval-suite-add]"
           )
  end

  test "what a person typed comes back in the form that edits it", ctx do
    suite = workflow_suite!(ctx.workflow, ctx.admin)
    view = open(ctx.conn, Routes.eval_suite_path(suite.id))

    add!(view, "The mugs", %{
      "0" => %{
        "rule" => "one_of",
        "path" => "steps.write.output.title",
        "value" => "Mugs\nBlue mugs"
      },
      "1" => %{"rule" => "acts", "path" => "steps.write"}
    })

    [kase] = suite |> MishkaAutomation.Test.Evals.examples()
    view = open(ctx.conn, Routes.eval_suite_path(suite.id) <> "?case=" <> kase.id)
    press(view, "eval-case-edit")

    form = "#eval-case-window form"
    assert has_element?(view, ~s(#{form} input[name="form[name]"][value="The mugs"]))
    assert has_element?(view, ~s(#{form} input[name="form[input][url]"][value="#{@url}"]))
    assert text(view, "#{form} textarea") =~ "Mugs Blue mugs"

    view |> element(form) |> render_submit(%{"form" => %{"name" => "Mugs, again"}})
    [edited] = suite |> MishkaAutomation.Test.Evals.examples()
    assert edited.name == "Mugs, again"
    assert edited.expect == kase.expect
    assert edited.input == kase.input
  end

  test "rules for a judge are written one a line, warn until it is proven, and come back", ctx do
    suite = workflow_suite!(ctx.workflow, ctx.admin)
    view = open(ctx.conn, Routes.eval_suite_path(suite.id))
    press(view, "eval-suite-add")
    form = "#eval-case-window form"

    judged =
      &%{"name" => "The mugs", "input" => %{"url" => @url}, "grader" => "judge", "judged" => &1}

    refute has_element?(view, "#{form} textarea[name='form[judged]']")
    view |> element(form) |> render_change(%{"form" => %{"grader" => "judge"}})
    assert has_element?(view, "#{form} textarea[name='form[judged]']")

    assert text(view, form) =~
             "A new rule only warns. It counts once the judge is \"proven\" on it"

    assert text(view, form) =~ "\"no result\": neither a pass nor a fail"
    refute has_element?(view, "#{form} [name='form[judged_must]']")

    view |> element(form) |> render_submit(%{"form" => judged.(" ")})
    assert text(view, form) =~ "Write the rules for the judge, one a line."

    nine = Enum.map_join(1..9, "\n", &"Rule #{&1}")
    view |> element(form) |> render_submit(%{"form" => judged.(nine)})
    assert text(view, form) =~ "A judge reads at most 8 rules of one case."

    # A case with rules for the judge alone needs no row of its own.
    view
    |> element(form)
    |> render_submit(%{"form" => judged.("It is kind\n\nIt is kind\nIt is short")})

    [kase] = MishkaAutomation.Test.Evals.examples(suite)

    assert [
             %{
               "check" => "judge.written",
               "must" => false,
               "options" => %{"rule" => "It is kind"}
             },
             %{
               "check" => "judge.written",
               "must" => false,
               "options" => %{"rule" => "It is short"}
             }
           ] = kase.expect

    # Without a judge the form says so; with one, what its record still needs.
    edit = fn ->
      view = open(ctx.conn, Routes.eval_suite_path(suite.id) <> "?case=" <> kase.id)
      press(view, "eval-case-edit")
      view
    end

    assert text(edit.(), form) =~ "The site has no judge that answers."

    AI.provider!(AI.stand_in!(),
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["judge-model"],
      job: "judge",
      fallback: false
    )

    view = edit.()
    assert text(view, "#{form} textarea[name='form[judged]']") == "It is kind It is short"

    assert text(view, form) =~
             "It needs at least 16 good and 16 bad marked answers; you have 0 and 0."

    view |> element(form) |> render_submit(%{"form" => %{"grader" => "rule", "rules" => @rules}})
    [kase] = MishkaAutomation.Test.Evals.examples(suite)
    assert Enum.map(kase.expect, & &1["check"]) == ["rule.holds", "rule.length"]
  end

  test "a verifier opens the links of what a step wrote, decides, and comes back to be edited",
       ctx do
    suite = workflow_suite!(ctx.workflow, ctx.admin)
    view = open(ctx.conn, Routes.eval_suite_path(suite.id))
    press(view, "eval-suite-add")
    form = "#eval-case-window form"

    links = fn rows ->
      %{
        "name" => "The mugs",
        "input" => %{"url" => @url},
        "grader" => "verifier",
        "verified" => rows
      }
    end

    refute has_element?(view, "#{form} [name^='form[verified]']")
    view |> element(form) |> render_change(%{"form" => %{"grader" => "verifier"}})
    assert has_element?(view, "#{form} [name^='form[verified]']")

    # What verifies a receipt has nothing to read in a try, so it is not one of the choices.
    assert text(view, form) =~ "Links resolve"
    refute text(view, form) =~ "Receipt"

    view
    |> element(form)
    |> render_submit(%{"form" => links.(%{"0" => %{"check" => "text.links"}})})

    assert text(view, form) =~ "Verifier 1: say what it looks at."

    rows = %{"0" => %{"check" => "text.links", "path" => "steps.write.output.text"}}
    view |> element(form) |> render_submit(%{"form" => links.(rows)})
    [kase] = MishkaAutomation.Test.Evals.examples(suite)
    options = %{"path" => "steps.write.output.text"}
    assert [%{"check" => "text.links", "must" => true, "options" => ^options}] = kase.expect

    # It is tried: the link of the draft is opened, and the case fails when it leads nowhere.
    MishkaAutomation.Test.Case.stub_net(fn conn ->
      if conn.request_path == "/gone",
        do: Plug.Conn.send_resp(conn, 404, ""),
        else: Plug.Conn.send_resp(conn, 200, @page)
    end)

    for _call <- 1..6 do
      AI.expect_call(
        ctx.stand_in,
        {:by,
         fn body ->
           if String.contains?(JSON.encode!(body), "last_draft"),
             do:
               {:text,
                JSON.encode!(%{
                  title: "Blue mugs are back",
                  text: ~s(<p>See <a href="http://93.184.215.14/gone">them</a>.</p>)
                })},
             else: {:text, JSON.encode!(%{title: "Mugs", points: ["In stock"], language: "en"})}
         end}
      )
    end

    render_async(view)
    press(view, "eval-suite-run")
    tried!(suite)
    view = open(ctx.conn, Routes.eval_suite_path(suite.id) <> "?case=" <> kase.id)
    assert text(view, "[data-testid=eval-case-drawer-body]") =~ "1 link leads nowhere."
    assert text(view, "[data-testid=eval-case-drawer-body]") =~ "Verifier"

    press(view, "eval-case-edit")
    assert has_element?(view, "#{form} [name='form[verified][0][check]']")
    view |> element(form) |> render_submit(%{"form" => %{"grader" => "rule", "rules" => @rules}})
    [kase] = MishkaAutomation.Test.Evals.examples(suite)
    assert Enum.map(kase.expect, & &1["check"]) == ["rule.holds", "rule.length"]
  end

  test "the cases go out as a file and come back in another workflow's suite", ctx do
    from = workflow_suite!(ctx.workflow, ctx.admin)
    view = open(ctx.conn, Routes.eval_suite_path(from.id))
    add!(view, "The mugs", %{"0" => %{"rule" => "acts", "path" => "steps.write"}})

    view = open(ctx.conn, Routes.eval_suite_path(from.id, "settings"))

    assert has_element?(
             view,
             ~s([data-testid=eval-cases-export][href="#{Routes.eval_cases_path(from.id)}"])
           )

    render_click(view, "eval_cases_exported", %{})
    assert text(view, "[data-role=gervaz-toast]") =~ "The file with 1 case is ready."

    file = ctx.conn |> get(Routes.eval_cases_path(from.id)) |> response(200)
    assert %{"cases" => [%{"name" => "The mugs"}]} = JSON.decode!(file)

    to = ctx |> made!() |> workflow_suite!(ctx.admin)
    view = open(ctx.conn, Routes.eval_suite_path(to.id, "settings"))
    refute has_element?(view, "[data-testid=eval-cases-export]")

    import_file!(view, "mugs")
    assert text(view, "#eval-import-window") =~ "This is not a file of eval cases."
    import_file!(view, file)
    refute has_element?(view, "#eval-import-window form")

    assert [%{name: "The mugs", expect: expect}] = MishkaAutomation.Test.Evals.examples(to)
    assert [%{expect: ^expect}] = MishkaAutomation.Test.Evals.examples(from)
  end

  defp import_file!(view, content) do
    press(view, "eval-cases-import")
    form = "#eval-import-window form"

    [name] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(form <> " input[type=file]")
      |> LazyHTML.attribute("name")

    view
    |> file_input(form, String.to_existing_atom(name), [
      %{name: "cases.json", content: content, type: "application/json"}
    ])
    |> render_upload("cases.json")

    view |> element(form) |> render_submit(%{"form" => %{"replace" => "false"}})
  end
end
