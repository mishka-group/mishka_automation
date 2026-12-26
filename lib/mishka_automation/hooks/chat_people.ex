# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatPeople do
  @moduledoc """
  Hears what links a person and what answers a card (#48, #22), before a workflow and a bot are asked
  (priority 10, `"automation:channel:heard"`): a code sent with `/link` or `/start`
  (`MishkaAutomation.Channels.People`), or typed without one, and a button under a decision card
  (`MishkaAutomation.Channels.Cards`). Whoever did it is told how it went, alone where the chat can.

  `/start` with anything but a code, and a button of something else, are left to whoever comes
  after. The outcome of a code says `hide: true`, so its text is not kept.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.{Cards, People}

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
    case Cards.pressed(heard) do
      nil ->
        {:reply, state}

      {outcome, sentence} ->
        say(heard, sentence)
        {:reply, %{state | outcome: %{by: "automation", note: note(outcome)}}}
    end
  end

  # A code typed without its command, which in a group others have read.
  def call(%{outcome: nil, heard: %{kind: kind, text: text} = heard} = state)
      when kind in [:direct, :mention, :reply, :room, :command] and byte_size(text) >= 32 do
    case People.code_in(heard) do
      nil -> {:reply, state}
      code -> used(state, code)
    end
  end

  def call(state), do: {:reply, state}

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
  defp note(:wrong), do: "A link code that does not work."
  defp note(:burned), do: "A link code was typed where others read it, so it was burned."
  defp note(:too_many), do: "Too many link codes from one person."
  defp note(:answered), do: "A decision card was answered."
  defp note(:guest), do: "A person who is not linked pressed a button of a decision card."
  defp note(:not_theirs), do: "A person who may not answer a decision card pressed its button."
  defp note(:admin_only), do: "A decision card that is answered in the admin only."
  defp note(:refused), do: "A decision card did not take the answer."
  defp note(:unknown), do: "A button that does not work any more."
end
