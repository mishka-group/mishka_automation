# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.TrustRuleTest do
  @moduledoc """
  A workflow's own rule (`MishkaAutomation.Workflow`'s `:set_trust_rule`): it wins over its site's, a
  publisher only makes it as strict as the site's or stricter, and a number easier than the site's has the
  gate of a raise made before the rule is met. Nobody gets a level early by any order of set, ask and answer.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.{LevelChange, Run, Scope, Wait, Workflow}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Trust.Checklist
  alias MishkaAutomation.Workflow.Page.OwnRuleForm
  alias MishkaAutomation.Workflow.{States, Trust, TrustRule}
  alias MishkaAutomationWeb.Trust.{History, Request}

  doctest MishkaAutomation.Workflow.TrustRule

  @areas ["admin:dashboard:automation:workflow", "admin:dashboard:automation:project"]
  @site %{runs: 10, in_a_row: 6, drop_after: 3, drop_checks: 3}
  @stricter %{runs: 20, in_a_row: 8, drop_after: 2, drop_checks: 1}
  @looser %{runs: 5, in_a_row: 2, drop_after: 3, drop_checks: 3}

  setup do
    %{site: site, admin: owner, project: project, workflow: workflow} = live_workflow()

    people =
      for {name, raise_to} <- [publisher: nil, capped: 4], into: %{} do
        person = create_user_with_permissions!(@areas, site_id: site.id)

        member =
          MishkaAutomation.add_member!(
            %{project_id: project.id, user_id: person.id, role: :publisher},
            actor: owner,
            tenant: site.id
          )

        Ash.Seed.update!(member, %{raise_to: raise_to})
        {name, person}
      end

    site_rule!(owner, site.id, @site)

    Map.merge(people, %{
      site: site,
      owner: owner,
      project: project,
      workflow: workflow,
      master: create_user_with_permissions!(["admin:dashboard:*"])
    })
  end

  defp site_rule!(owner, site_id, rule) do
    values =
      Trust.settings()
      |> Map.new(&{&1[:name], &1[:default]})
      |> Map.merge(%{
        "runs" => rule.runs,
        "clean" => rule.in_a_row,
        "drop" => rule.drop_after,
        "drop_checks" => rule.drop_checks,
        "spread_days" => 1
      })

    {:ok, _saved} = StandIns.save_plugin_settings(owner, site_id, Trust.plugin(), values)
  end

  defp fresh(ctx),
    do:
      Ash.get!(Workflow, ctx.workflow.id,
        tenant: ctx.site.id,
        authorize?: false,
        load: [:evidence, :shown_state, :open_request_id]
      )

  defp set(ctx, rule, actor, reason \\ nil),
    do: Scope.update(fresh(ctx), :set_trust_rule, %{rule: rule, reason: reason}, actor)

  defp refusal({:error, error}), do: error |> States.message() |> unmarked()

  defp ran!(ctx, count, state \\ :succeeded) do
    first = Ash.count!(Run, tenant: ctx.site.id, authorize?: false) + 1

    for number <- first..(first + count - 1) do
      Ash.Seed.seed!(Run, %{
        site_id: ctx.site.id,
        workflow_id: ctx.workflow.id,
        number: number,
        started_by_kind: :signal,
        state: state
      })
    end
  end

  defp entries(ctx) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and kind == :rule)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp request(ctx) do
    Wait
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and purpose == :level)
    |> Ash.Query.load(standing: %{rules: Checklist.rules(ctx.site.id)})
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "the rule a workflow goes by" do
    test "is its site's, or its own over it whatever the site says" do
      for own <- [@stricter, @looser] do
        {:ok, kept} = TrustRule.kept(own)
        ruled = Trust.rule_of(%{site_id: nil, trust_rule: kept})
        assert Map.take(ruled, TrustRule.numbers()) == own

        assert Map.drop(ruled, TrustRule.numbers()) ==
                 Map.drop(Trust.rule(nil), TrustRule.numbers())
      end

      assert Trust.rule_of(%{site_id: nil, trust_rule: nil}) == Trust.rule(nil)
    end

    test "is never the site's for a workflow read without the field", ctx do
      bare =
        Workflow
        |> Ash.Query.select([:id, :site_id])
        |> Ash.Query.filter(id == ^ctx.workflow.id)
        |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)

      assert_raise FunctionClauseError, fn -> Trust.rule_of(bare) end
    end

    test "the easier numbers are named, each on its own" do
      for name <- TrustRule.numbers(), {step, easier?} <- [{-1, :up}, {1, :down}, {0, :same}] do
        own = Map.update!(@site, name, &(&1 + step))

        expected =
          case {easier?, name in [:runs, :in_a_row]} do
            {:up, true} -> [name]
            {:down, false} -> [name]
            _stricter_or_equal -> []
          end

        assert Trust.looser(own, @site) == expected
      end
    end

    test "out of range, missing or more than four numbers is no rule" do
      for {name, values} <- [
            runs: [4, 501],
            in_a_row: [0],
            drop_after: [0, 21],
            drop_checks: [0, 21]
          ],
          value <- values do
        assert {:error, said} = TrustRule.kept(Map.put(%{@site | in_a_row: 1}, name, value))
        assert unmarked(said) =~ "#{TrustRule.label(name)}: use a whole number between "
      end

      assert {:error, _said} = TrustRule.kept(Map.delete(@site, :runs))
      assert {:error, _said} = TrustRule.kept(Map.put(@site, :days, 1))
      assert {:error, said} = TrustRule.kept(%{@site | in_a_row: 11})
      assert unmarked(said) == "The runs in a row cannot be more than the runs."
    end
  end

  describe "who sets it" do
    test "a publisher sets an equal or a stricter one with no reason, and gives the site's back",
         ctx do
      for rule <- [@site, @stricter] do
        assert {:ok, saved} = set(ctx, rule, ctx.publisher)
        assert Map.take(Trust.rule_of(saved), TrustRule.numbers()) == rule
      end

      assert {:ok, %{trust_rule: nil}} = set(ctx, nil, ctx.publisher)
    end

    test "a publisher never makes one number easier, with a reason or with a raise ceiling",
         ctx do
      for person <- [ctx.publisher, ctx.capped], reason <- [nil, "It is quiet"] do
        for name <- TrustRule.numbers() do
          step = if name in [:runs, :in_a_row], do: -1, else: 1
          easier = Map.update!(@stricter, name, fn _own -> Map.fetch!(@site, name) + step end)

          assert ctx |> set(easier, person, reason) |> refusal() =~
                   "Only a master or the site's owner may make its rule easier than the site's."
        end
      end

      assert fresh(ctx).trust_rule == nil
      assert entries(ctx) == []
    end

    test "the site's owner and a master make it easier with a reason, never without one", ctx do
      for person <- [ctx.owner, ctx.master] do
        for empty <- [nil, "", "   "],
            do: assert(ctx |> set(@looser, person, empty) |> refusal() =~ "Say why")

        assert {:ok, saved} = set(ctx, @looser, person, "A small digest")
        assert Trust.rule_of(saved).runs == 5
        assert {:ok, _site} = set(ctx, nil, person)
      end
    end

    test "nobody makes it easier while the workflow is failing; stricter still goes", ctx do
      ran!(ctx, 1, :failed)
      assert fresh(ctx).shown_state == :failing

      for person <- [ctx.owner, ctx.master] do
        assert ctx |> set(@looser, person, "Trust me") |> refusal() =~
                 unmarked(Trust.failing_text())
      end

      assert {:ok, _saved} = set(ctx, @stricter, ctx.publisher)
    end

    test "a person of another site, a runner and a person with no role change nothing", ctx do
      %{admin: outsider} = live_workflow()
      viewer = create_user_with_permissions!(@areas, site_id: ctx.site.id)

      for person <- [outsider, viewer], rule <- [@stricter, @looser, nil] do
        assert {:error, _refused} = set(ctx, rule, person, "Mine now")
      end

      for tenant <- [ctx.site.id, outsider.site_id] do
        assert {:error, _refused} =
                 ctx
                 |> fresh()
                 |> Ash.Changeset.for_update(:set_trust_rule, %{rule: @stricter},
                   actor: outsider,
                   tenant: tenant
                 )
                 |> Ash.update()
      end

      assert {:error, _refused} =
               ctx
               |> fresh()
               |> Ash.Changeset.for_update(:master_set_trust_rule, %{rule: @stricter},
                 actor: ctx.owner
               )
               |> Ash.update()

      assert fresh(ctx).trust_rule == nil
    end

    test "an archived workflow keeps the rule it has", ctx do
      ctx
      |> fresh()
      |> MishkaAutomation.archive_workflow!(%{reason: "Replaced"},
        actor: ctx.owner,
        tenant: ctx.site.id
      )

      assert ctx |> set(@stricter, ctx.owner) |> refusal() =~ "It is archived"
    end

    test "the form opens with the edges each person has, and its refusal is one sentence", ctx do
      assert %{
               low: %{runs: 10, in_a_row: 6},
               high: %{drop_after: 3, drop_checks: 3},
               easier?: false
             } =
               OwnRuleForm.defaults(fresh(ctx), ctx.capped)

      assert %{low: %{runs: 5, in_a_row: 1}, high: %{drop_after: 20, drop_checks: 20}, runs: 10} =
               OwnRuleForm.defaults(fresh(ctx), ctx.master)

      params = Map.put(@looser, :workflow_id, ctx.workflow.id)

      assert {:error, %{errors: [refused]}} =
               OwnRuleForm
               |> Ash.Changeset.for_create(:save, params, actor: ctx.capped, tenant: ctx.site.id)
               |> Ash.create()

      assert refused.field == :base
      assert unmarked(refused.message) =~ "Only a master or the site's owner"
    end
  end

  describe "what it decides" do
    test "when it may ask: sooner or later than the site says", ctx do
      ran!(ctx, 5)
      assert Trust.may_ask(fresh(ctx)) == {:error, :runs}

      {:ok, _easier} = set(ctx, @looser, ctx.owner, "A small digest")
      assert Trust.may_ask(fresh(ctx)) == :ok

      ran!(ctx, 5)
      {:ok, _site} = set(ctx, nil, ctx.owner)
      assert Trust.may_ask(fresh(ctx)) == :ok

      {:ok, _stricter} = set(ctx, @stricter, ctx.publisher)
      assert Trust.may_ask(fresh(ctx)) == {:error, :runs}
    end

    test "an open request stays open and is measured by it from then on", ctx do
      ran!(ctx, 10)
      ask = %{to_id: ctx.owner.id, reason: "Weeks without a wrong action."}
      {:ok, _asked} = Scope.update(fresh(ctx), :ask_level, ask, ctx.publisher)

      standing = fn ->
        card = request(ctx)
        workflow = fresh(ctx)
        recorded = card.decision["evidence"]

        said =
          workflow.evidence
          |> Checklist.standing(recorded, Trust.rule_of(workflow), card.decision["to"])
          |> Checklist.group()

        assert {card.state, card.standing} == {:open, to_string(said)}
        summary = Request.summary(%{card | workflow: workflow})

        assert {summary.own_rule?, summary.runs.need} ==
                 {workflow.trust_rule != nil, Trust.rule_of(workflow).runs}

        said
      end

      assert standing.() == :checks
      {:ok, _stricter} = set(ctx, @stricter, ctx.publisher)
      assert standing.() == :runs
      {:ok, _site} = set(ctx, nil, ctx.publisher)
      assert standing.() == :checks
    end

    test "a publisher with a ceiling gets no level early, in any order of set, ask and answer",
         ctx do
      ran!(ctx, 5)
      ask = %{to_id: ctx.capped.id, reason: "Soon enough."}

      assert {:error, _refused} = set(ctx, @looser, ctx.capped, "Quick")
      assert {:error, _refused} = Scope.update(fresh(ctx), :ask_level, ask, ctx.capped)

      {:ok, _equal} = set(ctx, @site, ctx.capped)
      assert {:error, _refused} = Scope.update(fresh(ctx), :ask_level, ask, ctx.capped)
      assert {:error, _refused} = set(ctx, @looser, ctx.capped, "Quick")

      {:ok, _site} = set(ctx, nil, ctx.capped)
      assert {:error, _refused} = Scope.update(fresh(ctx), :ask_level, ask, ctx.capped)

      until = DateTime.add(DateTime.utc_now(), 5, :day)
      raise = %{level: 3, until: until, reason: "Mine", anyway: "Mine"}
      assert {:error, _refused} = Scope.update(fresh(ctx), :raise_level, raise, ctx.capped)
      assert fresh(ctx).level == 2
    end
  end

  describe "what stays" do
    test "the level, its count, the draft and a published version", ctx do
      ran!(ctx, 7)
      before = fresh(ctx)

      {:ok, _stricter} = set(ctx, @stricter, ctx.publisher)
      ruled = fresh(ctx)

      for field <- [:level, :level_since, :level_until, :evidence, :draft, :state],
          do: assert(Map.fetch!(ruled, field) == Map.fetch!(before, field))

      published = MishkaAutomation.publish_workflow!(ruled, actor: ctx.owner, tenant: ctx.site.id)
      assert published.trust_rule == ruled.trust_rule
    end

    test "a copy starts with the site's rule", ctx do
      {:ok, _easier} = set(ctx, @looser, ctx.owner, "A small digest")

      copy =
        MishkaAutomation.duplicate_workflow!(ctx.workflow.id,
          actor: ctx.owner,
          tenant: ctx.site.id
        )

      assert copy.trust_rule == nil
    end
  end

  describe "the history" do
    test "keeps a line for each change, with the numbers, the site's and why", ctx do
      {:ok, _easier} = set(ctx, @looser, ctx.owner, "A small digest")
      {:ok, _same} = set(ctx, @looser, ctx.owner, "Again")
      {:ok, _stricter} = set(ctx, @stricter, ctx.publisher)
      {:ok, _site} = set(ctx, nil, ctx.publisher)

      assert [back, changed, first] = entries(ctx)

      assert for(entry <- [back, changed, first], do: {entry.from, entry.level}) == [
               {2, 2},
               {2, 2},
               {2, 2}
             ]

      assert %{
               "from" => nil,
               "to" => %{"runs" => 5, "in_a_row" => 2},
               "site" => %{"runs" => 10, "in_a_row" => 6},
               "looser" => ["runs", "in_a_row"]
             } = first.evidence["rule"]

      assert {first.reason, first.by_id} == {"A small digest", ctx.owner.id}
      assert %{"to" => nil, "looser" => []} = back.evidence["rule"]

      assert Enum.map([back, changed, first], &unmarked(History.title(&1))) == [
               "It goes by the site's rule again",
               "Its own rule was changed",
               "It got its own rule"
             ]

      said = first |> Map.put(:by_text, "Dana") |> History.note() |> unmarked()
      assert said =~ "A small digest. · Dana"

      assert said =~
               "Now: 5 runs at its level, the last 2 in a row good; down after 3 failed runs in a row"

      assert said =~ "Before: 10 runs at its level, the last 6 in a row good"

      assert said =~
               "Easier than the site's rule: it may ask after 5 runs (site: 10); only the last 2 in a row must be good (site: 6)."

      late = %{@site | in_a_row: 1, drop_after: 5, drop_checks: 9}
      {:ok, _later} = set(ctx, late, ctx.owner, "It may fail")

      assert ctx |> entries() |> hd() |> History.note() |> unmarked() =~
               "Easier than the site's rule: only the last run must be good (site: 6); it drops only after 5 failed runs in a row (site: 3); it drops only after 9 runs in a row held by a check (site: 3)."
    end

    test "the ledger reads them on their own kind", ctx do
      {:ok, _stricter} = set(ctx, @stricter, ctx.publisher)

      # The site's own, saved in the setup, stands beside it with no workflow.
      assert [own, %{kind: :rule, workflow_id: nil, level: nil}] =
               LevelChange
               |> Ash.Query.for_read(:ledger, %{kind: :rule},
                 actor: ctx.owner,
                 tenant: ctx.site.id
               )
               |> Ash.read!()

      assert {own.kind, own.workflow_id} == {:rule, ctx.workflow.id}

      assert {:ok, %{counts: %{rule: 2, raised: 0}}} =
               MishkaAutomationWeb.Trust.Page.history_counts(ctx.owner)
    end
  end
end
