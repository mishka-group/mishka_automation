# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.NightNoticeTest do
  @moduledoc """
  Who hears of a night that fell (`MishkaAutomation.Evals.NightNotice`): the owner of the workflow of its
  own suite, the site's owners of a part nobody owns, both when the site says so, each once; and what is
  no news stays quiet.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}

  require Ash.Query

  alias MishkaAutomation.{EvalFullRun, EvalRun, EvalSuite}
  alias MishkaAutomation.Evals.{Night, NightNotice}
  alias MishkaAutomation.Test.{ProbeEvals, Titles}

  setup :automation_site

  setup ctx do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)

    lena = create_user_with_permissions!([], site_id: ctx.site.id)
    project = create_project!(opts(ctx))

    workflow =
      [name: "Titles", project_id: project.id, draft: Titles.draft("Titles")]
      |> Keyword.merge(opts(ctx))
      |> create_workflow!()
      |> Ash.Seed.update!(%{owner_id: lena.id})

    %{
      lena: lena,
      titles: workflow_suite!(workflow, ctx.admin),
      search: suite!(ctx.site, "probe.search")
    }
  end

  defp tell!(ctx, who) do
    {:ok, _kept} = Night.put(ctx.admin, ctx.site.id, %{on?: true, hour: 2, tell: who})
    :ok
  end

  # A night of `ran`, a run a suite with what is given of it.
  defp night!(ctx, ran) do
    full =
      seed!(ctx, EvalFullRun, %{
        why: "night",
        state: :done,
        suite_ids: for({suite, _run} <- ran, do: suite.id)
      })

    for {suite, run} <- ran do
      given = %{
        why: "night",
        state: :done,
        cases: 12,
        passing: 12,
        passed: true,
        finished_at: DateTime.utc_now()
      }

      seed!(
        ctx,
        EvalRun,
        given |> Map.merge(run) |> Map.merge(%{suite_id: suite.id, full_run_id: full.id})
      )
    end

    :ok = NightNotice.tell(full)
  end

  defp seed!(ctx, resource, input),
    do: Ash.Seed.seed!(resource, Map.put(input, :site_id, ctx.site.id), tenant: ctx.site.id)

  defp heard(user, ctx) do
    MishkaCmsCore.Notify.Notification
    |> Ash.Query.filter(user_id == ^user.id and type == ^NightNotice.type())
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    |> Enum.map(&{unmarked(&1.body), &1.link})
  end

  @worse %{worse: 2, passing: 10}

  test "the owner of a workflow hears of its suite, the site's owner of a part nobody owns",
       ctx do
    night!(ctx, [{ctx.titles, @worse}, {ctx.search, @worse}])

    assert [{"Titles: 2 got worse, 10 of 12 pass.", link}] = heard(ctx.lena, ctx)
    assert link =~ ctx.titles.id
    assert [{body, link}] = heard(ctx.admin, ctx)
    assert body =~ ": 2 got worse, 10 of 12 pass."
    refute body =~ "Titles"
    assert link =~ ctx.search.id
  end

  test "the site's owner alone, or both and each once", ctx do
    tell!(ctx, :site)
    night!(ctx, [{ctx.titles, @worse}])
    assert heard(ctx.lena, ctx) == []
    assert [_first] = heard(ctx.admin, ctx)

    tell!(ctx, :both)
    night!(ctx, [{ctx.titles, @worse}, {ctx.search, @worse}])
    assert [_own] = heard(ctx.lena, ctx)
    assert [_first, {body, link}] = heard(ctx.admin, ctx)
    assert body =~ "Titles: 2 got worse"
    assert link =~ "failing"

    # The admin owns the workflow now, and is told once.
    ctx.titles
    |> Ash.load!(:workflow, authorize?: false)
    |> Map.fetch!(:workflow)
    |> Ash.Seed.update!(%{owner_id: ctx.admin.id})

    night!(ctx, [{ctx.titles, @worse}])
    assert length(heard(ctx.admin, ctx)) == 3
    assert length(heard(ctx.lena, ctx)) == 1
  end

  test "a night that held, a bar missed as before and a known reason are no news", ctx do
    night!(ctx, [{ctx.titles, %{}}, {ctx.search, %{}}])
    assert heard(ctx.lena, ctx) == []

    low = %{passed: false, passing: 5}
    night!(ctx, [{ctx.titles, low}])
    assert [{"Titles: under its bar, 5 of 12 pass.", _link}] = heard(ctx.lena, ctx)

    before = newest(ctx)
    night!(ctx, [{ctx.titles, Map.put(low, :against_id, before.id)}])
    assert length(heard(ctx.lena, ctx)) == 1

    off = %{state: :failed, passed: nil, failure: "No model is on."}
    night!(ctx, [{ctx.titles, off}])
    assert [_first, {"Titles: it could not run. No model is on.", _link}] = heard(ctx.lena, ctx)
    night!(ctx, [{ctx.titles, off}])
    assert length(heard(ctx.lena, ctx)) == 2
  end

  test "the night's own job tells it", ctx do
    suite = suite!(ctx.site, "probe.once", runs_on: :always)
    example!(suite, "one", input: %{"good" => false}, expect: ["probe.says"])

    EvalFullRun
    |> Ash.Changeset.for_create(:night, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.create!()

    for _turn <- 1..2 do
      Oban.drain_queue(queue: :automation, with_safety: false)
      drain!()
    end

    Oban.drain_queue(queue: :automation, with_safety: false)
    assert [{body, _link}] = heard(ctx.admin, ctx)
    assert body =~ "under its bar, 0 of 1 pass."
  end

  defp newest(ctx) do
    EvalSuite
    |> Ash.get!(ctx.titles.id, tenant: ctx.site.id, load: :last_run, authorize?: false)
    |> Map.fetch!(:last_run)
  end
end
