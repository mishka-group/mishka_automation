# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotSchedule do
  @moduledoc """
  A bot's own schedule (`schedule` of `MishkaAutomation.Bot`, a cron line in the time zone of its site):

    * on a write of the bot, `next_wake_at` is the next time after now, so a time that passed while it was paused
      or archived is not made up for (`MishkaAutomation.Resources.Actions.FollowZone` sets it again when the
      site's zone changes);
    * with `due: true` (the bot's trigger `:on_schedule`) the time came: its job is put in its mailbox, with one reason
      for all of its times (`wake_key`), so two that wait are one wake, and the next time is set.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Mail
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.Clock

  @doc "The reason of a wake its own schedule asked for."
  @spec wake_key() :: String.t()
  def wake_key, do: "schedule"

  @impl true
  def change(changeset, opts, _context) do
    changeset
    |> Changeset.before_action(&timed/1)
    |> then(
      &if opts[:due],
        do: Changeset.after_action(&1, fn _changeset, bot -> heard(bot) end),
        else: &1
    )
  end

  defp timed(changeset) do
    case Changeset.get_attribute(changeset, :schedule) do
      nil -> Changeset.force_change_attribute(changeset, :next_wake_at, nil)
      cron -> changeset |> next(cron) |> then(&set(changeset, &1))
    end
  end

  defp next(changeset, cron) do
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.tenant
    Clock.next(cron, SiteClock.zone(site_id))
  end

  defp set(changeset, nil),
    do:
      Changeset.add_error(changeset,
        field: :schedule,
        message: gettext("This is no time a schedule can keep.")
      )

  defp set(changeset, at), do: Changeset.force_change_attribute(changeset, :next_wake_at, at)

  defp heard(bot) do
    with {:ok, _item} <-
           Mail.hear(bot.site_id, %{
             bot_id: bot.id,
             text: bot.job,
             kind: :work,
             wake_key: wake_key()
           }),
         do: {:ok, bot}
  end
end
