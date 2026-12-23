# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotPassword do
  @moduledoc """
  The account of a bot keeps no password and no authenticator: a mishka_installer hook on the core's
  "an account was saved". Whoever writes one there, such as an admin in Users, finds it gone as soon as
  the save is kept (`MishkaAutomation.Bots.Account.emptied/1`), and every session with it. So nothing is
  left to sign in with, whatever plugin runs later.

  An account saved with neither costs no query, any other one.
  """

  use MishkaInstaller.Event.Hook,
    event:
      MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.save_event_name(
        MishkaCmsCore.Accounts.User
      ),
    initial: %{priority: 10}

  alias MishkaAutomation.Bots.Account

  @impl true
  def call(%{hashed_password: nil, totp_secret: nil} = account), do: {:reply, account}

  def call(%{id: id} = account) do
    if Account.bot?(id), do: {:ok, _emptied} = Account.emptied(account)
    {:reply, account}
  end

  def call(data), do: {:reply, data}
end
