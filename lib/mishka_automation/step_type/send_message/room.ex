# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.SendMessage.Room do
  @moduledoc """
  A "Send a message to a channel" step (`MishkaAutomation.StepType.SendMessage`) whose channel is a
  room of the site's chats: `"room.<id>"` (`MishkaAutomation.Channels.Rooms`), or `"room.here"`, the
  room of the chat message that started the run.

  The message goes in the room's queue (`MishkaAutomation.Channels.deliver/4`) under the step's own key,
  so a step that is tried again never sends it twice, and the step is done then: how it arrived is on
  the page of the channel. Its subject is a bold first line, and `to` has no meaning in a room.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.Rooms

  @here "room.here"

  @doc "The channel that names the chat that started the run."
  @spec here() :: String.t()
  def here, do: @here

  @doc "Whether the channel of a step is a room, not a channel an admin made."
  @spec room?(term()) :: boolean()
  def room?("room." <> _which), do: true
  def room?(_another), do: false

  @doc "The rooms the step's picker offers `actor` on a site, the one that started the run first."
  @spec options(String.t() | nil, map() | nil) :: [{String.t(), String.t()}]
  def options(site_id, actor) do
    case Rooms.options(site_id, actor) do
      [] -> []
      rooms -> [{gettext("The chat that started this run"), @here} | rooms]
    end
  end

  @doc """
  The room the step's `channel` names for a run with `data`, with its account, or nil when the site
  has none such, or no chat message started the run. One query.
  """
  @spec fetch(String.t() | nil, String.t(), map()) :: MishkaAutomation.ChannelRoom.t() | nil
  def fetch(site_id, @here, data), do: Rooms.fetch(site_id, get_in(data, ["input", "room"]))
  def fetch(site_id, key, _data), do: Rooms.fetch(site_id, key)

  @doc "What the message says there, from the step's filled `values`."
  @spec text(map()) :: String.t()
  def text(%{"subject" => "", "text" => text}), do: text
  def text(%{"subject" => subject, "text" => text}), do: "**#{subject}**\n#{text}"

  @doc "The words of the room, as a card and a preview name it."
  @spec name(MishkaAutomation.ChannelRoom.t()) :: String.t()
  def name(room), do: Rooms.label(room, room.account)

  @doc """
  Puts the message in the queue of `room`, once for `key`; answers the id of the delivery. `answering` is
  what it has as an answer (`answering/2`).
  """
  @spec send(MishkaAutomation.ChannelRoom.t(), map(), String.t() | nil, map()) ::
          {:ok, String.t()} | {:error, String.t()}
  def send(room, values, key, answering \\ %{}),
    do:
      Channels.deliver(
        room.site_id,
        room.id,
        Map.put(answering, :text, text(values)),
        key || Ash.UUIDv7.generate()
      )

  @doc """
  What a message in the chat that started a run with `data` has more than its text: the message it answers,
  its thread, and that it calls nobody, whatever name its text holds. Nothing for any other room.
  """
  @spec answering(String.t(), map()) :: %{optional(atom()) => term()}
  def answering(@here, %{"input" => %{} = input}),
    do: %{reply_to: input["message_id"], thread: input["thread"], calls: :nobody}

  def answering(_another_room, _data), do: %{}
end
