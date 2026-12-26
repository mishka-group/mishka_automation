# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AccountRemovedInList do
  @moduledoc """
  Ends the waiting MCP hub cards that act as an account when it is removed from the list of users
  (`MishkaAutomation.Hub.AskedCard.person_gone/2`).
  """

  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  use MishkaInstaller.Event.Hook,
    event: PluginHook.event_name(User, :table_destroy),
    initial: %{priority: 60}

  @impl true
  def call(%{id: id} = user, meta) do
    :ok = MishkaAutomation.Hub.AskedCard.person_gone(id, meta[:actor])
    {:reply, user}
  end
end
