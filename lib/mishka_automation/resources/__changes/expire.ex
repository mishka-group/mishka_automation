# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Expire do
  @moduledoc """
  `MishkaAutomation.Wait :expire`: its time came. What it does depends on the run or branch that
  waits on it, read once in the action:

    * it waits: the wait expires and wakes it (`MishkaAutomation.Resources.Changes.EmitWaitEnded`);
    * it has ended (its gate skipped it, its run finished, failed or was stopped): the wait closes as
      `cancelled` and wakes nothing. The gate's or the run's own close would have closed it after
      commit; a time that comes first is not an error, and the scheduler stops picking it;
    * its job has not parked it yet (a short delay or backoff whose time came while the job that
      opened it still writes): the wait stays open, and the trigger's scheduler looks again at the
      next minute.

  ## Telemetry

  `[:mishka_cms, :automation_wait, :skipped]` when the time came and woke nothing, with
  `:site_id`, `:run_id`, `:wait_id` and `:why` (`:waiter_ended` or `:waiter_busy`); measurement
  `:count` (`1`).
  """

  use Ash.Resource.Change

  @ended [:succeeded, :failed, :cancelled, :skipped]

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case changeset.data |> waiter() |> waits() do
        :waiting -> changeset
        why -> skip(changeset, why)
      end
    end)
  end

  defp waiter(%{branch_id: nil} = wait), do: read(MishkaAutomation.Run, wait.run_id, wait)
  defp waiter(wait), do: read(MishkaAutomation.Branch, wait.branch_id, wait)

  defp read(resource, id, wait),
    do: Ash.get(resource, id, action: :engine_read, tenant: wait.site_id, authorize?: false)

  defp waits({:ok, %{state: :waiting}}), do: :waiting
  defp waits({:ok, %{state: state}}) when state in @ended, do: :waiter_ended
  defp waits({:ok, _not_parked_yet}), do: :waiter_busy
  defp waits({:error, _gone}), do: :waiter_ended

  defp skip(changeset, why) do
    wait = changeset.data

    :telemetry.execute([:mishka_cms, :automation_wait, :skipped], %{count: 1}, %{
      site_id: wait.site_id,
      run_id: wait.run_id,
      wait_id: wait.id,
      why: why
    })

    Ash.Changeset.force_change_attribute(changeset, :state, state_after(why))
  end

  defp state_after(:waiter_ended), do: :cancelled
  defp state_after(:waiter_busy), do: :open
end
