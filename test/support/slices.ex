# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Slices do
  @moduledoc """
  A step type that does its work in five checkpointed calls: each call counts itself under its
  stable key and offset in `MishkaAutomation.Test.Work.effects/0`, and answers `continue` with
  the next offset until the fifth.
  """
  use MishkaAutomation.StepType,
    key: "test.slices",
    label: "Slices",
    summary: "Works in five calls.",
    kind: :tool,
    effect: :undoable,
    repeat: :keyed,
    outcomes: ["ok"]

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
