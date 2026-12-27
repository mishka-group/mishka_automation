# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Work do
  @moduledoc """
  What a machine works on (#71, design board Machine), as `reader` may read it: how many tasks it took
  and of which kind, how today's ended, and the ones on it now.

  A task is on a machine when its agent has it or had it last, and on the server runner also when it
  checked what was handed in (`MishkaAutomation.CodingTask`'s `on_machine?`). Two reads: one for every
  number, one for the rows of "On it now".
  """

  require Ash.Query

  import Ash.Expr

  alias MishkaAutomation.{CodingMachine, CodingSubmit, CodingTask}
  alias MishkaAutomation.Knowledge.Sources, as: Clock
  alias MishkaAutomation.Run.List, as: Runs

  @rows 4
  @moving [:claimed, :planning, :writing, :checking, :opening]

  @typedoc "Every task it took, by kind; the ones on it now, the latest call first; and today's, by how they ended."
  @type t :: %{
          all: non_neg_integer(),
          factory: non_neg_integer(),
          step: non_neg_integer(),
          eval: non_neg_integer(),
          on_it: non_neg_integer(),
          now: [CodingTask.t()],
          today: %{
            all: non_neg_integer(),
            done: non_neg_integer(),
            failed: non_neg_integer(),
            stopped: non_neg_integer(),
            open: non_neg_integer()
          }
        }

  @doc "How many rows \"On it now\" shows."
  @spec rows() :: pos_integer()
  def rows, do: @rows

  @doc "What `machine` works on, as `reader` may read it."
  @spec read(CodingMachine.t(), map()) :: t()
  def read(machine, reader) do
    tasks =
      Ash.Query.for_read(CodingTask, :on_machine, %{machine_id: machine.id},
        actor: reader,
        tenant: machine.site_id
      )

    numbers = tasks |> Ash.Query.unset(:sort) |> Ash.aggregate!(numbers(machine))

    %{
      all: numbers.all,
      factory: numbers.all - numbers.step - numbers.eval,
      step: numbers.step,
      eval: numbers.eval,
      on_it: numbers.on_it,
      now: now(tasks, machine, numbers.on_it),
      today: today(numbers)
    }
  end

  defp numbers(machine) do
    since = Clock.day_start(DateTime.utc_now(), Runs.zone(machine.site_id))
    today = expr(last_call_at >= ^since)

    [
      {:all, :count, []},
      {:step, :count, only(expr(kind == :step))},
      {:eval, :count, only(expr(kind == :eval))},
      {:on_it, :count, only(on_it(machine))},
      {:today, :count, only(today)},
      {:done, :count, only(expr(^today and state == :done))},
      {:failed, :count, only(expr(^today and state == :failed))},
      {:stopped, :count, only(expr(^today and state == :stopped))}
    ]
  end

  defp only(filter), do: [query: [filter: filter]]

  # The server runner holds what it checks, any other machine what its agent claimed.
  defp on_it(%{kind: :server, id: id}),
    do:
      expr(
        exists(CodingSubmit, task_id == parent(id) and checker_id == ^id and state == :checking)
      )

  defp on_it(%{id: id}), do: expr(machine_id == ^id and state in ^@moving)

  defp now(_tasks, _machine, 0), do: []

  defp now(tasks, machine, _some) do
    tasks
    |> Ash.Query.filter(^on_it(machine))
    |> Ash.Query.limit(@rows)
    |> Ash.read!()
  end

  defp today(%{today: all, done: done, failed: failed, stopped: stopped}),
    do: %{
      all: all,
      done: done,
      failed: failed,
      stopped: stopped,
      open: all - done - failed - stopped
    }
end
