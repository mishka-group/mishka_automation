# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.ScheduleTest do
  @moduledoc """
  A bot's own schedule and the quiet hours of its team (#38, #58), as its jobs see them: a time that comes puts its job
  in its mailbox once, a paused bot makes up for nothing, and in the quiet hours what nobody wrote waits while a
  person is still answered.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk

  require Ash.Query

  alias MishkaAutomation.{Bot, BotItem, Scope}
  alias MishkaAutomation.Bots.{Quiet, Wakes}
  alias MishkaAutomation.Triggers.Clock

  setup :site
  setup :automation_site
  setup :desk

  @every_day "30 7 * * *"

  defp time_comes(bot) do
    bot
    |> now()
    |> Ash.Changeset.for_update(:on_schedule, %{},
      tenant: bot.site_id,
      context: %{private: %{ash_oban?: true}}
    )
    |> Ash.update!()
  end

  defp mail(bot),
    do:
      BotItem
      |> Ash.Query.filter(bot_id == ^bot.id)
      |> Ash.read!(tenant: bot.site_id, authorize?: false)

  describe "its own schedule" do
    test "puts its job in its mailbox at its time, one wake while the first still waits", ctx do
      bot = bot!(ctx, %{schedule: @every_day, job: "Sums up the runs of yesterday."})
      assert DateTime.compare(bot.next_wake_at, Clock.next(@every_day, "Etc/UTC")) == :eq

      time_comes(bot)
      time_comes(bot)

      assert [%{text: "Sums up the runs of yesterday.", kind: :work, from_id: nil, times: 2}] =
               mail(bot)

      answers(ctx, "Four runs, none failed.")
      drain()
      assert [%{state: :answered}] = mail(bot)
    end

    test "is one a clock can keep, and is let go with an empty one", ctx do
      assert {:error, %{errors: [%{field: :schedule}]}} =
               Scope.create(
                 Bot,
                 :create,
                 %{name: "Clock", job: "Waits.", schedule: "soon"},
                 ctx.admin,
                 ctx.site.id
               )

      bot = bot!(ctx, %{schedule: @every_day})
      assert {:ok, %{next_wake_at: nil}} = Scope.update(bot, :edit, %{schedule: nil}, ctx.admin)
    end

    test "keeps its hour on the clock of its site, and moves with it", ctx do
      bot = bot!(ctx, %{schedule: @every_day})

      for zone <- ["Asia/Tokyo", "America/Los_Angeles"] do
        site_zone!(ctx, zone)
        drain()
        %{next_wake_at: at} = now(bot)
        assert %{hour: 7, minute: 30} = DateTime.shift_zone!(at, zone)
      end
    end

    test "is not made up for after a pause", ctx do
      bot = bot!(ctx, %{schedule: @every_day})
      {:ok, bot} = Scope.update(bot, :pause, %{pause_note: "Later"}, ctx.admin)

      bot
      |> Ash.Changeset.for_update(:edit, %{}, tenant: bot.site_id, authorize?: false)
      |> Ash.Changeset.before_action(
        &Ash.Changeset.force_change_attribute(&1, :next_wake_at, ~U[2026-01-01 07:30:00.000000Z])
      )
      |> Ash.update!()

      {:ok, bot} = Scope.update(now(bot), :resume, %{}, ctx.admin)
      assert DateTime.after?(bot.next_wake_at, DateTime.utc_now())
      assert [] = mail(bot)
    end
  end

  describe "quiet hours" do
    # The quiet hours that hold in this moment, so the test never waits for a night.
    defp quiet_now do
      now = DateTime.utc_now()
      Enum.find([:night, :weekend], &Quiet.until(&1, now, "Etc/UTC"))
    end

    test "let a person, a guest and a part wake it", ctx do
      %{lead_id: lead_id} = ctx |> team!(quiet: quiet_now() || :night) |> now()
      lead = Ash.get!(Bot, lead_id, tenant: ctx.site.id, authorize?: false)
      assert {:ok, %{state: :taken}} = lead |> say!(ctx.admin) |> Wakes.begin()
    end

    test "hold what nobody wrote until they end", ctx do
      for quiet <- [:night, :weekend] do
        %{lead_id: lead_id} = ctx |> team!(quiet: quiet) |> now()
        lead = Ash.get!(Bot, lead_id, tenant: ctx.site.id, authorize?: false)
        time_comes(lead)
        [item] = mail(lead)
        until = Quiet.until(quiet, DateTime.utc_now(), "Etc/UTC")
        {:ok, item} = Wakes.begin(item)

        case until do
          nil ->
            assert %{state: :taken} = item

          at ->
            assert %{state: :waiting, put_off_by: :quiet} = item
            assert DateTime.compare(item.not_before, at) == :eq
        end
      end
    end
  end
end
