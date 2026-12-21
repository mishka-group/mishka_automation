# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Templates do
  @moduledoc """
  The templates with AI steps, added to `"automation:templates"` as an extension adds its own
  (`MishkaAutomation.Template`): `MishkaAutomation.AI.Template.UrlToDraft`. Stopping it in the
  installer takes them out of the gallery; workflows made from them stay.
  """
  use MishkaInstaller.Event.Hook, event: "automation:templates", initial: %{priority: 40}

  alias MishkaAutomation.AI.Template.UrlToDraft

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ [UrlToDraft]}}

  def call(data), do: {:reply, data}
end
