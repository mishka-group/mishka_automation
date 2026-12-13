# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Actions do
  @moduledoc """
  The core step family `actions`: steps that reach another system or the CMS, every `kind: :tool`
  step type no later family claims first (the ones `MishkaAutomation.StepFamily.Messages` names
  sit on Messages).
  """
  use MishkaAutomation.StepFamily,
    key: "actions",
    label: "Actions",
    summary: "Steps that reach another system or the CMS.",
    tone: :cms

  @impl true
  def member?(%{kind: kind}), do: kind == :tool
end
