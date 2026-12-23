# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.PageTest do
  @moduledoc """
  The reads of Autonomy levels: the head counts the requests by the level each moves from and the
  history by kind, this month and on each of the last 30 days; where the requests stand is read
  from their workflows' evidence now, not from what was kept when they were asked; and the
  Requests read keeps one move, one group or the names a search finds.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{LevelChange, Repo, Scope, Wait, Workflow}
  alias MishkaAutomation.Resources.Fragments.LevelRequestTable
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Trust.Page

  setup do
    %{site: site, admin: admin, workflow: workflow} = live_workflow()
    %{site: site, admin: admin, workflow: workflow}
  end

  defp earned!(workflow, first \\ 1) do
    for number <- first..(first + Trust.rule(nil).runs - 1) do
      Repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
        VALUES ($1, $2, 'succeeded', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
        """,
        [Ecto.UUID.dump!(workflow.site_id), Ecto.UUID.dump!(workflow.id), number]
      )
    end

    workflow
  end

  defp ask!(workflow, admin) do
    fresh = Ash.get!(Workflow, workflow.id, tenant: workflow.site_id, authorize?: false)
    {:ok, _asked} = Scope.update(fresh, :ask_level, %{to_id: admin.id, reason: "Ready"}, admin)

    Wait
    |> Ash.Query.filter(workflow_id == ^workflow.id and purpose == :level and state == :open)
    |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)
  end

  defp record_all!(card, person) do
    card =
      Enum.reduce(Trust.person_lines() -- ["expiry"], card, fn line, card ->
        {:ok, put} = Scope.update(card, :put_evidence, %{line: line, text: "Seen."}, person)
        put
      end)

    until = DateTime.add(DateTime.utc_now(), 30, :day)
    {:ok, put} = Scope.update(card, :put_evidence, %{line: "expiry", until: until}, person)
    put
  end

  defp seed_card!(workflow, attrs \\ %{}) do
    Ash.Seed.seed!(
      Wait,
      Map.merge(
        %{
          site_id: workflow.site_id,
          workflow_id: workflow.id,
          step_id: "level",
          kind: :decision,
          purpose: :level,
          state: :open,
          card_class: "level",
          decision: %{"from" => 2, "to" => 3, "asked_by" => "Lena Fischer", "prompt" => "Asked"}
        },
        attrs
      )
    )
  end

  defp other_workflow!(ctx, name) do
    published_workflow!(
      name: name,
      project_id: ctx.workflow.project_id,
      draft: trigger_draft(%{"type" => "manual"}),
      actor: ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp entry!(workflow, kind, at, by \\ nil) do
    Ash.Seed.seed!(LevelChange, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      workflow_name: "Nightly check",
      level: 2,
      from: 1,
      kind: kind,
      by_id: by,
      inserted_at: at
    })
  end

  defp names(user, arguments) do
    Wait
    |> Ash.Query.for_read(Scope.action(user, :request_rows), arguments,
      actor: user,
      tenant: user.site_id
    )
    |> Ash.read!()
    |> Enum.map(& &1.workflow.name)
    |> Enum.sort()
  end

  # The Requests table's counts of `filter` under the read `arguments` keep, as the table asks for
  # them: its read query without that filter, and the reader.
  defp counts(user, filter, arguments \\ %{}) do
    query =
      Ash.Query.for_read(Wait, Scope.action(user, :request_rows), arguments,
        actor: user,
        tenant: user.site_id
      )

    context = %{current_user: user, filter_values: %{}}

    case filter do
      :status -> LevelRequestTable.status_counts(query, context)
      :move -> LevelRequestTable.move_counts(query, context)
    end
  end

  describe "where the requests stand" do
    setup ctx do
      checks = ctx.workflow |> earned!() |> ask!(ctx.admin)
      ready = ctx |> other_workflow!("Ready one") |> earned!(1000) |> ask!(ctx.admin)
      record_all!(ready, ctx.admin)

      soon = DateTime.add(DateTime.utc_now(), 3, :day)
      seed_card!(other_workflow!(ctx, "Few runs"), %{until: soon})
      %{checks: checks}
    end

    test "is read from the evidence now, in three groups, and closing soon by its day", ctx do
      assert %{"" => 3, "ready" => 1, "checks" => 1, "runs" => 1, "closing" => 1} =
               counts(ctx.admin, :status)
    end

    test "moves when the evidence moves, not when the request was asked", ctx do
      record_all!(ctx.checks, ctx.admin)
      assert %{"ready" => 2, "checks" => 0} = counts(ctx.admin, :status)
    end

    test "the Requests read keeps one group, one move or what a search finds", ctx do
      assert names(ctx.admin, %{status: :ready}) == ["Ready one"]
      assert names(ctx.admin, %{status: :checks}) == ["Nightly check"]
      assert names(ctx.admin, %{status: :runs}) == ["Few runs"]
      assert names(ctx.admin, %{status: :closing}) == ["Few runs"]
      assert names(ctx.admin, %{move: 2}) == ["Few runs", "Nightly check", "Ready one"]
      assert names(ctx.admin, %{move: 1}) == []
      assert names(ctx.admin, %{find: "ready ONE"}) == ["Ready one"]
      assert names(ctx.admin, %{find: "100%"}) == []
      assert names(ctx.admin, %{find: "runs", status: :ready}) == []
    end

    test "each filter counts under the others: a move under a group, a group under a move", ctx do
      assert counts(ctx.admin, :move) == %{"" => 3, "1" => 0, "2" => 3, "3" => 0}

      assert counts(ctx.admin, :move, %{status: :runs}) == %{
               "" => 1,
               "1" => 0,
               "2" => 1,
               "3" => 0
             }

      assert %{"" => 1, "ready" => 1, "runs" => 0} = counts(ctx.admin, :status, %{find: "ready"})
      assert %{"" => 0} = counts(ctx.admin, :status, %{move: 1})
    end

    test "one workflow's Trust tab counts nothing", ctx do
      context = %{current_user: ctx.admin, filter_values: %{workflow: ctx.workflow.id}}
      assert LevelRequestTable.status_counts(Ash.Query.new(Wait), context) == %{}
      assert LevelRequestTable.move_counts(Ash.Query.new(Wait), context) == %{}
    end

    test "the database tells a request's group as its panel does, whatever is missing", ctx do
      far = DateTime.utc_now() |> DateTime.add(9, :day) |> DateTime.to_iso8601()
      past = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.to_iso8601()
      said = fn lines -> Map.new(lines, &{&1, %{"text" => "Seen."}}) end
      three = said.(~w(scope failures undo))
      four = said.(~w(scope failures silent undo))

      for {evidence, to} <- [
            {nil, 3},
            {%{}, 2},
            {said.(["scope"]), 2},
            {said.(["scope"]), 3},
            {%{three | "undo" => %{"text" => ""}}, 3},
            {three, 3},
            {four, 4},
            {Map.put(four, "expiry", %{"until" => past}), 4},
            {Map.put(four, "expiry", %{"until" => "soon"}), 4},
            {Map.put(four, "expiry", %{"until" => far}), 4}
          ],
          workflow <- [ctx.checks.workflow_id, other_workflow!(ctx, "Runs #{to}").id] do
        decision = %{"from" => to - 1, "to" => to, "prompt" => "Asked", "evidence" => evidence}

        card =
          seed_card!(%{id: workflow, site_id: ctx.site.id}, %{decision: decision})
          |> Ash.load!([standing: %{rules: Checklist.rules(ctx.site.id)}, workflow: [:evidence]],
            authorize?: false,
            tenant: ctx.site.id
          )

        panel =
          card.workflow.evidence
          |> Checklist.standing(evidence, Trust.rule(ctx.site.id), to)
          |> Checklist.group()

        assert {evidence, to, card.standing} == {evidence, to, to_string(panel)}
      end
    end

    test "a thousand requests are counted in one read, and a group's page reads its rows only",
         ctx do
      cards =
        for number <- 1..1000 do
          %{
            site_id: ctx.site.id,
            workflow_id: ctx.workflow.id,
            step_id: "level-#{number}",
            kind: :decision,
            purpose: :level,
            state: :open,
            card_class: "level",
            decision: %{"from" => 2, "to" => 3, "prompt" => "Asked"}
          }
        end

      Ash.Seed.seed!(Wait, cards)

      assert {%{"" => 1003, "checks" => 1001, "ready" => 1, "runs" => 1, "closing" => 1},
              [_one_read]} = queries(fn -> counts(ctx.admin, :status) end)

      {page, tables} =
        queries(fn ->
          Wait
          |> Ash.Query.for_read(:request_rows, %{status: :checks},
            actor: ctx.admin,
            tenant: ctx.site.id
          )
          |> Ash.read!(page: [limit: 20])
        end)

      assert length(page.results) == 20
      assert [_one, _two, _three] = tables
    end

    test "a master on All sites reads every site's; a site admin only their own", ctx do
      other = create_site!(name: "shop")
      %{admin: there_admin, workflow: there} = live_workflow(%{"type" => "manual"}, site: other)
      seed_card!(there)
      master = create_user_with_permissions!(["admin:dashboard:*"])

      assert %{"" => 4, "runs" => 2} = counts(master, :status)
      assert %{"" => 3} = counts(ctx.admin, :status)
      assert %{"" => 1, "runs" => 1} = counts(there_admin, :status)
      assert %{"" => 4, "2" => 4} = counts(master, :move)
      assert length(names(master, %{status: :runs})) == 2

      # The rule of each site is its own: enough runs for All sites are too few for this one. One
      # read more, whatever the sites are.
      {:ok, _saved} =
        StandIns.save_plugin_settings(
          there_admin,
          other.id,
          Trust.plugin(),
          Trust.settings()
          |> Map.new(&{&1[:name], &1[:default]})
          |> Map.merge(%{"runs" => 5, "clean" => 1, "spread_days" => 1})
        )

      earned!(there)
      assert %{"runs" => 2, "checks" => 1} = counts(master, :status)

      earned!(there, 1000)

      assert {%{"" => 4, "runs" => 1, "checks" => 2}, [_sites, _counts]} =
               queries(fn -> counts(master, :status) end)
    end
  end

  describe "the head" do
    test "counts the requests by the level each moves from", ctx do
      seed_card!(ctx.workflow)
      seed_card!(ctx.workflow, %{decision: %{"from" => 1, "to" => 2}})

      assert {:ok, %{asking: 2, moves: %{1 => 1, 2 => 1, 3 => 0}}} = Page.head(ctx.admin)
    end

    test "counts the history by kind, this month, and on each of the last 30 days", ctx do
      now = DateTime.utc_now()
      entry!(ctx.workflow, :created, now)
      entry!(ctx.workflow, :raised, now)
      entry!(ctx.workflow, :raised, DateTime.add(now, -1, :minute))
      entry!(ctx.workflow, :dropped, now)
      entry!(ctx.workflow, :dropped, now, ctx.admin.id)
      entry!(ctx.workflow, :refused, DateTime.add(now, -2, :day))
      entry!(ctx.workflow, :raised, DateTime.add(now, -40, :day))

      assert {:ok, %{history: %{counts: counts, days: days}}} = Page.head(ctx.admin, now)

      assert counts.all == 6
      assert counts.raised == 3
      assert counts.dropped == 2
      assert counts.dropped_alone_month == 1
      assert length(days) == 30
      assert %{raised: 2, dropped: 2, refused: 0} = List.last(days)
      assert Enum.sum_by(days, & &1.refused) == 1
      assert Enum.sum_by(days, & &1.raised) == 2
      assert Enum.map(days, & &1.day) == Enum.sort(Enum.map(days, & &1.day), Date)
    end
  end
end
