# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.OverviewTest do
  @moduledoc """
  What the Evals page reads (#329): the suites a site should have and how they are made, its table
  in each view, the numbers at the top, each as the person may read them, and how many queries that
  takes on a small and on a big site.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.{EvalCase, EvalRun, EvalSuite, Scope}
  alias MishkaAutomation.Evals.{Overview, Provide}
  alias MishkaAutomation.Test.ProbeEvals

  @evals "admin:dashboard:automation:evals"

  setup :automation_site

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
    without_shipped!()
  end

  defp rows(user, args \\ %{}) do
    opts = Overview.reader(user)

    EvalSuite
    |> Ash.Query.for_read(:overview, args, opts)
    |> Ash.read!(opts ++ [page: [limit: 60]])
    |> Map.fetch!(:results)
  end

  defp page(user), do: {rows(user), Overview.numbers(user), Overview.full(user)}

  defp names(rows), do: Enum.map(rows, & &1.shown_name)

  defp played!(suite, goods) do
    for {good, n} <- Enum.with_index(goods),
        do: example!(suite, "example #{n}", input: %{"good" => good}, expect: ["probe.says"])

    run!(suite)
  end

  test "each installed subject has its suite once, whatever how often it is read", ctx do
    assert [_one | _more] = Provide.missing(ctx.site.id)
    assert Provide.missing(ctx.site.id) == []

    rows = rows(ctx.admin)
    assert Enum.uniq(names(rows)) == names(rows)
    assert "Knowledge search" in names(rows)
    assert Enum.all?(rows, &(&1.last_run == nil and &1.cases_count == 0))
  end

  test "the views keep their suites, and the counts are the rows each one shows", ctx do
    suite = suite!(ctx.site, "probe.search")
    run = played!(suite, [true, true, false])
    assert run.state == :done
    _made = Provide.missing(ctx.site.id)

    numbers = Overview.numbers(ctx.admin)

    for {view, count} <- numbers.views,
        do: assert(length(rows(ctx.admin, %{view: view})) == count, "#{view}")

    assert numbers.views.failing == 1
    assert [%{id: id, last_run: %{under_bar: true}}] = rows(ctx.admin, %{view: :failing})
    assert id == suite.id
    assert %{passing: 2, counted: 3, worse: 0, broke: []} = numbers
    assert numbers.cases.all == 3
    assert numbers.cases.hand == 3
  end

  test "a suite under its bar or one that got worse stands first, then the made, then the parts",
       ctx do
    _made = Provide.missing(ctx.site.id)
    once = suite!(ctx.site, "probe.once")
    played!(once, [true, true])

    {:ok, _made} =
      Scope.create(
        EvalSuite,
        :make,
        %{name: "Mine", proves: "It works.", subject: "probe.search"},
        ctx.admin,
        ctx.site.id
      )

    assert ["Mine" | _parts] = names(rows(ctx.admin))

    run = once |> last_run() |> Ecto.Changeset.change(worse: 1) |> repo().update!()
    assert ["Probe once", "Mine" | _parts] = names(rows(ctx.admin))

    run |> Ecto.Changeset.change(worse: 0, passing: 0) |> repo().update!()
    assert ["Probe once", "Mine" | _parts] = names(rows(ctx.admin))
  end

  test "an example that broke since is counted, and listed with what the check said", ctx do
    suite = suite!(ctx.site, "probe.search")
    played!(suite, [true, true])
    ProbeEvals.play(fn _example -> {:ok, %{data: %{good: false}}} end)
    run!(suite)

    assert %{worse: 2, worse_suites: 1, broke: [one, _two]} = Overview.numbers(ctx.admin)
    assert %{result: %{change: :broke, verdicts: [_ | _]}, suite: %{id: id}} = one
    assert id == suite.id
  end

  test "a suite whose newest run could not run stands first, not checked, and is in no share",
       ctx do
    suite = suite!(ctx.site, "probe.search")
    played!(suite, [true, true])
    assert %{passing: 2, counted: 2} = Overview.numbers(ctx.admin)

    ProbeEvals.play(fn _example -> {:stop, "The provider is down."} end)
    assert %{state: :failed} = run!(suite)

    assert [%{could_not: "The provider is down."} = first | _rest] = rows(ctx.admin)
    assert first.id == suite.id

    assert %{share: "Not checked", line: "could not run", tone: :mute} =
             MishkaAutomationWeb.Evals.Words.passing(first)

    assert %{passing: 0, counted: 0} = Overview.numbers(ctx.admin)

    ProbeEvals.reset()
    run!(suite)
    assert %{could_not: nil} = Enum.find(rows(ctx.admin), &(&1.id == suite.id))
    assert %{passing: 2, counted: 2} = Overview.numbers(ctx.admin)
  end

  test "a suite with no example left says so, and is in no share", ctx do
    suite = suite!(ctx.site, "probe.search")
    played!(suite, [true, false])
    assert %{passing: 1, counted: 2} = Overview.numbers(ctx.admin)

    for kase <- examples(suite), do: :ok = Scope.destroy(kase, :remove, ctx.admin)

    assert %{passing: 0, counted: 0} = Overview.numbers(ctx.admin)
    row = Enum.find(rows(ctx.admin), &(&1.id == suite.id))
    assert %{share: "n/a", tone: :mute} = MishkaAutomationWeb.Evals.Words.passing(row)
  end

  test "a suite whose run could not run has no case once they are removed, and leads no list",
       ctx do
    suite = suite!(ctx.site, "probe.search")
    played!(suite, [true])
    ProbeEvals.play(fn _example -> {:stop, "The provider is down."} end)
    assert %{state: :failed} = run!(suite)

    row = fn ->
      ctx.admin
      |> rows()
      |> Enum.find(&(&1.id == suite.id))
      |> Ash.load!(:place, tenant: ctx.site.id, authorize?: false)
    end

    assert %{place: -1, could_not: "The provider is down."} = row.()

    for kase <- examples(suite), do: :ok = Scope.destroy(kase, :remove, ctx.admin)

    assert %{could_not: nil, cases_count: 0, place: place} = empty = row.()
    assert place > -1
    assert %{share: "n/a", tone: :mute} = MishkaAutomationWeb.Evals.Words.passing(empty)
  end

  test "Evals alone sees no row and no number of Knowledge", ctx do
    _made = Provide.missing(ctx.site.id)
    person = create_user_with_permissions!([@evals], site_id: ctx.site.id)
    refute "Knowledge search" in names(rows(person))
    assert "Knowledge search" in names(rows(ctx.admin))
    assert Overview.numbers(person).views.parts == length(rows(person))
  end

  test "a master on All sites reads every site's, a site admin their own", ctx do
    other = automation_site(%{})
    for site <- [ctx.site, other.site], do: played!(suite!(site, "probe.search"), [true])

    master = create_user_with_permissions!(["admin:dashboard:*"])
    all = Overview.numbers(master)
    assert all.passing == 2
    assert Overview.numbers(ctx.admin).passing == 1

    sites = master |> rows(%{search: "probe"}) |> Enum.map(& &1.site_id) |> Enum.sort()
    assert sites == Enum.sort([ctx.site.id, other.site.id])
    assert Overview.full(master) == nil
  end

  test "it takes the same queries for one suite and for two hundred", ctx do
    suite = suite!(ctx.site, "probe.search")
    played!(suite, [true])
    {_read, few} = queries(fn -> page(ctx.admin) end)

    now = DateTime.utc_now()

    made =
      for n <- 1..200,
          do: %{
            site_id: ctx.site.id,
            subject: "probe.search",
            part: :tools,
            kind: :made,
            name: "Made #{n}"
          }

    suites = Ash.Seed.seed!(EvalSuite, made, tenant: ctx.site.id)

    of_each =
      for suite <- suites,
          do: %{
            site_id: ctx.site.id,
            suite_id: suite.id,
            name: "one",
            input: %{},
            expect: [],
            origin: :hand
          }

    Ash.Seed.seed!(EvalCase, of_each, tenant: ctx.site.id)

    Ash.Seed.seed!(
      EvalRun,
      for(
        suite <- suites,
        do: %{
          site_id: ctx.site.id,
          suite_id: suite.id,
          why: "hand",
          state: :done,
          cases: 10,
          passing: 9,
          finished_at: now
        }
      ),
      tenant: ctx.site.id
    )

    {{rows, numbers, _full}, many} = queries(fn -> page(ctx.admin) end)
    assert length(rows) == 60
    assert numbers.counted == 2001

    assert length(few) <= 13
    assert many == few
  end

  defp repo, do: Application.fetch_env!(:mishka_cms_core, :repo)
end
