# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Lane do
  @moduledoc """
  The lane a step runs in (ADR 0105): `:work` for a step that does something here, `:call` for one that
  waits for an answer from the network, such as an agent for its model. A step type says its own
  (`MishkaAutomation.StepType`, `:lane`).

  | Lane | Queue | Counted by |
  |---|---|---|
  | `:work` | `automation_runs` for a run, `automation_branches` for a branch | "Steps at once" |
  | `:call` | `automation_calls`, for both | "Model calls at once" |

  A job runs only the steps of its own lane. Before one of the other lane it ends and queues its successor
  there (`MishkaAutomation.Engine.Walk`), so a run hops between the queues and has one job over both. Every job
  something else queues (a start, a wake, the scheduler) begins in the work lane.
  """

  alias MishkaAutomation.Plugins

  @calls :automation_calls

  @type t :: :work | :call

  @doc "The queue of the call lane."
  @spec calls() :: atom()
  def calls, do: @calls

  @doc "The lane of a stored `step`, by its type; `:work` for a type that is gone."
  @spec of_step(map()) :: t()
  def of_step(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).lane
      :error -> :work
    end
  end

  @doc """
  The lane of the jobs of `queue`, or nil without one: work no queue runs takes every step.

      iex> Enum.map(["automation_runs", "automation_calls", nil], &MishkaAutomation.Engine.Lane.of_queue/1)
      [:work, :call, nil]
  """
  @spec of_queue(String.t() | nil) :: t() | nil
  def of_queue(nil), do: nil
  def of_queue(queue), do: if(queue == Atom.to_string(@calls), do: :call, else: :work)

  @doc "The queue of the job whose action has `context`, or nil when no queue runs it."
  @spec queue(map()) :: String.t() | nil
  def queue(%{ash_oban: %{job: %{queue: queue}}}), do: queue
  def queue(_context), do: nil

  @doc "What a job of `lane` takes as it is queued: the work lane's queue is the trigger's own."
  @spec job(t()) :: keyword()
  def job(:call), do: [queue: @calls]
  def job(:work), do: []
end
