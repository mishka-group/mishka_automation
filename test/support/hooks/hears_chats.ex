# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.HearsChats do
  @moduledoc "Takes whatever a chat tells and hands it to the process registered as `:door_test`."
  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{}

  @impl true
  def call(%{heard: heard, outcome: nil} = data) do
    send(:door_test, {:heard, heard})
    {:reply, %{data | outcome: %{by: "probe", note: "It was read."}}}
  end

  def call(data), do: {:reply, data}
end
