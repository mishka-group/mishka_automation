# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Drafter do
  @moduledoc """
  Names the assistant of the workflow builder (`MishkaAutomation.AI.Assistant`) as who drafts a new
  workflow from a person's words (`MishkaAutomation.Drafter`, #325), on the event
  `"automation:drafter"`. A plugin before it may draft for a site itself.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:drafter",
    initial: %{depends: [], priority: 50}

  @impl true
  def call(%{drafter: nil} = data),
    do: {:reply, %{data | drafter: MishkaAutomation.AI.Assistant}}

  def call(data), do: {:reply, data}
end
