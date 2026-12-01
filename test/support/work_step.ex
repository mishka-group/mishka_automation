# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.WorkSteps do
  @moduledoc false
  def call(%{types: types} = data),
    do: {:reply, %{data | types: types ++ [MishkaAutomation.Test.Work]}}
end

defmodule MishkaAutomation.Test.Work do
  @moduledoc """
  A step type for engine tests, with no network: it counts each call under its stable key (the
  "outside effect", `effects/0`) and answers what it was handed. It fails when its item is a map
  with `"fail"`, or when its step id is in the run's `input.fail_steps`.
  """
  use MishkaAutomation.StepType, key: "test.work", kind: :tool, effect: :outside, outcomes: ["ok"]

  @table :automation_test_effects

  @impl MishkaAutomation.StepType
  def label, do: "Work"

  @impl MishkaAutomation.StepType
  def summary, do: "Counts its calls."

  @impl Jido.Action
  def run(%{input: input}, context) do
    :ets.update_counter(@table, context[:key], 1, {context[:key], 0})
    item = input["item"]
    step = context[:step_id]

    cond do
      is_map(item) and item["fail"] -> {:error, "item failed"}
      step in (get_in(input, ["input", "fail_steps"]) || []) -> {:error, "step #{step} failed"}
      true -> {:ok, %{outcome: "ok", output: %{"step" => step, "item" => item}}}
    end
  end

  @doc "Makes the effects table empty, made once per suite."
  @spec reset() :: :ok
  def reset do
    if :ets.whereis(@table) == :undefined,
      do: :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])

    :ets.delete_all_objects(@table)
    :ok
  end

  @doc "Every stable key with how many times it was called."
  @spec effects() :: %{String.t() => pos_integer()}
  def effects, do: @table |> :ets.tab2list() |> Map.new()
end
