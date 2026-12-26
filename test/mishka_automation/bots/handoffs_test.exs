# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.HandoffsTest do
  @moduledoc """
  A lead hands parts of an item to its team and gets them back (#58, `MishkaAutomation.Bots.Handoffs`), as the people and
  the jobs that use it: whoever wrote gets one answer; a part goes as deep as the team lets it, never in a circle and
  never to a stranger; a guest's part is held as the guest is; three wakes with no answer ask a person or go back to
  the lead; and a person who takes the item stops what is out.
  """
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaAutomation.Test.BotDesk

  require Ash.Query

  alias MishkaAutomation.{Bot, BotItem, Repo, Run, Scope}
  alias MishkaAutomation.Bots.{Guests, Handoffs, Wakes}
  alias MishkaAutomation.Test.AI

  doctest Handoffs, import: true

  setup :site
  setup :automation_site
  setup :desk
  setup :crew

  defp crew(ctx) do
    watch_telemetry(Handoffs.events())
    team = team!(ctx, name: "Desk", lead_name: "Lead")
    lead = Ash.get!(Bot, now(team).lead_id, tenant: team.site_id, authorize?: false)
    checker = bot!(ctx, %{name: "Checker", job: "Checks a text.", team_id: team.id})
    %{team: team, lead: lead, checker: checker}
  end

  defp hands_on(ctx, lines, reply \\ "I wait for the team."),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "give_answer", %{"reply" => reply, "hand_on" => lines}}
      )

  defp part_of(item) do
    BotItem
    |> Ash.Query.filter(parent_id == ^item.id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: item.site_id, authorize?: false)
  end

  # Only the wake of `item`: what it hands on waits in its mailbox.
  defp wakes(item) do
    {:ok, item} = item |> now() |> Wakes.begin()
    drain(except: [:automation])
    {:ok, item} = Wakes.settle(item)
    item
  end

  # The jobs of the trigger `name`, and no wake.
  defp drain_only(name) do
    worker = "MishkaAutomation.Bots.Workers." <> (name |> to_string() |> Macro.camelize())

    Repo.delete_all(
      from job in Oban.Job, where: job.state == "available" and job.worker != ^worker
    )

    case Oban.drain_queue(queue: :automation) do
      %{success: 0, failure: 0} -> :ok
      %{failure: 0} -> drain_only(name)
    end
  end

  defp act!(item, action, params, person) do
    {:ok, item} = Scope.update(now(item), action, params, person)
    item
  end

  defp set!(team, params, person) do
    {:ok, team} = Scope.update(now(team), :edit, params, person)
    team
  end

  describe "a part" do
    test "goes to the bot it names, comes back, and whoever wrote hears one answer", ctx do
      hands_on(ctx, ["checker: Check the refund days.", "Somebody: Pay me."])
      answers(ctx, "Fourteen days it is.")
      answers(ctx, "A refund takes fourteen days.")
      item = say!(ctx.lead, ctx.admin)
      drain()

      assert %{state: :answered, answer: "A refund takes fourteen days.", wakes: 2} = now(item)
      assert [part] = part_of(item)

      assert %{
               kind: :handoff,
               state: :answered,
               answer: "Fourteen days it is.",
               text: "Check the refund days."
             } =
               part

      assert {part.bot_id, part.through, part.from_id} ==
               {ctx.checker.id, [ctx.lead.id], ctx.admin.id}

      assert [%{type: "automation:bot:answered", metadata: %{"item_id" => told}}] =
               notices(ctx.admin)

      assert told == item.id

      told = told()
      assert told =~ "- Checker: Checks a text."
      assert told =~ "Checker was to: Check the refund days."
      assert told =~ "It answered: Fourteen days it is."
      assert [%{"did" => "hand_on", "who" => "Lead", "words" => "Checker"}] = now(item).trail
      assert_received {[_, _, :handed_on], _ref, %{count: 1}, %{depth: 1}}
      assert Wakes.woke_today(ctx.lead) == 2
    end

    test "that ended last wakes the item, and each only once", ctx do
      second = bot!(ctx, %{name: "Writer", job: "Writes.", team_id: ctx.team.id})
      hands_on(ctx, ["Checker: Check it.", "Writer: Write it."])
      item = ctx.lead |> say!(ctx.admin) |> wakes()
      assert %{state: :parts} = item
      assert [first, last] = part_of(item)
      assert last.bot_id == second.id

      act!(first, :answer, %{answer: "Checked."}, ctx.admin)
      drain_only(:gather)
      assert %{state: :parts, wakes: 1} = now(item)
      act!(last, :close, %{}, ctx.admin)
      drain_only(:gather)
      assert %{state: :waiting, wakes: 1} = now(item)
      assert Handoffs.came(now(item)) =~ "It answered: Checked."
      assert Handoffs.came(now(item)) =~ "a person closed it"
    end

    test "goes no deeper than the team lets it, and never back to whom it came from", ctx do
      item = say!(ctx.lead, ctx.admin)
      assert [%{name: "Checker"}] = Handoffs.mates(ctx.lead, item)
      deeper = %{item | bot_id: ctx.checker.id, through: [ctx.lead.id]}
      assert [] = Handoffs.mates(ctx.checker, deeper)

      writer = bot!(ctx, %{name: "Writer", job: "Writes.", team_id: ctx.team.id})
      assert [%{id: only}] = Handoffs.mates(ctx.checker, deeper)
      assert only == writer.id
      set!(ctx.team, %{depth: 1}, ctx.admin)
      assert [] = Handoffs.mates(ctx.checker, deeper)
      assert [_, _] = Handoffs.mates(ctx.lead, item)
    end

    test "is not handed to a bot that is paused, or by one that is in no team", ctx do
      {:ok, _paused} = Scope.update(ctx.checker, :pause, %{pause_note: "Later"}, ctx.admin)
      hands_on(ctx, ["Checker: Check it."], "It takes fourteen days.")
      item = ctx.lead |> say!(ctx.admin) |> wakes()
      assert %{state: :answered, answer: "It takes fourteen days."} = item
      assert [] = part_of(item)

      alone = bot!(ctx, %{name: "Alone"})
      hands_on(ctx, ["Lead: Do it."], "Fourteen days.")
      assert %{state: :answered} = alone |> say!(ctx.admin) |> wakes()
      refute told() =~ "You are in a team"
    end

    test "of a guest is held as the guest is", ctx do
      hands_on(ctx, ["Checker: Check it."])
      item = ctx.lead |> hear!() |> wakes()
      assert [part] = part_of(item)
      assert %{from_id: nil, guest: "chat:42", room: "7", talk: nil} = part
      answers(ctx, "Checked.")
      %{run_id: run_id} = wakes(part)
      told()
      assert Guests.run?(run_id, ctx.site.id)
    end
  end

  describe "three wakes with no answer" do
    defp stuck(ctx) do
      item = say!(ctx.lead, ctx.admin)

      Enum.reduce(1..3, item, fn _wake, item ->
        hands_on(ctx, ["Checker: Check it again."])
        item = wakes(item)
        for part <- part_of(item), is_nil(part.ended_at), do: act!(part, :close, %{}, ctx.admin)
        drain_only(:gather)
        now(item)
      end)
    end

    test "ask the person who answers for the team", ctx do
      owner = person!(ctx, ["admin:dashboard:automation:bots:write"])
      set!(ctx.team, %{owner_id: owner.id}, ctx.admin)
      item = stuck(ctx)
      assert %{state: :person, wakes: 3} = item
      assert [_, _] = part_of(item)
      assert [%{type: "automation:bot:person"}] = notices(owner)
      assert %{"did" => "stuck", "who" => "Lead"} = List.last(item.trail)
      assert_received {[_, _, :stuck], _ref, _count, %{goes: :person}}

      # A person gives it to the bot once more, and it counts from the start.
      assert %{state: :waiting, wakes: 0, bot_id: to} =
               act!(item, :give, %{bot_id: ctx.checker.id}, ctx.admin)

      assert to == ctx.checker.id
    end

    test "tell the lead, when the team says so", ctx do
      set!(ctx.team, %{stuck: :lead, depth: 3}, ctx.admin)
      writer = bot!(ctx, %{name: "Writer", job: "Writes.", team_id: ctx.team.id})
      item = say!(ctx.checker, ctx.admin)

      item =
        Enum.reduce(1..3, item, fn _wake, item ->
          hands_on(ctx, ["Writer: Write it."])
          item = wakes(item)
          for part <- part_of(item), is_nil(part.ended_at), do: act!(part, :close, %{}, ctx.admin)
          drain_only(:gather)
          now(item)
        end)

      assert writer.id
      assert %{state: :waiting, wakes: 0, bot_id: to} = item
      assert to == ctx.lead.id
      assert_received {[_, _, :stuck], _ref, _count, %{goes: :lead}}
    end
  end

  describe "a person who takes the item" do
    test "stops what is out, however deep", ctx do
      bot!(ctx, %{name: "Writer", job: "Writes.", team_id: ctx.team.id})
      hands_on(ctx, ["Checker: Check it."])
      item = ctx.lead |> say!(ctx.admin) |> wakes()
      assert [part] = part_of(item)
      hands_on(ctx, ["Writer: Write it."])
      part = wakes(part)
      assert %{state: :parts} = part
      assert [deepest] = part_of(part)
      {:ok, deepest} = Wakes.begin(deepest)

      act!(item, :answer, %{answer: "Fourteen days."}, ctx.admin)
      drain_only(:left_over)
      assert %{state: :closed, note: note} = now(part)
      assert note =~ "went on without it"
      assert %{state: :closed} = now(deepest)

      assert %{state: :cancelled} =
               Ash.get!(Run, deepest.run_id, action: :read_any, authorize?: false)

      assert %{state: :answered, answer: "Fourteen days."} = now(item)
    end

    test "opens the item again, not a part of it", ctx do
      hands_on(ctx, ["Checker: Check it."])
      item = ctx.lead |> say!(ctx.admin) |> wakes()
      assert [part] = part_of(item)
      act!(part, :close, %{}, ctx.admin)
      act!(item, :close, %{}, ctx.admin)

      assert {:error, error} = Scope.update(now(part), :reopen, %{}, ctx.admin)
      assert Exception.message(error) =~ "part of another item"
      assert %{state: :waiting, wakes: 0} = act!(item, :reopen, %{}, ctx.admin)
    end
  end
end
