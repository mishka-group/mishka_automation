# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Held do
  @moduledoc """
  A step type for engine tests that waits for room in a budget (#287) without a model call: it
  asks for it as often as `holds` says (on its item, else on the run's input), then answers how
  many times it was called and what it woke with. The run's input names what holds it (`held_by`)
  and what its call may cost (`amount`, $1.50 unless given). Woken and held again, it hands on a
  checkpoint. `calls/1` counts its calls by their stable key.
  """
  use MishkaAutomation.StepType,
    key: "test.held",
    label: "Held",
    summary: "Waits for room in a budget as often as the test says.",
    kind: :tool,
    effect: :none,
    repeat: :keyed,
    waits: true,
    outcomes: ["ok"]

  @table :automation_test_held

  @impl Jido.Action
  def run(%{input: %{"input" => given} = input}, context) do
    calls = :ets.update_counter(@table, context[:key], 1, {context[:key], 0})
    holds = get_in(input, ["item", "holds"]) || given["holds"] || 0

    case calls > holds do
      true -> {:ok, %{outcome: "ok", output: %{"calls" => calls, "resume" => context[:resume]}}}
      false -> {:ok, %{wait: handed_on(%{budget: hold(given)}, calls, context[:resume])}}
    end
  end

  defp hold(given),
    do: %{
      id: given["held_by"],
      amount: Decimal.new(given["amount"] || "1.50"),
      said: "Held: the site's budget of the month is spent."
    }

  defp handed_on(wait, _calls, nil), do: wait
  defp handed_on(wait, calls, _woke), do: Map.put(wait, :checkpoint, %{"calls" => calls})

  @doc "Makes its count empty, made once per suite."
  @spec reset() :: :ok
  def reset do
    if :ets.whereis(@table) == :undefined, do: :ets.new(@table, [:named_table, :public, :set])
    :ets.delete_all_objects(@table)
    :ok
  end

  @doc "How many times the step of the stable key `key` was called."
  @spec calls(String.t()) :: non_neg_integer()
  def calls(key), do: :ets.lookup_element(@table, key, 2, 0)
end
