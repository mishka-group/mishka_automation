# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Logic do
  @moduledoc """
  The core step family `logic`: conditions, waits and the steps that split and join a run. The
  steps a group's rules make for it (`caught`, `recover`) are never claimed
  (`MishkaAutomation.StepFamily.made?/1`).
  """
  use MishkaAutomation.StepFamily,
    key: "logic",
    label: "Logic",
    summary: "Conditions, waits, and steps that split and join a run.",
    tone: :action

  @impl true
  def member?(%{kind: kind}), do: kind in [:branch, :auto]
end
