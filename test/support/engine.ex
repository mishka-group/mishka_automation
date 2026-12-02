# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Engine do
  @moduledoc "What engine tests share: running every queued job of the engine's queues."

  @doc """
  Runs every queued job of the run and branch queues, again and again, until a round runs none:
  a branch's end wakes its run, whose job may open another group. Scheduled jobs (a retry's
  backoff) run too when `scheduled: true`.
  """
  @spec drain(keyword()) :: :ok
  def drain(opts \\ []) do
    ran =
      for queue <- [:automation, :automation_branches] do
        %{success: success, failure: failure} =
          Oban.drain_queue(
            queue: queue,
            with_recursion: true,
            with_scheduled: Keyword.get(opts, :scheduled, false)
          )

        success + failure
      end

    if Enum.sum(ran) > 0, do: drain(opts), else: :ok
  end
end
