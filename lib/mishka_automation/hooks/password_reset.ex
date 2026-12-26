# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PasswordReset do
  @moduledoc """
  Ends a person's agent sign-ins when they choose a new password from a reset link
  (`MishkaAutomation.Hub.SignIns`).
  """

  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  use MishkaInstaller.Event.Hook,
    event: PluginHook.event_name(User, :reset_password_with_token),
    initial: %{priority: 60}

  @impl true
  def call(%{id: id} = user, _meta) do
    :ok = MishkaAutomation.Hub.SignIns.end_all(id, :password)
    {:reply, user}
  end
end
