# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.WakeInTurn do
  @moduledoc """
  `MishkaAutomation.Run :wake`: the run goes on at once, or, as the run of a bot that is at its runs at
  once by now, in its turn. A bot's run that waits takes no place among them (`Run.takes_slot`), so
  others may have begun since. It then stays `waiting` with `turn_since`, its answer kept in its data, and
  `MishkaAutomation.Resources.Actions.ReleaseHeld` lets it go on (`:go_on`), the longest waiting first.

  Counted under the start lock every start takes (`Fire.lock!/1`), in the transaction of the answer.
  One read more, for a bot's run alone.

  ## Telemetry

    * `[:mishka_cms, :automation_run, :turn_waited]` when a run waits its turn, with `:site_id`,
      `:workflow_id` and `:run_id`.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Actions.Fire

  @event [:mishka_cms, :automation_run, :turn_waited]

  @doc "Attach to it to hear an answered run wait its turn (see the moduledoc)."
  @spec event() :: [atom()]
  def event, do: @event

  @impl true
  def change(%{data: %{started_by_kind: :bot, sandbox: false}} = changeset, _opts, _context) do
    changeset
    |> Changeset.before_action(&in_turn/1)
    |> Changeset.after_action(&told/2)
  end

  def change(changeset, _opts, _context),
    do: Changeset.force_change_attribute(changeset, :state, :running)

  defp in_turn(%{data: run} = changeset) do
    :ok = Fire.lock!(run)

    case Fire.turn_free?(run) do
      true -> Changeset.force_change_attribute(changeset, :state, :running)
      false -> Changeset.force_change_attribute(changeset, :turn_since, DateTime.utc_now())
    end
  end

  defp told(_changeset, %{state: :waiting} = run) do
    :telemetry.execute(@event, %{count: 1}, %{
      site_id: run.site_id,
      workflow_id: run.workflow_id,
      run_id: run.id
    })

    {:ok, run}
  end

  defp told(_changeset, run), do: {:ok, run}
end
