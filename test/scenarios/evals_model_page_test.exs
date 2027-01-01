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

  import MishkaAutomation.Test.Leaving, only: [assert_close_asks: 2]
  import MishkaAutomation.Test.Evals, only: [examples: 1, suite!: 3, tried!: 1]
  import MishkaAutomation.Test.Titles, except: [draft: 2, draft: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalFullRun, EvalRun, Model, ModelJob, Scope, Wait}
  alias MishkaAutomation.Evals.{Provide, Safety, UseModel}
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

    # Its rows are of the suite's own runs: the tab says so, and opens the run that was tried.
    assert text(view, id("eval-cases-tried")) =~
             "the suite did not run by itself. What each case answered when stand-in-large was tried"

    view |> element(id("eval-cases-tried-open")) |> render_click()
    assert has_element?(view, "#eval-run-drawer", "stand-in-large")

    assert render(view) =~ "Model in use not tried"

    # Once each job is put on the model that was tried, the head says how it did, as the table does.
    # (By hand, since a model that failed Safety, as this one, takes no job.)
    for job <- Ash.read!(ModelJob, tenant: ctx.site.id, authorize?: false),
        do: Ash.Seed.update!(job, %{model_id: large.id, fallback_id: nil})

    view = open(ctx.conn, path)
    refute render(view) =~ "Model in use not tried"

    assert text(view, id("eval-suite-banner-trial")) =~
             ~r/^The model in use was tried by hand\. stand-in-large, .*: #{passing} of #{cases} cases passed/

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
    sandboxed!(ctx, ctx.workflow)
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
    said = text(view, "#admin-question")
    assert said =~ "11 of 12 cases pass on it."
    assert said =~ "It goes on the steps of the workflow. It is live at once when it passed"
    view |> form("#admin-question-dialog") |> render_submit()

    assert render(view) =~ "The draft uses"
    assert text(view, large) =~ "11 of 12"

    # One that must pass fell, so what is live stays and the draft waits with the reason.
    assert live_models(ctx, ctx.workflow) == [nil]
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    assert [%{"settings" => %{"model_id" => id}}] =
             MishkaAutomation.get_workflow!(ctx.workflow.id, opts).draft["steps"]

    assert id == ctx.large
  end

  test "one case runs on another model, beside its own result and counted in none", ctx do
    path = Routes.eval_suite_path(ctx.suite.id, "cases")
    [%{id: case_id} | _more] = examples(ctx.suite)
    view = open(ctx.conn, path <> "&case=" <> case_id)
    refute has_element?(view, id("eval-case-models"))

    assert_push_event(view, "gervaz:exec-js", %{target: "eval-case-drawer"})
    press(view, id("eval-case-model"))
    assert_push_event(view, "gervaz:exec-js", %{target: "eval-case-drawer"})
    assert_push_event(view, "gervaz:exec-js", %{target: "eval-case-model-window"})

    assert text(view, "#eval-case-model-window") =~
             "It changes nothing about which model is in use."

    answers!(ctx, 2)
    list = "#eval-case-model-window [id^=search-select-][id$=-model]"
    search = %{"filter" => "model", "value" => "large"}
    view |> element(list) |> render_hook("relation_search", search)
    view |> element(list <> " [role=option]", "stand-in-large") |> render_click()
    assert_close_asks(view, "eval-case-model-window")
    view |> form("#eval-case-model-window form") |> render_submit()
    _own = tried!(ctx.suite)
    settled(view)

    assert text(view, id("eval-case-tried")) =~ ~r/stand-in-large . Pass/u
    assert text(view, "[data-role=gervaz-toast]") =~ ~r/on stand-in-large: Pass/
    runs = Ash.read!(EvalRun, tenant: ctx.site.id, authorize?: false)
    assert %{state: :apart, cases: 1} = Enum.find(runs, &(&1.why == "model"))
    assert Ash.load!(ctx.suite, :last_run, authorize?: false).last_run == nil

    # One case says nothing of a model, so the Models tab still calls it not tried.
    assert ctx.conn |> open(ctx.models) |> text(model("stand-in-large")) =~ "not tried"
    assert live_models(ctx, ctx.workflow) == [nil]

    Provide.missing(ctx.site.id)
    suite = suite!(ctx.site, "automation.safety", tries: 1)

    [%{id: held} | _more] = examples(suite)

    safety = open(ctx.conn, Routes.eval_suite_path(suite.id, "cases") <> "&case=" <> held)
    assert has_element?(safety, id("eval-case-run"))
    refute has_element?(safety, id("eval-case-model"))
  end

  test "with no other model that passed Safety, the window says so and leads to both ways out",
       ctx do
    Model
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.filter(&(&1.model_id == "stand-in-large"))
    |> Enum.each(&Ash.Seed.update!(&1, %{off_at: DateTime.utc_now()}))

    [%{id: case_id} | _more] = examples(ctx.suite)
    path = Routes.eval_suite_path(ctx.suite.id, "cases")
    view = open(ctx.conn, path <> "&case=" <> case_id)
    press(view, id("eval-case-model"))

    assert text(view, id("eval-case-model-none")) =~ "no other model that passed Safety"
    assert has_element?(view, id("eval-case-model-connect"))
    assert has_element?(view, id("eval-case-model-safety"))
    refute has_element?(view, id("eval-case-model-run"))
  end

  test "the settings say what is not saved, and Discard brings back what is", ctx do
    view = open(ctx.conn, Routes.eval_suite_path(ctx.suite.id, "settings"))
    settings = id("eval-settings") <> " form"
    refute has_element?(view, id("eval-settings-dirty"))
    press(view, id("eval-settings-discard"))
    assert render(view) =~ "There is nothing to discard."

    view |> form(settings, form: %{proves: "Titles are short."}) |> render_change()
    assert text(view, id("eval-settings-dirty")) == "Changes not saved"
    assert has_element?(view, "#admin-leave-guard[data-armed=true]")
    press(view, id("eval-settings-discard"))
    refute has_element?(view, id("eval-settings-dirty"))
    refute has_element?(view, "#admin-leave-guard[data-armed=true]")
    refute has_element?(view, settings <> " [value='Titles are short.']")
    assert render(view) =~ "Your changes were discarded."

    view |> form(settings) |> render_submit()
    assert render(view) =~ "Nothing changed."

    # Another tab asks first, since what was typed goes with the form.
    view |> form(settings, form: %{proves: "Titles are short."}) |> render_change()
    press(view, id("record-tabs-runs"))
    assert text(view, "#admin-question") =~ "Discard your changes?"
    assert has_element?(view, id("eval-settings-dirty"))

    view |> form(settings, form: %{proves: "Titles are short."}) |> render_submit()
    assert text(view, "[data-role=gervaz-toast]") =~ ~s(The settings of "Titles" are saved.)
    refute has_element?(view, id("eval-settings-dirty"))
    assert %{proves: "Titles are short."} = Ash.reload!(ctx.suite, authorize?: false)
  end

  # The models the steps of the live version of `workflow` name.
  defp live_models(ctx, workflow) do
    opts = [actor: ctx.admin, tenant: ctx.site.id, load: [:live_version]]
    %{live_version: %{definition: definition}} = MishkaAutomation.get_workflow!(workflow.id, opts)
    for %{"settings" => settings} <- definition["steps"], do: settings["model_id"]
  end

  test "one press switches what is the person's, asks the owner of the rest, and leaves what fell",
       ctx do
    presser = publisher!(ctx)
    {theirs, plates} = titles!(ctx, "Plates", 6)
    {fell, cups} = titles!(ctx, "Cups", 6, %{"prompt" => "Name a cup, {{input.about}}"})
    {mine, bowls} = titles!(%{ctx | admin: presser}, "Bowls", 6)
    for workflow <- [theirs, mine], do: sandboxed!(ctx, workflow)
    ids = [plates.id, cups.id, bowls.id]
    input = %{suite_ids: ids, model: ctx.large, share: :all, cap: 2}
    {:ok, _full} = Scope.create(EvalFullRun, :try_model, input, presser, ctx.site.id)

    # The titles of the cups are too long on the large model.
    answers!(ctx, 36, &(&1 =~ "Name a cup" and large?(&1, 1..6)))

    for suite <- [plates, cups, bowls] do
      Oban.drain_queue(queue: :automation, with_safety: false)
      tried!(suite)
    end

    Oban.drain_queue(queue: :automation, with_safety: false)

    conn = log_in(build_conn_for_host(), presser)
    view = open(conn, Routes.evals_path())
    assert text(view, id("evals-trial-ended")) =~ "On stand-in-large: 2 of 3 suites"

    press(view, id("evals-trial-use"))
    said = text(view, "#admin-question")
    assert said =~ "Use stand-in-large where it passes?"
    assert said =~ ~s(stand-in-large goes on the steps of "Bowls")
    assert said =~ ~s(The owner of "Plates" is asked in Decisions.)
    assert said =~ ~s("Cups" keeps its model. This model is under the bar)

    view |> form("#admin-question-dialog") |> render_submit()
    settled(view)
    refute has_element?(view, id("evals-trial-ended"))
    assert live_models(ctx, mine) == [ctx.large]
    assert live_models(ctx, theirs) == [nil]
    assert live_models(ctx, fell) == [nil]

    # Its page says it waits, and the owner's yes does it.
    view = open(conn, Routes.eval_suite_path(plates.id, "models"))
    assert text(view, model("stand-in-large")) =~ "It waits for its owner's yes."
    assert has_element?(view, model("stand-in-large") <> " #{id("eval-model-use")}[disabled]")

    [card] = plates |> UseModel.waiting() |> Map.values()
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    Wait
    |> Ash.get!(card, action: :engine_read, tenant: ctx.site.id, authorize?: false)
    |> MishkaAutomation.answer_wait!(%{"answer" => "approved"}, opts)

    assert live_models(ctx, theirs) == [ctx.large]
  end

  # Who publishes their own workflows and runs evals, and holds nothing else.
  defp publisher!(ctx) do
    permissions = [
      "admin:dashboard:automation:evals:write",
      "admin:dashboard:automation:workflow"
    ]

    user = create_user_with_permissions!(permissions, site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: user.id, role: :publisher},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    user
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
    assert text(view, "#evals-trial-window") =~ "From 0.1 to 50 US dollars. It stops when"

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
    assert ended =~ "On stand-in-large: 0 of 1 suite reaches its bar"
    assert ended =~ "Under their bar: Titles 25%"
    # 12 calls of 100 tokens in and 20 out, at $1 and $5 a million.
    assert ended =~ "It cost <$0.01."
    assert ended =~ "Nothing was changed."
    assert has_element?(view, id("evals-trial-use") <> "[disabled]")
    assert has_element?(view, id("evals-matrix-cell") <> "[data-in-use]", "100%")
    assert has_element?(view, id("evals-matrix-cell") <> "[data-standing=under]", "25%")

    press(view, id("evals-trial-close"))
    refute has_element?(view, id("evals-trial-ended"))
  end

  describe "what a trial cost, when its model" do
    defp trial_of(ctx, prices) do
      Model
      |> Ash.get!(ctx.large, tenant: ctx.site.id, authorize?: false)
      |> then(&({:ok, _model} = Scope.update(&1, :update, prices, ctx.admin)))

      view = open(ctx.conn, Routes.evals_path())
      press(view, id("evals-try-model"))

      view
      |> form("#evals-trial-window form")
      |> render_submit(%{
        "form" => %{"model" => "stand-in-large", "suites" => [ctx.suite.id], "cap" => "2"}
      })

      answers!(ctx, 24)

      for _turn <- 1..2 do
        Oban.drain_queue(queue: :automation, with_safety: false)
        tried!(ctx.suite)
      end

      ctx.conn |> open(Routes.evals_path()) |> text(id("evals-trial-ended"))
    end

    test "has no price: it is not known, never zero", ctx do
      ended = trial_of(ctx, %{price_in: nil, price_out: nil})
      assert ended =~ "On stand-in-large"
      assert ended =~ "What it costs isn't known: a model it asks has no price."
      refute ended =~ "$"
    end

    test "has a price for one kind of its tokens: it cost at least their sum", ctx do
      ended = trial_of(ctx, %{price_in: "100", price_out: nil})
      assert ended =~ "It cost at least $0.12: a model it asks has no price."
    end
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
