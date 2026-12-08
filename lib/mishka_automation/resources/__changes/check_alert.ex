# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CheckAlert do
  @moduledoc """
  One check of a `MishkaAutomation.Alert` (its `:check` trigger, once a minute): counts its
  matching lines and does what `MishkaAutomation.Alert.Watch.decide/4` says. Telling its people
  writes `told_at` and clears the windows kept overnight; keeping one in quiet hours adds it to
  `held` with `held_at`. A check with nothing to do writes nothing, so no broadcast follows it.

  The bell's messages are sent after the alert is written, so a failed write tells nobody twice.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Alert.Watch

  @told [:mishka_cms, :automation_alert, :told]

  @doc "The telemetry event of people told, see `MishkaAutomation.Alert`."
  @spec told_event() :: [atom()]
  def told_event, do: @told

  @impl true
  def change(changeset, _opts, _context) do
    alert = changeset.data
    now = DateTime.utc_now()
    count = Watch.count(alert, now)
    zone = MishkaAutomation.Run.List.zone(alert.site_id)

    case Watch.decide(alert, count, now, zone) do
      :hold ->
        Changeset.force_change_attributes(changeset, held: alert.held + 1, held_at: now)

      :none ->
        changeset

      kind ->
        changeset
        |> Changeset.force_change_attributes(told_at: now, held: 0, held_at: nil)
        |> Changeset.after_action(fn _changeset, saved ->
          told(alert, kind, count)
          {:ok, saved}
        end)
    end
  end

  defp told(alert, kind, count) do
    :ok = Watch.tell(alert, kind, count)
    lines = if kind == :morning, do: alert.held, else: count

    :telemetry.execute(@told, %{lines: lines}, %{
      alert_id: alert.id,
      site_id: alert.site_id,
      held?: kind == :morning
    })
  end
end
