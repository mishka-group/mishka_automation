# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.EvalsEverySitePageTest do
  @moduledoc """
  Evals for a master on All sites: every number, row, run and example with its site, the Site filter that
  narrows the page to one, a run of every suite and a trial that ask for the site in their window, and what
  is stopped or run on the row's own site. A site admin reaches none of it, by address or by event.
  """

  # `plug_in/2` rebuilds a node-wide event, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.{EvalFullRun, EvalRun, Scope}
  alias MishkaAutomation.Evals.{OnModel, Overview}
  alias MishkaAutomation.Test.ProbeEvals
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup ctx do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
    :ok = without_shipped!()

    other = automation_site(%{}).site
    here = played!(ctx.site, [true, false])
    there = played!(other, [true])
    AdminSite.keep(ctx.master, "all")

    %{
      other: other,
      here: here,
      there: there,
      admin: admin(ctx.site),
      other_admin: admin(other)
    }
  end

  defp admin(site),
    do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

  defp played!(site, goods) do
    suite = suite!(site, "probe.search")

    for {good, n} <- Enum.with_index(goods),
        do: example!(suite, "example #{n}", input: %{"good" => good}, expect: ["probe.says"])

    run!(suite)
    suite
  end

  defp open(person, path \\ Routes.evals_path()) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(path)
    settled(view)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp text(view, testid), do: view |> texts("[data-testid=#{testid}]") |> Enum.join(" ")
  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()
  defp row(suite), do: "[data-testid=evals-row][data-suite='#{suite.id}']"
  defp names(sites), do: sites |> Enum.map(&unmarked(&1.name)) |> Enum.sort()
  defp fresh(record), do: Ash.reload!(record, tenant: record.site_id, authorize?: false)

  defp fulls(site),
    do: Ash.read!(EvalFullRun, tenant: site.id, authorize?: false)

  defp pick(view, window, site) do
    list = window <> " [id^=search-select-][id$=-site_id]"
    search = %{"filter" => "site_id", "value" => unmarked(site.name)}
    view |> element(list) |> render_hook("relation_search", search)
    view |> element(list <> " [role=option]", unmarked(site.name)) |> render_click()
    settled(view)
  end

  # A whole trial of `suite` on the model "swift-one" of its own site, as its job leaves it.
  defp trial!(suite, passing) do
    row = tried_model!(suite.site_id)

    Ash.Seed.seed!(
      EvalRun,
      %{
        suite_id: suite.id,
        site_id: suite.site_id,
        why: "model",
        state: :apart,
        asked_for: %{"model" => row.id},
        started_at: DateTime.add(DateTime.utc_now(), -5),
        finished_at: DateTime.utc_now(),
        cases: 2,
        done: 2,
        passing: passing
      },
      tenant: suite.site_id
    )
  end

  defp tried_model!(site_id) do
    actor = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site_id)
    base = [actor: actor, tenant: site_id]
    generate = &(&1 |> MishkaAutomation.Dev.Generator.generate())

    provider =
      [
        name: "Swift",
        slug: "swift",
        kind: "openai_compatible",
        base_url: "https://ai.example.com"
      ]
      |> Kernel.++(base)
      |> MishkaAutomation.Dev.Generator.model_provider()
      |> generate.()

    [provider_id: provider.id, model_id: "swift-one", name: "swift-one", added_by_hand?: true]
    |> Kernel.++(base)
    |> MishkaAutomation.Dev.Generator.model()
    |> generate.()
  end

  describe "a master on All sites" do
    test "reads the newest full run of every site, each with its site, and opens one", ctx do
      full_run!(ctx.site, ctx.admin)
      theirs = full_run!(ctx.other, ctx.other_admin)
      view = open(ctx.master)

      assert text(view, "evals-tile-full") =~ unmarked(ctx.other.name)
      press(view, "evals-tile-full")

      assert Enum.sort(texts(view, "[data-testid=evals-fulls-site]")) ==
               names([ctx.site, ctx.other])

      view
      |> element(
        "[data-testid=evals-fulls-row][data-site='#{ctx.other.id}'] [data-testid=evals-fulls-open]"
      )
      |> render_click()

      assert text(view, "evals-full-passing") == "#{theirs.passing} of #{theirs.cases}"
      assert render(view) =~ ctx.other.name
    end

    test "narrows the page to one site, and back", ctx do
      view = open(ctx.master, Routes.evals_path() <> "?site=#{ctx.other.id}")
      assert has_element?(view, row(ctx.there))
      refute has_element?(view, row(ctx.here))
      assert text(view, "evals-tile-passing") =~ "1 of 1"

      view
      |> with_target("#evals-site")
      |> render_click("relation_select", %{"filter" => "site", "id" => "all"})

      view = settled(view)
      assert has_element?(view, row(ctx.here))
      assert text(view, "evals-tile-passing") =~ "2 of 3"
    end

    test "starts every suite of the site picked in the window, and stops it from its bar", ctx do
      view = open(ctx.master)
      press(view, "evals-run-all")
      window = "#evals-run-window"

      view |> form(window <> " form", %{}) |> render_submit()
      assert fulls(ctx.site) == [] and fulls(ctx.other) == []

      pick(view, window, ctx.other)
      view |> form(window <> " form", %{}) |> render_submit()
      assert [%{state: :running} = full] = fulls(ctx.other)
      assert fulls(ctx.site) == []

      view = settled(view)
      assert text(view, "evals-strip-site") == unmarked(ctx.other.name)
      press(view, "evals-stop-all")
      render_click(view, "question_confirm", %{})
      assert fresh(full).state == :stopped
    end

    test "sees what each site's suites gave on a model of one name", ctx do
      trial!(ctx.here, 1)
      trial!(ctx.there, 2)

      assert %{models: [%{name: "swift-one"}], rows: [_one, _two] = rows} =
               OnModel.matrix(ctx.master)

      assert Enum.sort(Enum.map(rows, & &1.suite.site.name)) ==
               Enum.sort([ctx.site.name, ctx.other.name])

      view = open(ctx.master)

      assert Enum.sort(texts(view, "[data-testid=evals-matrix-site]")) ==
               names([ctx.site, ctx.other])
    end

    test "runs a suite from its row on the row's site", ctx do
      view = open(ctx.master)
      view |> element(row(ctx.there) <> " [data-testid=evals-row-run]") |> render_click()
      drain!()
      runs = &Ash.count!(EvalRun, tenant: &1.id, authorize?: false)
      assert {runs.(ctx.other), runs.(ctx.site)} == {2, 1}
    end

    test "hears what another site's suite gave while the page is open", ctx do
      view = open(ctx.master)
      assert text(view, "evals-tile-passing") =~ "2 of 3"
      example!(ctx.there, "one more", input: %{"good" => true}, expect: ["probe.says"])

      :erlang.trace(view.pid, true, [:receive])
      run!(ctx.there)
      assert_receive {:trace, _view, :receive, :refresh_due}
      assert view |> settled() |> text("evals-tile-passing") =~ "3 of 4"
    end

    test "opens the list of the sites' suites by the address of a part", ctx do
      conn = build_conn_for_host() |> log_in(ctx.master)

      assert {:error, {:live_redirect, %{to: to}}} =
               live(conn, Routes.eval_suite_path("knowledge"))

      assert to =~ Routes.evals_path()
    end

    test "takes the same queries on two sites and on five", ctx do
      trial!(ctx.here, 1)
      trial!(ctx.there, 2)
      full_run!(ctx.site, ctx.admin)

      reads = fn ->
        %{rows: [_ | _]} = Overview.fulls(ctx.master)
        {Overview.trial(ctx.master), OnModel.matrix(ctx.master), Overview.numbers(ctx.master)}
      end

      {_read, on_two} = queries(reads)

      for _n <- 1..3 do
        %{site: site, admin: admin} = automation_site(%{})
        suite = played!(site, [true])
        trial!(suite, 1)
        full_run!(site, admin)
      end

      {{_trial, %{rows: rows}, _numbers}, on_five} = queries(reads)
      assert length(rows) == 5
      assert on_five == on_two
    end
  end

  describe "a site admin" do
    test "gets nothing of another site by address or by event", ctx do
      theirs = full_run!(ctx.other, ctx.other_admin)
      {:ok, going} = Scope.create(EvalFullRun, :start, %{}, ctx.other_admin, ctx.other.id)
      view = open(ctx.admin, Routes.evals_path() <> "?site=#{ctx.other.id}")

      assert has_element?(view, row(ctx.here))
      refute has_element?(view, row(ctx.there))
      refute has_element?(view, "#evals-site")
      refute render(view) =~ ctx.other.name

      for {event, params} <- [
            {"show_full", %{"id" => theirs.id}},
            {"show_fulls", %{}},
            {"stop_all", %{"id" => going.id}},
            {"stop_all_yes", %{"id" => going.id}}
          ],
          do: render_click(view, event, params)

      send(view.pid, {:site_picked, ctx.other.id})
      view = settled(view)
      refute render(view) =~ ctx.other.name
      refute has_element?(view, row(ctx.there))
      assert fresh(going).state == :running
    end

    test "is refused the reads of every site", ctx do
      for action <- [:master_newest, :master_newest_trial],
          tenant <- [nil, ctx.site.id, ctx.other.id] do
        query = Ash.Query.for_read(EvalFullRun, action, %{}, actor: ctx.admin, tenant: tenant)
        assert {:error, _refused} = Ash.read(query)
      end

      assert Overview.fulls(ctx.admin) == %{rows: [], more?: false}
    end
  end

  test "a master with another site picked sees and stops that site's alone", ctx do
    AdminSite.keep(ctx.master, ctx.other.id)
    view = open(ctx.master)
    assert has_element?(view, row(ctx.there))
    refute has_element?(view, row(ctx.here))
    refute has_element?(view, "#evals-site")
  end
end
