# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.GiveCard do
  @moduledoc """
  Gives a card to someone else (#30): who it was given to, by whom, when and with which note; and
  tells them through the core's notifications (`MishkaCmsCore.Notify`, type
  `automation:card:given`) after the save. The giver may still answer it until someone does.

  Its reminders start again, counted from zero (`MishkaAutomation.Decisions.Settings.of_card/1`): the
  person it goes to was reminded of nothing yet.

  ## Telemetry

  `[:mishka_cms, :automation_card, :given]` after the save, with `:site_id`, `:wait_id`,
  `:run_id`; measurement `:count` (`1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.{Notices, Settings}
  alias MishkaAutomation.Resources.Changes.Helpers

  @impl true
  def change(changeset, _opts, context) do
    to_id = Ash.Changeset.get_argument(changeset, :to_id)
    now = DateTime.utc_now()

    changeset
    |> Ash.Changeset.force_change_attributes(%{
      given_to_id: to_id,
      given_by_id: context.actor && context.actor.id,
      given_at: now,
      given_note: Ash.Changeset.get_argument(changeset, :note),
      reminders_sent: 0
    })
    |> Ash.Changeset.before_action(fn changeset ->
      remind_at = Helpers.remind_at(now, Settings.of_card(changeset.data))
      Ash.Changeset.force_change_attribute(changeset, :remind_at, remind_at)
    end)
    |> Ash.Changeset.after_action(fn _changeset, wait ->
      Notices.given(wait, context.actor)

      :telemetry.execute([:mishka_cms, :automation_card, :given], %{count: 1}, %{
        site_id: wait.site_id,
        wait_id: wait.id,
        run_id: wait.run_id
      })

      {:ok, wait}
    end)
  end
end
