# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Remind do
  @moduledoc """
  A card's reminder (#30), run by the `:remind` trigger once its `remind_at` has come: the people
  who may answer it are told again (`MishkaAutomation.Decisions.Notices.reminder/1`), the count of
  reminders grows, and the next one is set after its workflow's `remind_after_minutes`, else the
  site's `remind_after` (`MishkaAutomation.Decisions.Settings.get/2`, the workflow read in one
  query), or none when it is `0`. The time is the changeset's `context.now`, else now. In the
  quiet hours of the site's time zone (`MishkaAutomation.Decisions.Settings.quiet?/3`,
  `MishkaAutomation.Run.List.zone/1`) nothing is sent: the reminder moves to their end. The
  card's end time never moves.

  ## Telemetry

    * `[:mishka_cms, :automation_card, :reminded]` when a reminder is sent, with `:site_id`,
      `:wait_id`; measurement `:sent` (the reminders the card has had).
    * `[:mishka_cms, :automation_card, :held]` when the quiet hours hold one, with `:site_id`,
      `:wait_id`; measurement `:count` (`1`).
  """

  use Ash.Resource.Change

  require Ash.Query

  alias MishkaAutomation.Decisions.{Notices, Settings}

  @impl true
  def change(changeset, _opts, _context) do
    now = changeset.context[:now] || DateTime.utc_now()
    wait = changeset.data
    defaults = Settings.get(wait.site_id, workflow(wait))

    zone = MishkaAutomation.Run.List.zone(wait.site_id)

    case Settings.quiet?(now, defaults, zone) do
      true -> hold(changeset, Settings.quiet_end(now, zone))
      false -> send_one(changeset, wait, defaults, now)
    end
  end

  defp workflow(%{run_id: nil}), do: nil

  defp workflow(%{run_id: run_id, site_id: site_id}) do
    query =
      MishkaAutomation.Workflow
      |> Ash.Query.filter(exists(runs, id == ^run_id))
      |> Ash.Query.select([:card_wait_hours, :remind_after_minutes])

    case Ash.read_one(query, tenant: site_id, authorize?: false) do
      {:ok, workflow} -> workflow
      {:error, _unread} -> nil
    end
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
    changeset
    |> Ash.Changeset.force_change_attributes(%{
      reminders_sent: wait.reminders_sent + 1,
      remind_at: next(now, defaults.remind_after)
    })
    |> Ash.Changeset.after_action(fn _changeset, wait ->
      Notices.reminder(wait)

      :telemetry.execute(
        [:mishka_cms, :automation_card, :reminded],
        %{sent: wait.reminders_sent},
        meta(wait)
      )

      {:ok, wait}
    end)
  end

  defp next(_now, 0), do: nil
  defp next(now, minutes), do: DateTime.add(now, minutes * 60, :second)

  defp meta(wait), do: %{site_id: wait.site_id, wait_id: wait.id}
end
