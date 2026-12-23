# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotMail do
  @moduledoc """
  Automation's plugin on the core's `"mail:deliver:before"` (`MishkaCmsCore.Mail`): no email goes to a
  bot. Nobody reads it, and the account of a bot has no mailbox (`MishkaAutomation.Bots.Account`).

  An email to several people goes on without the bot; one to a bot alone is stopped. One query for an
  address, none for the one a bot is made with.
  """

  use MishkaInstaller.Event.Hook, event: "mail:deliver:before", initial: %{priority: 50}

  alias MishkaAutomation.Bots.Account

  @impl true
  def call(%{suppress: true} = data), do: {:reply, data}

  def call(%{email: email} = data) do
    fields = [:to, :cc, :bcc]

    people =
      Enum.reduce(fields, email, fn field, email ->
        Map.update!(
          email,
          field,
          &Enum.reject(&1, fn {_name, address} -> Account.bot_address?(address) end)
        )
      end)

    case Enum.all?(fields, &(Map.fetch!(people, &1) == [])) do
      true -> {:reply, :halt, Map.put(data, :suppress, true)}
      false -> {:reply, %{data | email: people}}
    end
  end
end
