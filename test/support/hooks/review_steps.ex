# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ReviewSteps do
  @moduledoc "The work test steps (`MishkaAutomation.Test.Hooks.WorkSteps`) and the review step."
  def call(data) do
    {:reply, %{modules: modules} = with_work} = MishkaAutomation.Test.Hooks.WorkSteps.call(data)
    {:reply, %{with_work | modules: modules ++ [MishkaAutomation.Test.Review]}}
  end
end
