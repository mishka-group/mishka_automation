# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Merge do
  @moduledoc """
  Two copies of one receipt put together (#85), so evidence that came late is never lost, whichever
  node had it. Pure, on the attributes a receipt is saved with.

    * `copy/2`: a newer copy of the receipt from the node that ran the operation.
    * `report/3`: one stage that another node saw, such as a job that ended there. The stage keeps
      that node's name under `"node"`.

  A stage only moves forward: one that waits or was not reached takes an answer, and an answer is
  never replaced by none. A report never replaces an answer at all, so a failed stage stays failed
  and a failed receipt is never made verified by one. Of two answers of the receipt's own node the
  later one holds, as in the core: a job that failed once and passed when it was tried again passed.

  The status is the core's rule on the merged stages (`MishkaCmsCore.Agent.Receipt.public_status/2`),
  never one of its own.
  """

  alias MishkaCmsCore.Agent.Receipt, as: CoreReceipt

  @doc "`copy` with the answers of `saved` it does not have."
  @spec copy(map(), map()) :: map()
  def copy(saved, copy) do
    before = Map.new(saved.stages, &{&1["name"], &1})
    stages = Enum.map(copy.stages, &answer(before[&1["name"]], &1))

    case stages == copy.stages do
      true -> copy
      false -> stood(copy, stages, [saved.evidence_at])
    end
  end

  defp answer(nil, stage), do: stage
  defp answer(%{"status" => "unverified"}, stage), do: stage
  defp answer(saved, %{"status" => "unverified"}), do: saved
  defp answer(saved, stage), do: if(at(saved) > at(stage), do: saved, else: stage)

  defp at(stage), do: stage["at"] || ""

  @doc """
  `receipt` with the stage `node` reports for it, or `:unchanged` when it has no such stage, or one
  that has its answer already.
  """
  @spec report(map(), map(), String.t()) :: map() | :unchanged
  def report(receipt, stage, node) do
    case Enum.find_index(receipt.stages, &waits_for?(&1, stage)) do
      nil ->
        :unchanged

      index ->
        stages = List.update_at(receipt.stages, index, &reported(&1, stage, node))
        stood(receipt, stages, [receipt.evidence_at])
    end
  end

  defp waits_for?(%{"status" => "unverified"} = waiting, stage),
    do: waiting["kind"] == stage["kind"] and waiting["key"] == stage["key"]

  defp waits_for?(_answered, _stage), do: false

  # Its name, its layer and what it does not prove are the receipt's own.
  defp reported(waiting, stage, node) do
    stage
    |> Map.merge(Map.take(waiting, ["name", "layer", "limits"]))
    |> Map.put("node", node)
  end

  defp stood(receipt, stages, times) do
    newest =
      stages
      |> Enum.map(& &1["at"])
      |> Enum.concat(times)
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&time/1)
      |> Enum.max(DateTime)

    %{
      receipt
      | stages: stages,
        status: CoreReceipt.public_status(stages, receipt.required),
        evidence_at: newest
    }
  end

  defp time(%DateTime{} = at), do: at

  defp time(at) when is_binary(at) do
    {:ok, time, _offset} = DateTime.from_iso8601(at)
    time
  end
end
