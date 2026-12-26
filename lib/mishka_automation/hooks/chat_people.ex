# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatPeople do
  @moduledoc """
  Hears what links a person and what answers a card (#48, #22), before a workflow and a bot are asked
  (priority 10, `"automation:channel:heard"`): a code sent with `/link` or `/start`
  (`MishkaAutomation.Channels.People`), or typed without one, a button under a decision card and the words it
  wants (`MishkaAutomation.Channels.CardPress`), and `/cards on` or `/cards off`, with which a person has their
  decision cards in their own chat or not. Whoever did it is told how it went, alone where the chat can.

  `/start` with anything but a code, and a button of something else, are left to whoever comes
  after. The outcome of a code says `hide: true`, so its text is not kept.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.{CardPress, People}
  alias MishkaAutomation.Decisions.Settings
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Settings, as: CoreSettings

  @written [:direct, :mention, :reply, :room, :command]

  @impl true
  def call(
        %{outcome: nil, heard: %{kind: :command, command: command, text: text} = heard} = state
      )
      when command in ["link", "start"] do
    case {People.code?(text), command} do
      {true, _command} ->
        used(state, text)

      {false, "link"} ->
        say(
          heard,
          gettext("Ask an admin of the site for a code, and send it here as /link CODE.")
        )

        {:reply,
         %{state | outcome: %{by: "automation", note: "It was told how to link an account."}}}

      {false, "start"} ->
        {:reply, state}
    end
  end

  def call(%{outcome: nil, heard: %{kind: :press} = heard} = state) do
    case CardPress.pressed(heard) do
      nil -> {:reply, state}
      answered -> told(state, answered)
    end
  end

  def call(%{outcome: nil, heard: %{kind: kind} = heard} = state) when kind in @written do
    cond do
      wish = cards_wish(heard) -> told(state, cards(heard, wish))
      answered = CardPress.written(heard) -> told(state, answered)
      # A code typed without its command, which in a group others have read.
      code = byte_size(heard.text) >= 32 && People.code_in(heard) -> used(state, code)
      true -> {:reply, state}
    end
  end

  def call(state), do: {:reply, state}

  defp told(%{heard: heard} = state, {outcome, sentence}) do
    if sentence, do: say(heard, sentence)
    {:reply, %{state | outcome: %{by: "automation", note: note(outcome)}}}
  end

  # A platform that keeps the slash for itself is served by the words alone.
  defp cards_wish(%{kind: :command, command: "cards", text: text}), do: wish(text)

  # In a room only what was said to the bot is a wish.
  defp cards_wish(%{kind: :room}), do: nil

  defp cards_wish(%{text: text}) do
    case text |> String.downcase() |> String.split() do
      [cards, wish] when cards in ["cards", "/cards"] and wish in ["on", "off"] -> wish(wish)
      _another -> nil
    end
  end

  defp wish(text) do
    case text |> String.trim() |> String.downcase() do
      "on" -> :on
      "off" -> :off
      _nothing -> :how
    end
  end

  defp cards(%{from: %{user_id: nil}}, _wish),
    do:
      {:guest,
       gettext("Your account of the site is not linked to this chat, so no card comes here.")}

  defp cards(%{from: %{user_id: user_id}, platform: platform}, wish) do
    key = Notify.user_setting_key(Settings.chat_pref())
    if wish != :how, do: {:ok, _kept} = CoreSettings.put_user(key, wish == :on, user_id)

    case CoreSettings.get_user(key, user_id, true) do
      true ->
        {:cards,
         gettext("Cards for you arrive in your own chat with me. Write {$command} to end that.",
           command: People.command(platform, "cards off")
         )}

      false ->
        {:cards,
         gettext(
           "No card comes to your own chat. They wait for you in the admin. Write {$command} to have them here again.",
           command: People.command(platform, "cards on")
         )}
    end
  end

  defp used(%{heard: heard} = state, code) do
    {outcome, sentence} = People.use_code(heard, code)
    say(heard, sentence)
    {:reply, %{state | outcome: %{by: "automation", note: note(outcome), hide: true}}}
  end

  # The words are for one person: a press is answered as one, and a command to its message.
  defp say(heard, sentence) do
    message = %{
      text: sentence,
      only_for: heard.from.external_id,
      handle: heard.handle,
      thread: heard.room.thread,
      reply_to: if(heard.room.kind == :direct, do: nil, else: heard.message_id)
    }

    key = "said:" <> People.hash(heard.account_id <> ":" <> heard.event_id)
    Channels.deliver(heard.site_id, heard.room.id, message, key)
  end

  defp note(:linked), do: "A person linked their account."
  defp note(:shared), do: "A code for whoever has it: they were told where to sign in."
  defp note(:wrong), do: "A link code that does not work."
  defp note(:burned), do: "A link code was typed where others read it, so it was burned."
  defp note(:too_many), do: "Too many link codes from one person."
  defp note(:cards), do: "A person asked about their decision cards in the chat."
  defp note(:asked), do: "A person was asked for the words of their answer to a decision card."

  defp note(:late),
    do: "A decision card that does not wait any more, or was asked about too long ago."

  defp note(:changed), do: "A decision card that changed was shown again."
  defp note(:answered), do: "A decision card was answered."
  defp note(:guest), do: "A person who is not linked asked for a decision card."
  defp note(:not_theirs), do: "A person who may not answer a decision card pressed its button."
  defp note(:admin_only), do: "A decision card that is answered in the admin only."
  defp note(:refused), do: "A decision card did not take the answer."
  defp note(:unknown), do: "A button that does not work any more."
end
