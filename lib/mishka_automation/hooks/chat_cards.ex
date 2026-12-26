# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatCards do
  @moduledoc """
  Puts a decision card in the chat rooms that show the cards of its site and in the own chats of the people it
  asks, and says there how it ended or what it is now (`MishkaAutomation.Channels.Cards`), on
  `"automation:decision:changed"`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:decision:changed", initial: %{priority: 50}

  alias MishkaAutomation.Channels.Cards

  @impl true
  def call(%{card: card, what: :asked} = data) do
    :ok = Cards.asked(card)
    :ok = Cards.to_people(card, :asked)
    {:reply, data}
  end

  # A card that was passed on may ask with other words, so what stands in the chats is written anew first.
  def call(%{card: card, what: what} = data) when what in [:given, :reminded] do
    :ok = Cards.changed(card)
    :ok = Cards.to_people(card, what)
    {:reply, data}
  end

  def call(%{card: card, what: :changed} = data) do
    :ok = Cards.changed(card)
    {:reply, data}
  end

  def call(%{card: card, what: what} = data) when what in [:ended, :again] do
    :ok = Cards.moved(card)
    {:reply, data}
  end

  def call(data), do: {:reply, data}
end
