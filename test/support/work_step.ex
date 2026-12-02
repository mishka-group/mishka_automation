# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.WorkSteps do
  @moduledoc false
  def call(%{types: types} = data),
    do:
      {:reply,
       %{data | types: types ++ [MishkaAutomation.Test.Work, MishkaAutomation.Test.Slices]}}
end

defmodule MishkaAutomation.Test.Work do
  @moduledoc """
  A step type for engine tests, with no network: it counts each call under its stable key (the
  "outside effect", `effects/0`) and answers what it was handed. It fails when its item is a map
  with `"fail"`, or when its step id is in the run's `input.fail_steps`; it fails only its first call
  when its item has `"fail_once"`, or its step id is in `input.fail_once`.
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

    case failure(item, step, input) do
      nil -> {:ok, %{outcome: "ok", output: %{"step" => step, "item" => item}}}
      message -> {:error, message}
    end
  end

  defp failure(%{"fail" => true}, _step, _input), do: "item failed"

  defp failure(%{"fail_once" => tag}, _step, _input) when is_binary(tag),
    do: if(first?(tag), do: "item failed once")

  defp failure(_item, step, input) do
    cond do
      step in (get_in(input, ["input", "fail_steps"]) || []) -> "step #{step} failed"
      step in (get_in(input, ["input", "fail_once"]) || []) and first?(step) -> "failed once"
      true -> nil
    end
  end

  defp first?(tag), do: :ets.update_counter(@table, {:once, tag}, 1, {{:once, tag}, 0}) == 1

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
  def effects,
    do: for({key, calls} <- :ets.tab2list(@table), is_binary(key), into: %{}, do: {key, calls})
end

defmodule MishkaAutomation.Test.Slices do
  @moduledoc """
  A step type that does its work in five checkpointed calls: each call counts itself under its
  stable key and offset in `MishkaAutomation.Test.Work.effects/0`, and answers `continue` with
  the next offset until the fifth.
  """
  use MishkaAutomation.StepType,
    key: "test.slices",
    kind: :tool,
    effect: :outside,
    outcomes: ["ok"]

  @impl MishkaAutomation.StepType
  def label, do: "Slices"

  @impl MishkaAutomation.StepType
  def summary, do: "Works in five calls."

  @impl Jido.Action
  def run(_params, context) do
    offset = get_in(context, [:checkpoint, "offset"]) || 0
    key = "#{context[:key]}:o#{offset}"
    :ets.update_counter(:automation_test_effects, key, 1, {key, 0})

    case offset do
      4 -> {:ok, %{outcome: "ok", output: %{"offset" => offset}}}
      _more -> {:ok, %{continue: %{"offset" => offset + 1}}}
    end
  end
end
