# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.WorkSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{data | modules: modules ++ [MishkaAutomation.Test.Work, MishkaAutomation.Test.Slices]}}
end
