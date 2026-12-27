# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Tick do
  @moduledoc """
  A schedule's time came (`MishkaAutomation.Trigger :tick`). On time (less than 90 seconds late) it
  fires once (`MishkaAutomation.fire_trigger/3`) and its next time is the next one from now. A
  time the server missed follows the trigger's rule (`missed`):

    * `once`: it fires once now, and its next time is the next one from now;
    * `skip`: it fires nothing, and its next time is the next one from now;
    * `each`: it fires once for the missed time, and its next time is the one after it, so each
      tick catches up one missed time.

  A workflow that is not live starts nothing and writes no signal: its schedule only moves on, so
  a paused workflow fills no log and runs nothing it missed while paused once it is turned on
  (the missed times passed while it was paused are skipped).

  The signal's id is the trigger and the time it was due, so a job that is tried again never
  starts a second run. The run's input says when it was due (`scheduled_for`) and the time it
  covers from (`since`): when the schedule last started a run, or a day before it was due for its
  first run, so a step that reads "what is new" (a read tool's `since`,
  `MishkaAutomation.StepType.ToolCall`) reads from there.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.{Plugins, SiteClock}

  @engine %{private: %{ash_oban?: true}}
  @late 90

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &tick/1)

  defp tick(changeset) do
    trigger = changeset.data
    {:ok, module} = Plugins.fetch(:trigger_types, trigger.type)
    now = DateTime.utc_now()
    due = trigger.next_at || now

    workflow =
      MishkaAutomation.Workflow
      |> Ash.get!(trigger.workflow_id, tenant: trigger.site_id, authorize?: false)

    {fire?, from} =
      plan(workflow, trigger.settings["missed"] || "once", DateTime.diff(now, due), due, now)

    fired =
      case fire? do
        true ->
          id = "#{trigger.id}:#{DateTime.to_iso8601(due)}"

          payload = %{
            "scheduled_for" => DateTime.to_iso8601(due),
            "since" => DateTime.to_iso8601(since(trigger, due))
          }

          given = %{source: module.info().source, event_id: id, payload: payload}
          MishkaAutomation.fire_trigger(trigger, given, tenant: trigger.site_id, context: @engine)

        false ->
          nil
      end

    changeset
    |> Changeset.force_change_attribute(
      :next_at,
      module.next_at(SiteClock.settled(trigger.settings, trigger.site_id), from)
    )
    |> last(fired, now)
  end

  defp since(%{last_fired_at: %DateTime{} = last}, _due), do: last
  defp since(_trigger, due), do: DateTime.add(due, -1, :day)

  defp plan(%{state: state}, _missed, _late, _due, now) when state != :active, do: {false, now}
  defp plan(_workflow, _missed, late, _due, now) when late < @late, do: {true, now}
  defp plan(_workflow, "skip", _late, _due, now), do: {false, now}
  defp plan(_workflow, "each", _late, due, _now), do: {true, due}
  defp plan(_workflow, _once, _late, _due, now), do: {true, now}

  defp last(changeset, {:ok, %{outcome: :started}}, now),
    do: Changeset.force_change_attribute(changeset, :last_fired_at, now)

  defp last(changeset, _fired, _now), do: changeset
end
