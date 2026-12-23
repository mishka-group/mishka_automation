# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.EmailRefused do
  @moduledoc """
  Automation's plugin on the core's `"mail:failed"` (`MishkaCmsCore.Mail`): the provider refused the
  email of a "Send an email" step for good, so the step's line says it was not sent, and why
  (`MishkaAutomation.StepType.SendEmail.answered/2`).
  """

  use MishkaInstaller.Event.Hook, event: "mail:failed", initial: %{priority: 50}

  alias MishkaAutomation.StepType.SendEmail

  @impl true
  def call(%{purpose: "automation_step"} = answer) do
    SendEmail.answered(answer, {:refused, answer.reason})
    {:reply, answer}
  end

  def call(answer), do: {:reply, answer}
end
