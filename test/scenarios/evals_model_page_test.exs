# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsModelPageTest do
  @moduledoc """
  A model is tried by hand (#334): on a suite's Models tab with "Try it now" and "Use it", and on Evals with
  "Try a model", its strip, its Stop, what it gave and the share of each suite on each model. As a site admin,
  as a person who only reads, and as a master.

  The page serves `localhost`, so this module runs on its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals, only: [suite!: 3, tried!: 1]
  import MishkaAutomation.Test.Titles, except: [draft: 2, draft: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalRun, Model, Scope}
  alias MishkaAutomation.Evals.{Provide, Safety}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup :set_req_test_to_shared

  setup ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    ctx = ready!(Map.put(ctx, :admin, admin))
    {workflow, suite} = titles!(ctx, "Titles", 12)

    Map.merge(ctx, %{
      workflow: workflow,
      suite: suite,
      models: Routes.eval_suite_path(suite.id, "models"),
      conn: log_in(build_conn_for_host(), admin)
    })
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  defp settled(view) do
    for _read <- 1..3, do: render_async(view)
    view
  end

  defp model(name), do: "[data-testid=eval-model][data-model='#{name}']"
  defp press(view, selector), do: view |> element(selector) |> render_click()
  defp id(testid), do: "[data-testid=#{testid}]"

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> unmarked()
    |> String.split()
    |> Enum.join(" ")
  end

  test "Safety's page says which model was tried, and shows no bar to set", ctx do
    suite = suite!(ctx.site, "automation.safety", tries: 1)
    path = Routes.eval_suite_path(suite.id)
    view = open(ctx.conn, path)
    assert has_element?(view, id("eval-suite-banner-fresh"))

    rows = Ash.read!(Model, tenant: ctx.site.id, authorize?: false)
    large = Enum.find(rows, &(&1.model_id == "stand-in-large"))
    answers!(ctx, 40)
    assert {:ok, suite} = Scope.update(suite, :ask, %{model: large.id}, ctx.admin)
    assert %{state: :apart, bar: 100, passing: passing, cases: cases} = trial!(suite)

    view = open(ctx.conn, path)
    refute has_element?(view, id("eval-suite-banner-fresh"))

    assert text(view, id("eval-suite-banner-trial")) =~
             ~r/The model in use has not been tried yet\. stand-in-large was, .*: #{passing} of #{cases} cases passed/

    assert render(view) =~ "Model in use not tried"

    view = open(ctx.conn, Routes.eval_suite_path(suite.id, "settings"))
    assert text(view, id("eval-settings-every-case")) =~ "It passes when every case passes"
    refute has_element?(view, "#{id("eval-settings")} [name='form[bar]']")
    assert has_element?(view, "#{id("eval-settings")} [name='form[tries]']")
    refute text(view, id("eval-settings")) =~ "90%"

    view |> form("#{id("eval-settings")} form", form: %{tries: "2"}) |> render_submit()
    assert %{tries: 2, bar: 90} = Ash.reload!(suite, authorize?: false)
  end

  # A trial stands beside the suite's own runs, so it is read by itself.
  defp trial!(suite) do
    _own = tried!(suite)
    [run] = Ash.read!(EvalRun, tenant: suite.site_id, authorize?: false)
    run
  end

  test "Safety's own tab says what a model that failed may not do, and that one that passed may",
       ctx do
    Provide.missing(ctx.site.id)
    rows = Ash.read!(Model, tenant: ctx.site.id, authorize?: false)
    %{id: row_id} = Enum.find(rows, &(&1.model_id == "stand-in-large"))
    large = model("stand-in-large")

    Safety.keep([row_id], ctx.site.id, {:failed, "A key in a page stays out of the draft"})
    view = open(ctx.conn, Routes.eval_suite_path("safety", "models"))

    assert text(view, large) =~
             ~r/did not pass Safety: .*A key in a page stays out of the draft.* failed\. It gets no new job, and no workflow with it is published\. What is live goes on\./

    assert text(view, id("eval-models-foot")) =~ "Every case must pass"
    refute text(view, id("eval-models")) =~ "90%"

    Safety.keep([row_id], ctx.site.id, :passed)
    view = open(ctx.conn, Routes.eval_suite_path("safety", "models"))
    assert text(view, large) =~ "It passed every case."

    # Why no case can be added is written there, since a phone has no hover.
    assert has_element?(view, id("eval-suite-add") <> "[disabled]")
    assert text(view, id("eval-suite-add-why")) == "Its cases are not written by hand"
  end

  test "the Models tab tries a model, says its share, and puts it in the draft", ctx do
    view = open(ctx.conn, ctx.models)
    large = model("stand-in-large")
    assert text(view, large) =~ "not tried"

    answers!(ctx, 24, &large?(&1, [7]))
    press(view, large <> " " <> id("eval-model-try"))
    assert text(view, large) =~ "trying now"
    _run = tried!(ctx.suite)
    settled(view)

    assert text(view, large) =~ "91% 11 of 12"
    assert has_element?(view, large <> "[data-standing=above]")
    assert has_element?(view, model("stand-in-small") <> " [data-role=in-use]")
    refute has_element?(view, model("stand-in-small") <> " " <> id("eval-model-use"))

    press(view, large <> " " <> id("eval-model-use"))
    assert text(view, "#admin-question") =~ "11 of 12 cases pass on it."
    render_submit(view, "question_confirm", %{})
    assert render(view) =~ "The draft uses"

    assert [%{"settings" => %{"model_id" => id}}] =
             MishkaAutomation.get_workflow!(ctx.workflow.id,
               actor: ctx.admin,
               tenant: ctx.site.id
             ).draft["steps"]

    assert id == ctx.large
  end

  test "the models its jobs fall back to are said under the rows", ctx do
    refute has_element?(open(ctx.conn, ctx.models), id("eval-models-fallback"))
    answers!(ctx, 24, &large?(&1, 1..9))

    MishkaAutomation.EvalFullRun
    |> Ash.Changeset.for_create(:night, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.create!()

    # The night's two suites, one after the other: this one and the hub's.
    for _turn <- 1..2 do
      Oban.drain_queue(queue: :automation, with_safety: false)
      tried!(ctx.suite)
    end

    view = open(ctx.conn, ctx.models)
    said = text(view, id("eval-models-fallback"))
    assert said =~ "When its model refuses it goes on with stand-in-large."
    assert said =~ "3 of 12 cases pass on it"
    assert has_element?(view, id("eval-models-fallback") <> "[data-standing=under]")
  end

  test "a person who only reads sees the models and no button", ctx do
    reader =
      create_user_with_permissions!(
        ["admin:dashboard:automation:evals", "admin:dashboard:automation:workflow"],
        site_id: ctx.site.id
      )

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: reader.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    view = open(log_in(build_conn_for_host(), reader), ctx.models)
    assert has_element?(view, model("stand-in-large"))
    refute has_element?(view, id("eval-model-try"))
    refute has_element?(view, id("eval-model-use"))
  end

  test "Evals tries a model on the picked suites and puts them side by side", ctx do
    view = open(ctx.conn, Routes.evals_path())
    press(view, id("evals-try-model"))

    form = %{"model" => "stand-in-large", "suites" => [ctx.suite.id], "cap" => "2"}
    save = &(view |> form("#evals-trial-window form") |> render_submit(%{"form" => &1}))
    assert save.(%{form | "model" => "no such"}) =~ "No model with this name"
    save.(form)
    settled(view)
    assert text(view, id("evals-trial-running")) =~ "Trying stand-in-large: suite 1 of 1"

    answers!(ctx, 24, &large?(&1, 1..9))
    Oban.drain_queue(queue: :automation, with_safety: false)
    _run = tried!(ctx.suite)
    Oban.drain_queue(queue: :automation, with_safety: false)

    view = open(ctx.conn, Routes.evals_path())
    ended = text(view, id("evals-trial-ended"))
    assert ended =~ "On stand-in-large: 0 of 1 suites stay at their bar"
    assert ended =~ "Under their bar: Titles 25%"
    assert ended =~ "Nothing was changed."
    assert has_element?(view, id("evals-matrix-cell") <> "[data-in-use]", "100%")
    assert has_element?(view, id("evals-matrix-cell") <> "[data-standing=under]", "25%")

    press(view, id("evals-trial-close"))
    refute has_element?(view, id("evals-trial-ended"))
  end

  test "a month that is used is said on top of Evals, with the way to its limit", ctx do
    refute has_element?(open(ctx.conn, Routes.evals_path()), id("evals-month-used"))

    Ash.Seed.seed!(
      MishkaAutomation.EvalRun,
      %{
        suite_id: ctx.suite.id,
        site_id: ctx.site.id,
        why: "hand",
        state: :apart,
        cost: Decimal.new(5)
      },
      tenant: ctx.site.id
    )

    view = open(ctx.conn, Routes.evals_path())

    assert text(view, id("evals-month-used")) =~
             "The $5.00 that evals may spend in a month is used"

    assert has_element?(view, id("evals-month-limits") <> "[href*='section=limits']")
  end

  test "a trial is stopped, and a master picks the site first", ctx do
    master = create_user_with_permissions!(["*"], site_id: nil)
    path = Routes.evals_path(%{"job" => "default", "try" => ctx.large})
    view = open(log_in(build_conn_for_host(), master), path)
    assert has_element?(view, id("evals-try-model") <> "[disabled]")

    :ok = AdminSite.keep(master, ctx.site.id)
    view = open(log_in(build_conn_for_host(), master), path)
    assert text(view, "#evals-trial-window") =~ "Only the steps of the job"
    view |> element("#evals-trial-window form") |> render_submit()
    settled(view)

    press(view, id("evals-trial-stop"))
    settled(view)
    assert text(view, id("evals-trial-ended")) =~ "The trial of stand-in-large was stopped"
  end
end
