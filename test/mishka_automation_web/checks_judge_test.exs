# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksJudgeTest do
  @moduledoc """
  "Rules for a judge" on Checks and learning (#333) in a browser's shoes: a site's admin and a master who
  picked the site set the judge, its fallback and from when its word counts; the writer's own model is
  refused at its box; a reader changes nothing, and on All sites it is not drawn.
  """
  # A page test serves `localhost`, which the node caches.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Judge, only: [record!: 4, unread!: 4]

  alias MishkaAutomation.Evals.{Bench, JudgeRules}
  alias MishkaAutomation.ModelJob
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @card "[data-testid=checks-judge]"

  setup ctx do
    admin = person(ctx, ["admin:dashboard:automation:*"])

    %{models: models} =
      AI.provider!(AI.stand_in!(),
        actor: admin,
        tenant: ctx.site.id,
        models: ["writer", "careful", "spare"],
        job: "writing",
        fallback: false
      )

    %{admin: admin, models: Map.new(models, fn {name, model} -> {name, model.id} end)}
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp page(conn) do
    {:ok, view, _html} = live(conn, Routes.checks_path())
    settled(view)
  end

  defp change(view) do
    view |> element("[data-testid=checks-judge-change]") |> render_click()
    view
  end

  defp save(view, round, values) do
    view |> form("#checks-judge-form-#{round}-form", %{"form" => values}) |> render_submit()
    settled(view)
  end

  defp job(ctx),
    do:
      ModelJob
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.find(&(&1.job == "judge"))

  test "an admin sets the judge, a master of the site changes its rules, and both read them",
       ctx do
    view = page(as(ctx.admin))
    assert has_element?(view, "[data-testid=checks-judge-writer]", "writer")
    assert has_element?(view, "[data-testid=checks-judge-model]", "Not set")
    assert has_element?(view, @card, "Not checked yet, so it only warns.")

    view
    |> change()
    |> save(1, %{
      "judge" => ctx.models["careful"],
      "fallback" => ctx.models["spare"],
      "mark" => "90",
      "stops_from" => "85"
    })

    assert has_element?(view, "[data-testid=checks-judge-model]", "careful")
    assert JudgeRules.of(ctx.site.id) == %{mark: 0.9, stops_from: 85}
    assert %{model_id: model_id, fallback_id: fallback_id} = job(ctx)
    assert {model_id, fallback_id} == {ctx.models["careful"], ctx.models["spare"]}

    # The form opens again as it was saved, and "None" takes the fallback away.
    view = ctx.master_conn |> page() |> change()
    assert has_element?(view, "#checks-judge-form-1-form input[value='90']")
    save(view, 1, %{"judge" => ctx.models["spare"], "fallback" => "stop"})
    assert has_element?(view, "[data-testid=checks-judge-model]", "spare")
    assert %{fallback_id: nil} = job(ctx)
    assert %{mark: 0.9, stops_from: 85} = JudgeRules.of(ctx.site.id)
  end

  test "the writer's own model is refused at its box, and nothing is kept", ctx do
    view = ctx.admin |> as() |> page() |> change()
    save(view, 1, %{"judge" => ctx.models["writer"], "mark" => "60"})

    assert has_element?(view, "#checks-judge-form-1-form", "never")
    assert job(ctx) == nil
    assert JudgeRules.of(ctx.site.id) == %{mark: 0.8, stops_from: 80}
  end

  test "its word never counts from under 80 in 100", ctx do
    view = ctx.admin |> as() |> page() |> change()
    save(view, 1, %{"judge" => ctx.models["careful"], "stops_from" => "50"})
    assert job(ctx) == nil

    kept =
      MishkaAutomation.Settings.Store.put(ctx.admin, ctx.site.id, JudgeRules.key(), %{
        "stops_from" => 50,
        "mark" => 0.1
      })

    assert {:ok, _kept} = kept
    assert JudgeRules.of(ctx.site.id) == %{mark: 0.8, stops_from: 80}
  end

  test "who only reads the page sees the judge and has no button", ctx do
    view = ctx |> person(["admin:dashboard:automation:checks"]) |> as() |> page()
    assert has_element?(view, "[data-testid=checks-judge-writer]", "writer")
    refute has_element?(view, "[data-testid=checks-judge-change]")
    view |> with_target("div:has(> #judge)") |> render_click("judge_change", %{})
    refute has_element?(settled(view), "[data-testid=checks-judge-save]")
  end

  test "on All sites each site has its judge in a row, which a master changes there", ctx do
    other = create_site!()
    AdminSite.keep(ctx.master, AdminSite.all())
    view = page(ctx.master_conn)
    row = &"[data-testid=checks-judge-site][data-site='#{&1.id}']"
    assert has_element?(view, row.(ctx.site), "writer")
    assert has_element?(view, row.(other), "Not set")

    view |> element(row.(other) <> " [data-testid=checks-judge-change]") |> render_click()
    assert view |> settled() |> render() |> unmarked() =~ "Who judges on #{other.name}"
  end

  test "what it said of the marked answers is counted, and each it read otherwise stands with both sentences",
       ctx do
    AI.provider!(AI.stand_in!(),
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["careful-too"],
      job: "judge",
      fallback: false
    )

    record!(ctx.site.id, "It is kind", {16, 16}, {24, 25})
    record = &has_element?(&1, "[data-testid=checks-judge-read][data-state=#{&2}]", &3)
    view = page(as(ctx.admin))

    assert record.(
             view,
             "counts",
             words("It accepted 16 of 16 good answers and caught 24 of 25 bad ones.")
           )

    assert record.(view, "counts", "50 of each is a record you can rely on.")
    assert has_element?(view, "[data-testid=checks-judge-apart]", "Rude to the reader.")
    assert has_element?(view, "[data-testid=checks-judge-apart]", "It is kind enough.")

    # Who holds only this page reads the counts, not the answers nor their suite.
    reader = ctx |> person(["admin:dashboard:automation:checks"]) |> as() |> page()
    assert record.(reader, "counts", "It is kind")
    refute has_element?(reader, "[data-testid=checks-judge-apart]")
    refute has_element?(reader, "[data-testid=checks-judge-suite]")

    # A higher line asks for more, and the page says how much, with no reload.
    view |> change() |> save(1, %{"stops_from" => "90"})
    assert record.(view, "warns", words("With 1 miss it needs"))
  end

  test "answers the judge may not read are said with their number and why, not as none", ctx do
    AI.provider!(AI.stand_in!(),
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["careful-too"],
      job: "judge",
      fallback: false
    )

    unread!(ctx.site.id, "It is kind", 3, "It would grade its own work.")
    view = page(as(ctx.admin))
    read = "[data-testid=checks-judge-read][data-state=warns]"
    said = "It read none of the 3 answers your people marked for it. It would grade its own work."
    assert has_element?(view, read, words(said))
    refute has_element?(view, read, "It accepted")

    evals = "a[data-testid=checks-judge-mark][href='#{Routes.evals_path()}']"
    assert has_element?(view, evals, "Mark more answers")

    reader = ["admin:dashboard:automation:checks"]
    view = reader |> create_user_with_permissions!(site_id: ctx.site.id) |> as() |> page()
    assert has_element?(view, read, words(said))
    refute has_element?(view, "[data-testid=checks-judge-mark]")
  end

  test "a site's judge is its own", ctx do
    AI.provider!(AI.stand_in!(),
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["other"],
      job: "judge",
      fallback: false
    )

    assert %{judge: "other", writer: "writer", read: []} = Bench.of(ctx.site.id)
    assert %{judge: nil, writer: nil} = Bench.of(create_site!().id)
  end
end
