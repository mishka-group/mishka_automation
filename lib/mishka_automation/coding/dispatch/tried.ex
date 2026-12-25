# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Tried do
  @moduledoc """
  What the site knows of the last attempt it sent to a runner (#24), kept in `tried` of the task
  (`MishkaAutomation.CodingTask`). `next/3` makes the one of the next attempt, and what the task cost
  before goes on in it.

  | Field | What it is |
  |---|---|
  | `machine`, `attempt`, `sent` | who has it, and since when (unix seconds) |
  | `over` | whether the runner said that this attempt ended |
  | `line` | the number of the last line it told |
  | `turns`, `cost` | of the attempts before |
  | `dollars` | what the attempts before count against the limit of the task, and `counted` what this one does |
  | `model` | `name` as the machine names it, `provider` and `id` as the price list does, and its `price` |
  | `tokens`, `refused` | as the last report named them (`MishkaAutomation.Coding.Report`) |
  | `kept` | the tokens that are in the spend of the site already |
  """

  use GuardedStruct

  alias MishkaAutomation.Shapes

  guardedstruct do
    field :machine, String.t()
    field :attempt, integer(), default: 0
    field :sent, integer(), default: 0
    field :over, boolean(), default: false
    field :line, integer(), default: 0
    field :turns, integer(), default: 0
    field :cost, String.t(), default: "0"
    field :dollars, number(), default: 0.0
    field :counted, number(), default: 0.0
    field :model, map(), default: %{}
    field :tokens, list(map()), default: []
    field :kept, list(map()), default: []
    field :refused, list(map()), default: []
  end

  @doc "What is known of the last attempt of `task`."
  @spec of(map()) :: t()
  def of(%{tried: kept}) do
    {:ok, tried} = builder(kept)

    # What it holds of a model and its tokens keeps the names it was written with.
    %{
      tried
      | model: kept["model"] || %{},
        tokens: kept["tokens"] || [],
        kept: kept["kept"] || [],
        refused: kept["refused"] || []
    }
  end

  @doc "Whether `tried` is the attempt `task` is in."
  @spec this?(t(), map()) :: boolean()
  def this?(tried, task),
    do: tried.attempt == task.attempt and tried.machine == task.machine_id

  @doc "The next attempt of `task`, by `machine` with `model`. The first after a claim has the claim's number."
  @spec next(map(), map(), map()) :: t()
  def next(task, machine, model) do
    tried = of(task)
    {:ok, fresh} = builder(%{})

    %{
      fresh
      | machine: machine.id,
        attempt: if(tried.attempt == task.attempt, do: task.attempt + 1, else: task.attempt),
        sent: System.os_time(:second),
        turns: task.turn,
        cost: to_string(task.cost),
        dollars: tried.dollars + tried.counted,
        model: Shapes.to_data(model)
    }
  end

  @doc "`tried` as the task keeps it."
  @spec kept(t()) :: map()
  def kept(tried), do: Shapes.to_data(tried)
end
