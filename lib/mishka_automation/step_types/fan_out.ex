# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.FanOut do
  @moduledoc """
  Starts the steps after it side by side: every edge it has goes on at once, and a
  `MishkaAutomation.StepTypes.Join` waits for them. A group whose steps run together compiles to
  one (`MishkaAutomation.Workflow.Draft.compile/1`), and it is the only step type a
  `MishkaAutomation.Workflow.Definition` lets lead one outcome to several places.

  The engine opens a gate and one branch per edge (`MishkaAutomation.Engine.Branches`), and the run
  waits at the join until the gate closes.
  """

  use MishkaAutomation.StepType,
    key: "fan_out",
    kind: :branch,
    effect: :none,
    outcomes: ["ok"]

  @impl MishkaAutomation.StepType
  def label, do: gettext("Fan out")

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Starts the steps after it at the same time.")

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end
