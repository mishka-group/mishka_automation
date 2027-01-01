# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.FanOut do
  @moduledoc """
  Starts the steps after it side by side: every edge it has goes on at once, and a
  `MishkaAutomation.StepType.Join` waits for them. A group whose steps run together compiles to
  one (`MishkaAutomation.Workflow.Draft.compile/1`), and it is the only step type a
  `MishkaAutomation.Workflow.Definition` lets lead one outcome to several places.

  The engine opens a gate and one branch per edge (`MishkaAutomation.Engine.Branches`), and the run
  waits at the join until the gate closes.
  """

  use MishkaAutomation.StepType,
    key: "fan_out",
    label: "Fan out",
    summary: "Starts the steps after it at the same time.",
    kind: :branch,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"]

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "parallel, split, side by side, same time"

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end
