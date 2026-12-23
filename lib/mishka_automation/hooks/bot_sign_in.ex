# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotSignIn do
  @moduledoc """
  Automation's plugin on the core's `"auth:gate:check"` (`MishkaCmsCore.Accounts.AuthGate`): nobody
  signs in as a bot. Every way into an account asks the gate, and for the account of a bot
  (`MishkaAutomation.Bots.Account`) the answer is no, whatever was decided before.

  It runs last, so no other plugin on the event opens the way again. While the event's plugins cannot
  run, the core itself closes every way in. One query for a decision that would let somebody in, none
  for one already refused.
  """

  use MishkaInstaller.Event.Hook, event: "auth:gate:check", initial: %{priority: 100}

  alias MishkaAutomation.Bots.Account

  @impl true
  def call(%{allowed?: false} = decision), do: {:reply, decision}

  def call(%{user: %{id: id, site_id: site_id}} = decision) when is_binary(site_id),
    do: {:reply, %{decision | allowed?: not Account.bot?(id)}}

  # A master is no bot.
  def call(%{user: %{id: _id}} = decision), do: {:reply, decision}

  def call(%{email: email} = decision),
    do: {:reply, %{decision | allowed?: not Account.bot_address?(email)}}
end
