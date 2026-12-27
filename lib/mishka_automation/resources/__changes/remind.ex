# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Remind do
  @moduledoc """
  A card's reminder (#30), run by the `:remind` trigger once its `remind_at` has come: the people
  who may answer it are told again (`MishkaAutomation.Decisions.Notices.reminder/3`, the emails once
  the change committed), the count of reminders grows, and the next one is set (ADR 0097).

  The first comes after the card's workflow's `remind_after_minutes`, else the site's
  `remind_after` (`MishkaAutomation.Decisions.Settings.of_card/1`), and
  the time to the next doubles: with 30 minutes at 30, 90 and 210 minutes. After the site's
  `remind_most` reminders none is set, and the card is quiet until it ends. A card that had as many
  already, or whose time became `0` (never), sends nothing and is not looked at again; so does one
  nobody may answer (`MishkaAutomation.Knowledge.ShareCard.answerable?/1`).

  The time is the changeset's `context.now`, else now. In the quiet hours of the site's time zone
  (`MishkaAutomation.Decisions.Settings.quiet?/3`, `MishkaAutomation.Run.List.zone/1`) nothing is
  sent or counted: the reminder moves to their end. The card's end time never moves.

  ## Telemetry

    * `[:mishka_cms, :automation_card, :reminded]` when a reminder is sent, with `:site_id`,
      `:wait_id`; measurement `:sent` (the reminders the card has had).
    * `[:mishka_cms, :automation_card, :held]` when the quiet hours hold one, with `:site_id`,
      `:wait_id`; measurement `:count` (`1`).
    * `[:mishka_cms, :automation_card, :reminders_ended]` when a card due for one may have no more,
      with `:site_id`, `:wait_id`; measurement `:sent` (the reminders the card has had).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Decisions.{Notices, Settings}
  alias MishkaAutomation.Knowledge.ShareCard

  @impl true
  def change(changeset, _opts, _context) do
    now = changeset.context[:now] || DateTime.utc_now()
    wait = changeset.data
    defaults = Settings.of_card(wait)
    zone = MishkaAutomation.Run.List.zone(wait.site_id)

    cond do
      ended?(wait, defaults) or not ShareCard.answerable?(wait) -> finish(changeset)
      Settings.quiet?(now, defaults, zone) -> hold(changeset, Settings.quiet_end(now, zone))
      true -> send_one(changeset, wait, defaults, now)
    end
  end

  defp ended?(_wait, %{remind_after: 0}), do: true
  defp ended?(%{reminders_sent: sent}, %{remind_most: most}), do: sent >= most

  defp finish(changeset) do
    changeset
    |> Ash.Changeset.force_change_attribute(:remind_at, nil)
    |> Ash.Changeset.after_action(fn _changeset, wait ->
      :telemetry.execute(
        [:mishka_cms, :automation_card, :reminders_ended],
        %{sent: wait.reminders_sent},
        meta(wait)
      )

      {:ok, wait}
    end)
  end

  defp hold(changeset, until) do
    changeset
    |> Ash.Changeset.force_change_attribute(:remind_at, until)
    |> Ash.Changeset.after_action(fn _changeset, wait ->
      :telemetry.execute([:mishka_cms, :automation_card, :held], %{count: 1}, meta(wait))
      {:ok, wait}
    end)
  end

  defp send_one(changeset, wait, defaults, now) do
    sent = wait.reminders_sent + 1

    changeset
    |> Ash.Changeset.force_change_attributes(%{
      reminders_sent: sent,
      remind_at: next(now, defaults, sent)
    })
    |> Ash.Changeset.after_action(fn _changeset, wait ->
      rung = Notices.reminder(wait, defaults.remind_after, now)

      :telemetry.execute(
        [:mishka_cms, :automation_card, :reminded],
        %{sent: wait.reminders_sent},
        meta(wait)
      )

      {:ok, Ash.Resource.put_metadata(wait, :rung, rung)}
    end)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, wait} = done ->
        Notices.email_reminder(wait, Ash.Resource.get_metadata(wait, :rung))
        done

      _changeset, failed ->
        failed
    end)
  end

  defp next(_now, %{remind_most: most}, sent) when sent >= most, do: nil

  defp next(now, %{remind_after: minutes}, sent),
    do: DateTime.add(now, minutes * Integer.pow(2, sent), :minute)

  defp meta(wait), do: %{site_id: wait.site_id, wait_id: wait.id}
end
