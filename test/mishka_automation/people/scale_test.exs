# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.ScaleTest do
  @moduledoc """
  The benchmark of who may answer a card at the size of a busy site: 1,000 people (about 5% full
  admins of Automation, 30% members across 10 projects, 10% holding a wildcard permission) and
  2,000 open cards (70% asking a role, 15% a person, 10% a permission, 5% level cards), beside
  8,000 answered ones a site keeps as its history. After `ANALYZE` and the merge of the `asked`
  index's pending entries (what autovacuum does to a live table) it times, 20 times each, the
  reads a page makes: all of People when it opens, a page of People rows with their counts,
  the numbers at the top of People with the "Waiting on people" panel
  (`MishkaAutomation.People.Tiles.compute/1`), one person's page, the Decisions deck of a plain
  member and of a full admin, and the check of an answer. Excluded by default; run it alone:

      mix test test/mishka_automation/people/scale_test.exs --include scale

  `PEOPLE_SCALE_PEOPLE`, `PEOPLE_SCALE_CARDS` and `PEOPLE_SCALE_ANSWERED` change the sizes. It prints p50 and p95 of each
  read with its queries. What it asserts does not move with how busy the machine is: how many
  queries the rows, the numbers and the member's deck make, and how many pages of the database
  each of them touches (`EXPLAIN (ANALYZE, BUFFERS)`), which is the same for the same rows and
  plan.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.People.{Roster, Tiles}
  alias MishkaAutomation.Repo
  alias MishkaAutomation.Resources.Validations.MayAnswer
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index, as: Decisions
  alias MishkaAutomationWeb.People.Page
  alias MishkaCmsCore.Accounts.{Permission, User, UserPermission}

  @moduletag :scale
  @moduletag timeout: :infinity
  @people "PEOPLE_SCALE_PEOPLE" |> System.get_env("1000") |> String.to_integer()
  @cards "PEOPLE_SCALE_CARDS" |> System.get_env("2000") |> String.to_integer()
  @answered "PEOPLE_SCALE_ANSWERED" |> System.get_env("8000") |> String.to_integer()
  @times 20
  @roles [:viewer, :runner, :editor, :publisher]
  @wildcards ["admin:dashboard:*", "admin:dashboard:automation:decisions:*", "admin:*"]

  setup do
    :rand.seed(:exsss, {1, 2, 3})
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    projects =
      for n <- 1..10 do
        project =
          Ash.Seed.seed!(MishkaAutomation.Project, %{
            site_id: site.id,
            name: "P#{n}",
            slug: "p#{n}"
          })

        workflow =
          Ash.Seed.seed!(MishkaAutomation.Workflow, %{
            site_id: site.id,
            project_id: project.id,
            name: "W#{n}"
          })

        run =
          Ash.Seed.seed!(MishkaAutomation.Run, %{
            site_id: site.id,
            workflow_id: workflow.id,
            number: n,
            state: :waiting
          })

        %{project: project.id, workflow: workflow.id, run: run.id}
      end

    people = people!(site.id, projects)
    open = cards!(site.id, projects, people, @cards, :open)
    cards!(site.id, projects, people, @answered, :answered)

    member =
      create_user_with_permissions!(["admin:dashboard:automation:decision"], site_id: site.id)

    for %{project: project} <- Enum.take(projects, 3) do
      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: site.id,
        project_id: project,
        user_id: member.id,
        role: :editor,
        may_answer: true
      })
    end

    member = Ash.load!(member, [permissions: [:name]], authorize?: false, tenant: nil)
    mine = Enum.map(Enum.take(projects, 3), & &1.run)
    card = Enum.find(open, &(&1.asked == ["role:editor"] and &1.run_id in mine))

    Repo.query!("ANALYZE")
    Repo.query!("SELECT gin_clean_pending_list('mishka_automation_waits_asked_index'::regclass)")
    %{site: site, admin: admin, member: member, people: people, card: card}
  end

  defp people!(site_id, projects) do
    users =
      Ash.Seed.seed!(
        User,
        for(n <- 1..@people, do: %{email: "scale#{n}@example.com", site_id: site_id})
      )

    names = ["admin:dashboard:automation:*" | @wildcards]
    held = Map.new(names, &{&1, permission!(&1)})

    grants =
      for user <- users,
          name <- given(:rand.uniform()),
          do: %{user_id: user.id, permission_id: held[name]}

    Ash.Seed.seed!(UserPermission, grants)

    members =
      for user <- users,
          :rand.uniform() < 0.3,
          project <- Enum.take_random(projects, Enum.random(1..3)),
          do: %{
            site_id: site_id,
            project_id: project.project,
            user_id: user.id,
            role: Enum.random(@roles),
            may_answer: :rand.uniform() < 0.8,
            raise_to: Enum.random([nil, 2, 3, 4])
          }

    Ash.Seed.seed!(MishkaAutomation.ProjectMember, members)
    users
  end

  defp permission!(name) do
    case Ash.read_one!(Ash.Query.filter(Permission, name == ^name), authorize?: false) do
      nil -> Ash.Seed.seed!(Permission, %{name: name}).id
      found -> found.id
    end
  end

  defp given(draw) when draw < 0.05, do: ["admin:dashboard:automation:*"]
  defp given(draw) when draw < 0.15, do: [Enum.random(@wildcards)]
  defp given(_draw), do: []

  defp cards!(_site_id, _projects, _people, 0, _state), do: []

  defp cards!(site_id, projects, people, count, state) do
    cards =
      for _ <- 1..count do
        project = Enum.random(projects)
        draw = :rand.uniform()

        {attrs, asked} =
          cond do
            draw < 0.70 -> {%{run_id: project.run}, ["role:" <> to_string(Enum.random(@roles))]}
            draw < 0.85 -> {%{run_id: project.run}, ["user:" <> Enum.random(people).id]}
            draw < 0.95 -> {%{run_id: project.run}, ["permission:admin:dashboard:blog:post"]}
            true -> {%{workflow_id: project.workflow, purpose: :level}, []}
          end

        attrs
        |> Map.merge(answered(state))
        |> Map.merge(%{
          site_id: site_id,
          step_id: "ask",
          kind: :decision,
          state: state,
          asked: asked,
          decision: %{"answered_by" => asked, "to" => Enum.random(2..4)}
        })
      end

    Ash.Seed.seed!(MishkaAutomation.Wait, cards)
  end

  defp answered(:open), do: %{}

  defp answered(:answered),
    do: %{
      answered_at: DateTime.add(DateTime.utc_now(), -Enum.random(1..30_000), :minute),
      answer: %{"choice" => "approve"}
    }

  # p50 and p95 in milliseconds of `@times` runs of `fun`, after two to warm the caches, and the
  # queries of one run.
  defp bench(label, fun) do
    fun.()
    fun.()

    times =
      for _ <- 1..@times do
        {micro, _result} = :timer.tc(fun)
        micro / 1000
      end

    {_result, sources} = queries(fun)
    sorted = Enum.sort(times)
    p50 = Enum.at(sorted, div(@times, 2))
    p95 = Enum.at(sorted, round(@times * 0.95) - 1)

    IO.puts(
      "#{String.pad_trailing(label, 22)} p50 #{Float.round(p50, 1)} ms  " <>
        "p95 #{Float.round(p95, 1)} ms  #{length(sources)} queries"
    )

    %{p50: p50, p95: p95, queries: length(sources)}
  end

  # The database pages (8 kB, in memory or read) each query of one run of `fun` touches, printed
  # under `label` with the table it reads: `%{queries: n, pages: n}`.
  defp planned(label, fun) do
    test = self()
    handler = "people-scale-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:mishka_automation, :repo, :query],
      fn _event, _times, %{source: source, query: sql, params: params}, _config ->
        send(test, {:scale_query, source, sql, params})
      end,
      nil
    )

    fun.()
    :telemetry.detach(handler)
    IO.puts("#{label}, by query:")
    pages = for {source, sql, params} <- asked([]), do: touched(source, sql, params)
    %{queries: length(pages), pages: Enum.sum(pages)}
  end

  defp asked(queries) do
    receive do
      {:scale_query, source, sql, params} -> asked([{source, sql, params} | queries])
    after
      0 -> Enum.reverse(queries)
    end
  end

  defp touched(source, sql, params) do
    %{rows: [[[%{"Plan" => plan, "Execution Time" => ms}]]]} =
      Repo.query!("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) " <> sql, params, timeout: :infinity)

    pages = plan["Shared Hit Blocks"] + plan["Shared Read Blocks"]
    name = String.pad_trailing(to_string(source || "(anchor)"), 34)
    IO.puts("  #{name} #{pages} pages  #{Float.round(ms / 1, 1)} ms")
    pages
  end

  test "People and the deck keep their queries and plans for a site of 1,000 people and 2,000 cards",
       ctx do
    IO.puts(
      "\n#{@people} people, #{@cards} open cards, #{@answered} answered, #{@times} runs each"
    )

    site_id = ctx.site.id
    person = Enum.random(ctx.people).id

    admin = ctx.admin

    bench("People full read", fn ->
      {Tiles.compute(site_id), Page.projects(admin), Roster.max_runs(site_id),
       Page.manager?(admin), Page.rows(admin, %{}, 0, 11)}
    end)

    page = fn -> Page.rows(admin, %{}, 0, 11) end
    numbers = fn -> Tiles.compute(site_id) end
    waiting = fn -> Decisions.deck(ctx.member, site_id, "waiting", nil, 0) end

    bench("a page of People", page)
    bench("numbers + panel", numbers)
    bench("All sites numbers", fn -> Tiles.compute(nil) end)
    bench("one person", fn -> Roster.one(site_id, person) end)

    bench("deck of a member", waiting)
    bench("deck of a full admin", fn -> Decisions.deck(admin, site_id, "waiting", nil, 0) end)
    changeset = ctx.card |> Ash.Changeset.new() |> Ash.Changeset.set_tenant(site_id)
    assert MayAnswer.validate(changeset, [], %{actor: ctx.member}) == :ok
    bench("answer check", fn -> MayAnswer.validate(changeset, [], %{actor: ctx.member}) end)

    rows = planned("A page of People", page)
    tiles = planned("Numbers and panel", numbers)
    deck = planned("Deck of a member", waiting)

    assert rows.queries == 3
    assert rows.pages < 20_000
    assert tiles.queries <= 8
    assert tiles.pages < 40_000
    assert deck.queries <= 7
    assert deck.pages < 15_000
  end
end
