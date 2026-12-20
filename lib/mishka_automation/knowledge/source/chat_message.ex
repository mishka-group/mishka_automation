# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.ChatMessage do
  @moduledoc """
  The capturing source `chat_message`: one message of a chat, pasted by a person or handed on by
  a bot of the team (`MishkaAutomation.Knowledge.Capture.start/4` is the door a bot, a channel
  plugin or a step calls). Its input is `%{text: text}` and, when the caller knows it, `from:`,
  where it was said, in a line (`"Telegram · Mishka Newsroom"`), kept as the note's source.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "chat_message",
    label: "Chat message",
    summary: "Keeps one message of a chat, pasted or handed on by a bot.",
    mode: :capture,
    kind: :chat

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Source.Text

  @impl true
  def check(input), do: Text.check(input)

  @impl true
  def fetch(%{text: text} = input, _context),
    do:
      {:ok,
       %{
         title: input[:title] || Text.first_line(text),
         text: text,
         format: :text,
         source: from(input[:from])
       }}

  defp from(from) when is_binary(from) and from != "", do: String.slice(from, 0, 300)
  defp from(_none), do: gettext("a chat message · pasted")
end
