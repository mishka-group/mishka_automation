# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Join do
  @moduledoc """
  Waits for the steps a `MishkaAutomation.StepTypes.FanOut` or a
  `MishkaAutomation.StepTypes.ForEach` started, then goes on as `ok`. A group whose steps run
  together or for each item ends in one (`MishkaAutomation.Workflow.Draft.compile/1`). Waiting
  for a count and what a failed branch does come with the engine's branches (#12).
  """

  use MishkaAutomation.StepType,
    key: "join",
    kind: :branch,
    effect: :none,
    outcomes: ["ok"]

  @impl MishkaAutomation.StepType
  def label, do: gettext("Join")

  @impl MishkaAutomation.StepType
  def summary, do: gettext("Waits for the steps before it, then goes on.")

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end
