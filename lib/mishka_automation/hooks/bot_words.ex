# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BotWords do
  @moduledoc """
  The two things anybody in a chat may ask for without a model being asked (#22), before a workflow and a bot hear the
  message (priority 20, `"automation:channel:heard"`):

  | They write | Then |
  |---|---|
  | `/forget`, or "forget me" | what they wrote goes, and they are told what stays (`MishkaAutomation.Bots.Forget`) |
  | `/person`, or "talk to a person" | where a bot lives, it is silent for them until a person gives the talk back (`MishkaAutomation.Bots.Chat.person/1`); elsewhere the message goes on |

  The words count when they are the whole message, in English or in the site's language. A platform that keeps the
  slash for itself, or hears commands alone, is served by the other form.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Chat

  @written [:direct, :mention, :reply, :command, :room]

  @impl true
  def call(%{outcome: nil, heard: %{kind: kind, from: %{bot?: false}} = heard} = state)
      when kind in @written do
    case asked(heard) do
      :forget -> {:reply, %{state | outcome: Chat.forget(heard)}}
      :person -> {:reply, %{state | outcome: Chat.person(heard)}}
      nil -> {:reply, state}
    end
  end

  def call(state), do: {:reply, state}

  defp asked(%{kind: :command, command: "forget"}), do: :forget
  defp asked(%{kind: :command, command: "person"}), do: :person
  defp asked(%{kind: :command}), do: nil

  # A command after the bot's name in a room is told as a mention.
  defp asked(%{text: text}) do
    said = plain(text)

    cond do
      said in ["/forget", "forget me", plain(forget())] -> :forget
      said in ["/person", "talk to a person", plain(person())] -> :person
      true -> nil
    end
  end

  defp plain(text),
    do: text |> String.trim() |> String.trim_trailing(".") |> String.downcase()

  @doc "The words that have a writer forgotten, as a person reads them."
  @spec forget() :: String.t()
  def forget, do: gettext("Forget me")

  @doc "The words that ask for a person, as a person reads them."
  @spec person() :: String.t()
  def person, do: gettext("Talk to a person")
end
