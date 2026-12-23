# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.EmailTaken do
  @moduledoc """
  Automation's plugin on the core's `"mail:delivered"` (`MishkaCmsCore.Mail`): the provider took the
  email of a "Send an email" step, so the step's line says it was sent
  (`MishkaAutomation.StepType.SendEmail.answered/2`).
  """

  use MishkaInstaller.Event.Hook, event: "mail:delivered", initial: %{priority: 50}

  alias MishkaAutomation.StepType.SendEmail

  @impl true
  def call(%{purpose: "automation_step"} = answer) do
    SendEmail.answered(answer, :sent)
    {:reply, answer}
  end

  def call(answer), do: {:reply, answer}
end
