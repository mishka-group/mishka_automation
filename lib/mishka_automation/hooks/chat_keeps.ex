# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChatKeeps do
  @moduledoc """
  Hears "keep" in a room whose marked messages go into the notes (`MishkaAutomation.Knowledge.Source.ChatRoom`,
  #46), before a workflow and a bot hear the message (priority 25, `"automation:channel:heard"`), and says that it is
  kept, or that the message a "keep" answers was not heard, as one written before the room was told, or one a bot that
  hears only its name did not get. The source itself keeps it on its next run.

  In a room with no such source, or before the room was told, "keep" is a word like any other.
  """

  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 25}
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Channels, KnowledgeSource}
  alias MishkaAutomation.Knowledge.Source.ChatRoom

  @impl true
  def call(
        %{outcome: nil, heard: %{kind: kind, from: %{bot?: false}, room: %{id: id}} = heard} =
          state
      )
      when kind in [:mention, :reply, :command] and is_binary(id) do
    with marks when marks != nil <- ChatRoom.marks(heard),
         %{} = source <- source(heard) do
      {:reply, %{state | outcome: kept(source, heard, marks)}}
    else
      _a_word_like_any -> {:reply, state}
    end
  end

  def call(state), do: {:reply, state}

  defp source(%{site_id: site_id, room: %{id: room_id}}) do
    KnowledgeSource
    |> Ash.Query.filter(room_id == ^room_id and kind == "chat_room" and keeps == :marked and on)
    |> Ash.Query.filter(is_nil(archived_at) and not is_nil(told_at))
    |> Ash.Query.sort(whose: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp kept(%{whose: :linked}, %{from: %{user_id: nil}} = heard, _marks) do
    Channels.tell(
      heard,
      gettext("I keep only what people wrote who linked their account of the site.")
    )

    %{by: "automation", note: "A person who is not linked marked a message for the notes."}
  end

  defp kept(source, heard, :answered) do
    keep =
      heard
      |> Map.take([:site_id, :account_id, :reply_to])
      |> Map.put(:room_external_id, heard.room.external_id)

    case ChatRoom.answered(keep, source.told_at) do
      [_message] ->
        keeps(heard)

      [] ->
        Channels.tell(
          heard,
          gettext(
            "I did not hear that message, so I cannot keep it. Write \"keep\" to me with the words behind it."
          )
        )

        %{by: "automation", note: "A message that was not heard was marked for the notes."}
    end
  end

  defp kept(_source, heard, _words), do: keeps(heard)

  defp keeps(heard) do
    Channels.tell(heard, gettext("I keep it for the notes."))
    %{by: "automation", note: "A message was marked for the notes."}
  end
end
