# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Chat do
  @moduledoc """
  The core trigger type `chat`: somebody writes in a chat the site is connected to
  (`MishkaAutomation.Channels`), in one room or in every room of an account, and what they wrote
  starts as its settings say (`MishkaAutomation.Workflow.Trigger.Chat`).

  `MishkaAutomation.Hooks.ChatStarts` fires it. The run it starts holds what a stranger may have
  written, so every step of it that changes something asks a person first
  (`MishkaAutomation.Trust.Gate.at/3`), and it carries the mark of words from outside
  (`MishkaAutomation.Guard.Words`), without the writer's name: who asks to be forgotten stands in no mark.
  """
  use MishkaAutomation.TriggerType,
    key: "chat",
    label: "A chat message",
    summary: "Somebody writes in a chat this site is connected to.",
    settings: MishkaAutomation.Workflow.Trigger.Chat,
    icon: "chat",
    started_by: :chat,
    source: "chat",
    example: "/order",
    words: :outside

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def asked_by, do: "Telegram, Slack, Discord, bot, command, mention"

  @impl true
  def gives,
    do: [
      %{name: "text", doc: gettext("What was written, with its command: \"/order 12\".")},
      %{name: "command", doc: gettext("The command without its slash, when it is one.")},
      %{name: "rest", doc: gettext("What follows the command, or the whole text.")},
      %{name: "from", doc: gettext("The name of who wrote it, as the chat shows it.")},
      %{name: "from_id", doc: gettext("The chat's own id of who wrote it.")},
      %{
        name: "person",
        doc:
          gettext(
            "The id of who wrote it on this site, for a linked person in a private chat; empty for anybody else."
          )
      },
      %{name: "room", doc: gettext("The room it was written in.")},
      %{name: "room_name", doc: gettext("The name of that room.")},
      %{name: "message_id", doc: gettext("The chat's own id of the message.")},
      %{
        name: "thread",
        doc: gettext("The chat's own id of the thread it is in, when it has one.")
      }
    ]

  @impl true
  def title(%{"starts_with" => starts}) when is_binary(starts) and starts != "",
    do: gettext("A chat message that starts with {$text}", text: starts)

  def title(_settings), do: gettext("A chat message")

  @impl true
  def code(%{"starts_with" => starts}, _context) when is_binary(starts), do: starts
  def code(_settings, _context), do: ""
end
