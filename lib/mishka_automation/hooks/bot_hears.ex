# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotHears do
  @moduledoc """
  Hands a chat message to the bot of its room (#22, #58), when it is told on `"automation:channel:heard"` and
  nobody took it: a link code, a card's button and a workflow that waits for the message come first, so this
  hook runs after them (priority 50).

  Only what a person wrote reaches a bot. A press, being added to a room and what another bot writes do not, and
  a message of a room where neither a team nor a bot lives is left to whoever comes after.
  `MishkaAutomation.Bots.Chat` does the rest.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 50}

  alias MishkaAutomation.Bots.Chat

  @written [:direct, :mention, :reply, :command, :room]

  @impl true
  def call(%{outcome: nil, heard: %{kind: kind, from: %{bot?: false}} = heard} = state)
      when kind in @written,
      do: {:reply, %{state | outcome: Chat.hear(heard)}}

  def call(state), do: {:reply, state}
end
