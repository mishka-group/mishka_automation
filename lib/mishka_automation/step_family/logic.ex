# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Logic do
  @moduledoc """
  The core step family `logic`: conditions, waits and the steps that split and join a run. The
  steps a group's rules make for it (`caught`, `recover`) are not offered.
  """
  use MishkaAutomation.StepFamily,
    key: "logic",
    label: "Logic",
    summary: "Conditions, waits, and steps that split and join a run.",
    tone: :action

  @made ~w(caught recover)

  @impl true
  def member?(%{key: key}) when key in @made, do: false
  def member?(%{kind: kind}), do: kind in [:branch, :auto]
end
