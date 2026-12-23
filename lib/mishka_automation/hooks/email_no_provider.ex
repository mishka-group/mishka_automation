# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.EmailNoProvider do
  @moduledoc """
  Automation's plugin on the core's `"mail:not_configured"` (`MishkaCmsCore.Mail`): the site lost its
  mail provider while the email of a "Send an email" step waited in the core's queue, so the step's
  line says it was not sent, and why (`MishkaAutomation.StepType.SendEmail.answered/2`). An email
  the core did not take at all is tried again by the outbox (`MishkaAutomation.Effect`).
  """

  use MishkaInstaller.Event.Hook, event: "mail:not_configured", initial: %{priority: 50}

  alias MishkaAutomation.StepType.SendEmail

  @impl true
  def call(%{purpose: "automation_step"} = answer) do
    SendEmail.answered(answer, {:refused, answer.reason})
    {:reply, answer}
  end

  def call(answer), do: {:reply, answer}
end
