# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.LevelsTest do
  @moduledoc """
  How much a bot and a team may do alone (#58, #59, `MishkaAutomation.Bots.Levels`), as the people who change it: a
  higher level is asked for with evidence and given by a person who may raise levels, a lower one is there at once,
  and no bot is ever above its team.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk

  require Ash.Query

  alias MishkaAutomation.{Bot, BotHold, BotTeam, Scope, Wait}
  alias MishkaAutomation.Bots.{Body, Levels}

  @writer ["admin:dashboard:automation:bots:write"]

  setup :site
  setup :automation_site
  setup :desk

  setup ctx do
    %{
      writer: create_user_with_permissions!(@writer, site_id: ctx.site.id),
      master: create_user_with_permissions!(["*"], site_id: nil)
    }
  end

  defp lead(team), do: Ash.get!(Bot, now(team).lead_id, tenant: team.site_id, authorize?: false)

  defp member!(ctx, team, params \\ %{}) do
    ctx
    |> bot!(Map.merge(%{name: "Second"}, params))
    |> MishkaAutomation.move_bot!(%{team_id: team.id}, opts(ctx))
  end

  defp ask(record, to, person),
    do:
      Scope.update(
        record,
        :ask_up,
        %{to_id: to.id, why: "A month without a wrong answer."},
        person
      )

  defp request(bot) do
    %{id: workflow_id} = Body.of(bot)

    Wait
    |> Ash.Query.filter(workflow_id == ^workflow_id and purpose == :level and state == :open)
    |> Ash.read_one!(tenant: bot.site_id, authorize?: false)
  end

  defp answer(card, person, params \\ %{}) do
    params =
      Map.merge(%{answer: %{"answer" => "approved"}, anyway: "Its answers were read"}, params)

    Scope.update(card, :answer, params, person)
  end

  defp said({:error, error}), do: unmarked(Exception.message(error))

  # The end of a raise, as the engine's job finds it.
  defp raise_over!(bot) do
    bot
    |> Body.of()
    |> Ash.Changeset.for_update(:drop_level, %{}, tenant: bot.site_id, authorize?: false)
    |> Ash.update!()

    now(bot)
  end

  describe "a bot on its own" do
    test "starts at level 2 at most, and its form never gives it more", ctx do
      assert said(
               MishkaAutomation.make_bot(%{name: "Bold", job: "Does all.", level: 3}, opts(ctx))
             ) =~
               "A higher level needs evidence"

      bot = bot!(ctx, %{level: 1})
      assert said(MishkaAutomation.edit_bot(bot, %{level: 3}, opts(ctx))) =~ "needs evidence"

      # Its level never moved, so it may still start where a new bot does.
      bot = MishkaAutomation.edit_bot!(bot, %{level: 2}, opts(ctx))
      assert Body.of(bot).level == 2

      # Lowered once, the way up is the same as for every workflow.
      bot = MishkaAutomation.edit_bot!(bot, %{level: 1}, opts(ctx))
      assert %{level: 1, level_reason: "Lowered in its settings."} = Body.of(bot)
      assert said(MishkaAutomation.edit_bot(bot, %{level: 2}, opts(ctx))) =~ "needs evidence"
      assert now(bot).level == 1
    end

    test "is raised by the answer to a request with the evidence of its wakes, until its day",
         ctx do
      bot = bot!(ctx)
      assert said(ask(bot, ctx.admin, ctx.writer)) =~ "To ask for the next level it needs"
      refute request(bot)

      earned!(bot)
      assert {:ok, _bot} = ask(bot, ctx.admin, ctx.writer)
      card = request(bot)

      assert %{"from" => 2, "to" => 3, "prompt" => "A month without a wrong answer."} =
               card.decision

      assert now(bot).level == 2
      assert said(ask(bot, ctx.admin, ctx.writer)) =~ "asked already"

      assert {:ok, _card} = answer(card, ctx.admin)
      assert now(bot).level == 3
      assert %{level: 3, level_until: %DateTime{}} = Body.of(bot)

      # A change of its words keeps the level it earned.
      bot = MishkaAutomation.edit_bot!(now(bot), %{words: "Short."}, opts(ctx))
      assert %{level: 3, level_until: %DateTime{}} = Body.of(bot)

      assert raise_over!(bot).level == 2

      assert [%{kind: :dropped, by_id: nil}, %{kind: :raised, by_id: by}] =
               Levels.ledger([bot], ctx.admin)

      assert by == ctx.admin.id
    end

    test "asks only whoever may raise levels, and no role in a project does", ctx do
      bot = ctx |> bot!() |> earned!()

      publisher =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      {:ok, _member} =
        MishkaAutomation.add_member(
          %{
            project_id: Body.of(bot).project_id,
            user_id: publisher.id,
            role: :publisher,
            raise_to: 4
          },
          opts(ctx)
        )

      for person <- [publisher, ctx.writer],
          do: assert(said(ask(bot, person, ctx.writer)) =~ "Choose a person who may raise it")

      assert {:ok, _bot} = ask(bot, ctx.master, ctx.master)
      assert {:error, _not_theirs} = answer(request(bot), publisher)

      workflow = Body.of(bot)
      until = DateTime.add(DateTime.utc_now(), 5, :day)

      assert {:error, %Ash.Error.Forbidden{}} =
               Scope.update(workflow, :raise_level, %{level: 3, until: until}, publisher)

      assert now(bot).level == 2
      assert {:ok, _card} = answer(request(bot), ctx.master)
      assert now(bot).level == 3
    end
  end

  describe "a team" do
    test "goes up with its lead, and the others stay", ctx do
      team = team!(ctx, name: "Desk", lead_name: "Lead")
      other = member!(ctx, team)

      assert said(ask(other, ctx.admin, ctx.writer)) =~ "never at a higher one. Ask for the team."
      earned!(lead(team))
      assert {:ok, _team} = ask(team, ctx.admin, ctx.writer)
      card = request(lead(team))

      assert unmarked(card.decision["prompt"]) ==
               "For the team Desk: A month without a wrong answer."

      assert {:ok, _card} = answer(card, ctx.admin)
      assert {now(team).level, lead(team).level, now(other).level} == {3, 3, 2}

      # Now the other one may ask for itself, up to where the team stands.
      assert %{may_ask: {:error, why}} = Levels.standing(now(other))
      assert why =~ "it needs"

      raised!(now(other), ctx.admin)

      assert_raise Ash.Error.Invalid, ~r/Its team works at level/, fn ->
        raised!(now(other), ctx.admin)
      end

      assert now(other).level == 3

      # The raise of its lead ends: the team is back, and so is every bot above.
      raise_over!(lead(team))
      assert {now(team).level, lead(team).level, now(other).level} == {2, 2, 2}
      assert [%{reason: reason} | _more] = Levels.ledger([now(other)], ctx.admin)
      assert unmarked(reason) == "Its team works at level 2 now."
    end

    test "is lowered at once with every bot of it, and a lead lowered alone lowers no other",
         ctx do
      team = team!(ctx, lead_name: "Lead")
      other = member!(ctx, team)

      MishkaAutomation.edit_bot!(lead(team), %{level: 1}, opts(ctx))
      assert {now(team).level, lead(team).level, now(other).level} == {2, 1, 2}
      assert said(ask(now(team), ctx.admin, ctx.writer)) =~ "Its lead works at level 1"

      lowered = fn person, params -> Scope.update(now(team), :lower, params, person) end
      assert said(lowered.(ctx.writer, %{level: 2, why: "No"})) =~ "Pick a level below 2"
      assert {:error, _no_reason} = lowered.(ctx.writer, %{level: 1})
      assert {:ok, %{level: 1}} = lowered.(ctx.master, %{level: 1, why: "Two answers were wrong"})
      assert now(other).level == 1

      assert [%{reason: "Two answers were wrong", by_id: by}] = Levels.ledger([other], ctx.admin)
      assert by == ctx.master.id
      assert Body.of(other).level == 1
    end

    test "asks for nothing while it is held, without a lead, or from another site", ctx do
      team = team!(ctx, lead_name: "Lead")

      {:ok, hold} =
        Scope.create(BotHold, :hold, %{team_id: team.id, note: "Wait"}, ctx.writer, team.site_id)

      assert said(ask(team, ctx.admin, ctx.writer)) =~ "A held team cannot ask to go up"
      {:ok, _lifted} = Scope.update(hold, :lift, %{}, ctx.writer)

      empty = team!(ctx, name: "Empty", lead_name: nil)
      assert said(ask(empty, ctx.admin, ctx.writer)) =~ "Pick its lead first"

      other = create_site!()
      stranger = create_user_with_permissions!(["*"], site_id: other.id)
      assert {:error, _refused} = ask(team, ctx.admin, stranger)
      assert {:error, _refused} = Scope.update(team, :lower, %{level: 1, why: "Mine"}, stranger)
      assert {:error, _engine} = Scope.update(team, :leveled, %{level: 4}, ctx.admin)
      assert {:error, _engine} = Scope.update(lead(team), :leveled, %{level: 4}, ctx.admin)
      assert Ash.get!(BotTeam, team.id, opts(ctx)).level == 2
    end
  end
end
