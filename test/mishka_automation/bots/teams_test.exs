# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.TeamsTest do
  @moduledoc """
  A team of bots (#58, `MishkaAutomation.BotTeam`), as the people who run it: it is made whole or not at all; a
  team that a person holds, and one whose budget is spent, starts nothing and loses no mail; the budget
  warns at its line and holds with one card, whose answer lifts the hold; the lead stays; a team ends as
  its person chose; and two sites see nothing of each other.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk
  import MishkaAutomation.Test.Spend, only: [quiet_tasks: 0, usage!: 2]

  require Ash.Query

  alias MishkaAutomation.{Bot, BotHold, BotTeam, Budget, Meanwhile, Run, Scope, Wait}
  alias MishkaAutomation.Bots.{Body, Page, Teams, Wakes}
  alias MishkaAutomation.Spend.Told
  alias MishkaCmsCore.Accounts.AdminSite

  @writer ["admin:dashboard:automation:bots:write", "admin:dashboard:automation:knowledge"]

  setup :site
  setup :automation_site
  setup :desk

  defp hold!(team, person, note \\ "Until the page is fixed"),
    do: Scope.create(BotHold, :hold, %{team_id: team.id, note: note}, person, team.site_id)

  defp lift(hold, person, params \\ %{}), do: Scope.update(hold, :lift, params, person)

  defp of_team(resource, team),
    do:
      resource
      |> Ash.Query.filter(team_id == ^team.id)
      |> Ash.read!(tenant: team.site_id, authorize?: false)

  defp budget(team),
    do:
      Budget
      |> Ash.Query.filter(scope == :team and scope_id == ^team.id)
      |> Ash.read_one!(tenant: team.site_id, authorize?: false)

  defp lead(team), do: Ash.get!(Bot, now(team).lead_id, tenant: team.site_id, authorize?: false)

  defp stands(ctx, team),
    do: ctx.admin |> Page.team(team.id) |> Page.team_state()

  defp cards(ctx),
    do:
      Wait
      |> Ash.Query.filter(purpose == :cap)
      |> Ash.read!(action: :engine_read, tenant: ctx.site.id, authorize?: false)

  defp released do
    Wait
    |> Ash.ActionInput.for_action(:release_held, %{},
      context: %{private: %{ash_oban?: true}},
      authorize?: true
    )
    |> Ash.run_action!()
  end

  describe "a new team" do
    test "has its lead, its budget of the month and who answers for it", ctx do
      team = team!(ctx, name: "Desk", lead_name: "Lead", cap: 30, warn_at: 50)

      assert %{owner_id: owner, lead_id: lead_id} = now(team)
      assert owner == ctx.admin.id
      assert %{name: "Lead", team_id: team_id, level: 2} = lead = lead(team)
      assert {lead.id, team_id} == {lead_id, team.id}
      assert Decimal.equal?(budget(team).cap, 30)
      assert %{period: :month, warn_at: 50, at_limit: :ask} = budget(team)
    end

    test "is answered for by the master who makes it on the site, and by none that the site names",
         ctx do
      master = create_user_with_permissions!(["*"])
      made = team!(%{ctx | admin: AdminSite.acting(master, ctx.site.id)})
      assert now(made).owner_id == master.id

      params = %{name: "Night desk", job: "Answers.", lead_name: "Night", owner_id: master.id}
      assert {:error, error} = Scope.create(BotTeam, :create, params, ctx.admin, ctx.site.id)
      assert unmarked(Exception.message(error)) =~ "That person is not one this site can use."
    end

    test "is not there at all when its lead is not free", ctx do
      taken = ctx |> team!() |> lead()

      assert {:error, %{errors: [%{field: :lead_id}]}} =
               Scope.create(
                 BotTeam,
                 :create,
                 %{name: "Second", job: "Answers.", lead_id: taken.id},
                 ctx.admin,
                 ctx.site.id
               )

      assert [%{name: name}] = Ash.read!(BotTeam, opts(ctx))
      refute name == "Second"
      assert [_one] = Budget |> Ash.Query.filter(scope == :team) |> Ash.read!(opts(ctx))
    end

    test "is made by a person who may write bots and nothing else, and never by a reader", ctx do
      assert %BotTeam{} = team!(ctx, actor: person!(ctx, @writer))
      reader = person!(ctx, ["admin:dashboard:automation:bots"])
      told = %{name: "Mine", job: "Answers."}
      assert {:error, _refused} = Scope.create(BotTeam, :create, told, reader, ctx.site.id)
    end
  end

  describe "a held team" do
    test "starts nothing and loses no mail; the last hold lifted lets it go on", ctx do
      team = team!(ctx)
      other = person!(ctx, @writer)
      {:ok, mine} = hold!(team, ctx.admin)
      {:ok, theirs} = hold!(team, other)
      assert {:error, _once_each} = hold!(team, other)

      items = for _ <- 1..2, do: team |> lead() |> say!(ctx.admin)
      drain()
      for item <- items, do: assert(%{state: :waiting, run_id: nil} = now(item))
      assert %{state: :paused} = team |> lead() |> Body.of()

      # Another's hold is lifted with a reason only.
      assert {:error, %{errors: [%{field: :lift_note}]}} = lift(theirs, ctx.admin)
      assert {:ok, _lifted} = lift(theirs, ctx.admin, %{lift_note: "She is away."})
      drain()
      for item <- items, do: assert(%{state: :waiting} = now(item))

      for _ <- items, do: answers(ctx, "Fourteen days.")
      assert {:ok, _lifted} = lift(mine, ctx.admin)
      drain()
      for item <- items, do: assert(%{state: :answered} = now(item))
      assert {:error, _twice} = lift(now(mine), ctx.admin)
    end

    test "lets a run that goes finish, and tells a writer that it takes longer when it says so",
         ctx do
      team = team!(ctx, held_mail: :tell)
      first = team |> lead() |> say!(ctx.admin)
      assert {:ok, %{state: :taken}} = Wakes.begin(first)
      person = person!(ctx, @writer)
      {:ok, _hold} = hold!(team, ctx.admin)

      team |> lead() |> say!(person)
      assert [%{type: "automation:bot:slow"}] = notices(person)

      refute Ash.get!(Run, now(first).run_id, action: :read_any, authorize?: false).state in [
               :cancelled,
               :failed
             ]
    end

    test "keeps a bot that is paused itself paused after the hold", ctx do
      team = team!(ctx)
      bot = team |> lead() |> MishkaAutomation.pause_bot!(%{pause_note: "Old notes"}, opts(ctx))
      {:ok, hold} = hold!(team, ctx.admin)
      {:ok, _lifted} = lift(hold, ctx.admin)
      assert %{state: :paused} = Body.of(bot)
      MishkaAutomation.resume_bot!(now(bot), opts(ctx))
      assert %{state: :active} = Body.of(bot)
    end
  end

  describe "the budget of a team" do
    test "warns at its line, holds with one card and loses no mail; the card lifts the hold",
         ctx do
      ref = watch_telemetry([Told.event(:near), Told.event(:held)])
      team = team!(ctx, cap: 10)
      budget_id = budget(team).id
      bot = lead(team)

      usage!(ctx.site, team_id: team.id, cost: "8.10")
      answers(ctx, "Fourteen days.")
      first = say!(bot, ctx.admin)
      drain()
      assert %{state: :answered} = now(first)
      near = Told.event(:near)
      assert_receive {^near, ^ref, _share, %{budget_id: ^budget_id}}
      assert cards(ctx) == []

      usage!(ctx.site, team_id: team.id, cost: "1.90")
      items = for _ <- 1..2, do: say!(bot, ctx.admin)
      drain()
      :ok = quiet_tasks()

      for item <- items,
          do: assert(%{state: :waiting, put_off_by: :budget, run_id: nil} = now(item))

      assert stands(ctx, team) == :held
      assert [%{state: :open} = card] = cards(ctx)

      # Nothing has room yet, so the minute's pass lets nothing go.
      assert released() == 0
      drain()
      for item <- items, do: assert(%{state: :waiting} = now(item))

      for _ <- items, do: answers(ctx, "Fourteen days.")
      answer = %{answer: %{"answer" => %{"cap" => 50}}}
      assert {:ok, %{state: :answered}} = Scope.update(card, :answer, answer, ctx.admin)
      AshOban.Test.schedule_and_run_triggers({Wait, :release_held})
      drain()

      for item <- items, do: assert(%{state: :answered} = now(item))
      assert stands(ctx, team) == :on_duty
    end

    test "counts its bots' calls and no other's", ctx do
      team = team!(ctx, cap: 10)
      alone = bot!(ctx)
      usage!(ctx.site, workflow_id: Body.of(alone).id, cost: "10.00")
      answers(ctx, "Fourteen days.")
      item = team |> lead() |> say!(ctx.admin)
      drain()
      assert %{state: :answered} = now(item)

      assert [%{bot_id: bot_id}] = of_team(MishkaAutomation.Usage, team)
      assert bot_id == team.lead_id
    end
  end

  test "a team counts what its own bots asked a person today, and no other team's", ctx do
    team = team!(ctx, level: 1)
    another = team!(ctx)
    answers(ctx, "Here.")
    _item = team |> lead() |> say!(ctx.admin)
    drain()

    assert %{numbers: %{asked_today: 1, woke_today: 1}} = Ash.load!(team, [:numbers], opts(ctx))

    assert %{numbers: %{asked_today: 0, woke_today: 0}} =
             Ash.load!(another, [:numbers], opts(ctx))
  end

  describe "who is in a team" do
    test "a bot that moves in works at the team's level at most, with its mail", ctx do
      team = team!(ctx, level: 1)
      bot = bot!(ctx, %{level: 2})
      waits = say!(bot, ctx.admin, %{wake: false})
      {:ok, moved} = Scope.update(bot, :move, %{team_id: team.id}, ctx.admin)

      assert %{level: 1} = moved
      assert %{level: 1} = Body.of(moved)
      assert [%{id: id}] = of_team(MishkaAutomation.BotItem, team)
      assert id == waits.id
    end

    test "the lead stays and is not archived until another leads", ctx do
      team = team!(ctx)
      lead = lead(team)
      other = bot!(ctx, %{team_id: team.id})

      assert {:error, %{errors: [%{field: :team_id}]}} =
               Scope.update(lead, :move, %{team_id: nil}, ctx.admin)

      assert {:error, _it_leads} =
               Scope.update(lead, :archive, %{archive_note: "Gone"}, ctx.admin)

      stranger = bot!(ctx, %{name: "Alone"})

      assert {:error, %{errors: [%{field: :lead_id}]}} =
               Scope.update(team, :edit, %{lead_id: stranger.id}, ctx.admin)

      assert {:ok, _team} = Scope.update(now(team), :edit, %{lead_id: other.id}, ctx.admin)
      assert {:ok, %{team_id: nil}} = Scope.update(lead, :move, %{team_id: nil}, ctx.admin)
    end
  end

  describe "a team that ends" do
    test "tells whoever wrote, lets its budget go, and its bots go on alone", ctx do
      team = team!(ctx)
      lead = lead(team)
      item = say!(lead, ctx.admin, %{wake: false})
      {:ok, ended} = Scope.update(team, :archive, %{archive_note: "One desk now"}, ctx.admin)

      assert %DateTime{} = ended.archived_at
      assert %{state: :closed} = now(item)
      assert [_told] = notices(ctx.admin)
      assert budget(team) == nil
      assert %{team_id: nil, archived_at: nil} = now(lead)
      assert %{state: :active} = Body.of(lead)
      assert {:error, _once} = Scope.update(ended, :edit, %{name: "New"}, ctx.admin)
    end

    test "gives its mail to another team's lead, and archives its bots when asked", ctx do
      team = team!(ctx)
      to = team!(ctx)
      item = team |> lead() |> say!(ctx.admin)
      assert {:ok, %{state: :taken}} = Wakes.begin(item)
      told = %{archive_note: "One desk now", mail: :move, bots: :archive}

      assert {:error, %{errors: [%{field: :to_team_id}]}} =
               Scope.update(team, :archive, told, ctx.admin)

      lead = lead(team)
      {:ok, _ended} = Scope.update(team, :archive, Map.put(told, :to_team_id, to.id), ctx.admin)
      assert %{archived_at: %DateTime{}} = now(lead)
      answers(ctx, "Fourteen days.")
      drain()
      assert %{state: :answered, bot_id: bot_id, team_id: team_id} = now(item)
      assert {bot_id, team_id} == {to.lead_id, to.id}
    end
  end

  test "two people who edit one bot or one team write over nothing they did not see", ctx do
    her = MishkaCmsCore.Test.Factory.create_user_with_permissions!(["*"], site_id: ctx.site.id)
    team = now(team!(ctx))
    first = %{signals: ["order.paid"]}

    records = [
      {bot!(ctx, %{name: "Alone"}), %{job: "Hers"}, %{words: "His"}, %{job: "His"}},
      {bot!(ctx, %{name: "Listens"}), first, %{wakes_a_day: 9}, %{signals: ["order.sent"]}},
      {team, %{job: "Hers"}, %{quiet: :night}, %{job: "His"}}
    ]

    for {record, hers, his, his_same} <- records do
      [field] = Map.keys(his_same)
      assert {:ok, saved} = Scope.update(record, :edit, hers, her)
      assert {:ok, _both_stay} = Scope.update(record, :edit, his, ctx.admin)
      assert Map.fetch!(now(record), field) == hers[field]

      assert {:error, %{errors: [%{field: ^field} = error]}} =
               Scope.update(record, :edit, his_same, ctx.admin)

      assert Meanwhile.now(error) == {:ok, :stale}
      assert {:ok, _seen} = Scope.update(saved, :edit, his_same, ctx.admin)
    end
  end

  test "a master runs a team of any site; another site's admin sees none of it", ctx do
    master =
      MishkaCmsCore.Test.Factory.create_user_with_permissions!(["*"], site_id: nil)

    team = team!(ctx)
    other = MishkaCmsCore.Test.Factory.create_site!()
    stranger = MishkaCmsCore.Test.Factory.create_user_with_permissions!(["*"], site_id: other.id)

    for tenant <- [ctx.site.id, other.id], resource <- [BotTeam, BotHold] do
      assert [] = Ash.read!(resource, actor: stranger, tenant: tenant)
    end

    assert {:error, _refused} = hold!(team, stranger)
    refute Teams.held?(team.id, ctx.site.id)

    assert {:ok, hold} = hold!(team, master)
    assert Teams.held?(team.id, ctx.site.id)

    refute inspect(Ash.load!(hold, [:by_name], opts(ctx)).by_name) =~ to_string(master.email)
    assert {:ok, _lifted} = lift(hold, master)
    assert {:ok, %{name: "Desk"}} = Scope.update(team, :edit, %{name: "Desk"}, master)
  end
end
