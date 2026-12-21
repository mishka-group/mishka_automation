# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.CardClasses do
  @moduledoc """
  Adds the AI folder's card class, Tool review (`MishkaAutomation.AI.CardClass.ToolReview`, #260),
  on `"automation:card_classes"`, as an extension adds its own.
  """

  use MishkaInstaller.Event.Hook, event: "automation:card_classes", initial: %{priority: 50}

  @classes [MishkaAutomation.AI.CardClass.ToolReview]

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ @classes}}

  def call(data), do: {:reply, data}
end
