# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.AtWorkSteps do
  @moduledoc false
  alias MishkaAutomation.Test.AtWork

  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{
         data
         | modules:
             modules ++ [AtWork.Kept, AtWork.Plain, AtWork.Ours, AtWork.Chunked, AtWork.Asking]
       }}
end
