# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Taking do
  @moduledoc """
  What the hooks that take a chat message share (`"automation:channel:heard"`): a workflow
  (`MishkaAutomation.Hooks.ChatStarts`) and a bot (`MishkaAutomation.Hooks.BotHears`) count one person and
  one room together, so nobody gets the limit of a day twice.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{ChannelRoom, Channels}
  alias MishkaAutomation.Channels.{Heard, Rules}
  alias MishkaCmsCore.Runtime.States.RateLimitState

  require Ash.Query

  @engine %{private: %{ash_oban?: true}}
  @a_day 86_400_000

  @doc "The room of `heard` with its account."
  @spec room(Heard.t()) :: ChannelRoom.t()
  def room(heard) do
    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, tenant: heard.site_id, context: @engine)
    |> Ash.Query.filter(id == ^heard.room.id)
    |> Ash.read_one!()
    |> Ash.load!(:account, tenant: heard.site_id, authorize?: false)
  end

  @doc """
  Whether `heard` is more than one person (`:writer`), or one room (`:room`), may start in a day
  (`MishkaAutomation.Channels.Rules`), else nil. It is counted before anything runs, so a flood of messages asks
  no model. Who is over their own count uses none of the room's.
  """
  @spec over(Heard.t(), Rules.t()) :: :writer | :room | nil
  def over(%{room: room, from: from} = heard, rules) do
    writer = Enum.join(["channel_writer", heard.account_id, from.external_id], ":")

    cond do
      over?(writer, rules.a_writer) -> :writer
      over?("channel_room:" <> room.id, rules.a_room) -> :room
      true -> nil
    end
  end

  defp over?(key, most), do: match?({:deny, _wait}, RateLimitState.hit(key, @a_day, most))

  @doc "Tells whoever wrote, or the room, once a day that the limit of the day is reached (`over/2`)."
  @spec told_enough(Heard.t(), :writer | :room) :: :ok
  def told_enough(heard, whose),
    do:
      told_once(
        heard,
        gettext("That is all I can answer today. Try again tomorrow."),
        {whose, @a_day}
      )

  @doc """
  A few words why, once in a while to one person, or to the room for what is the room's (`:room`), and never for
  talk that was not meant for the account.
  """
  @spec told_once(Heard.t(), String.t(), {atom(), pos_integer()}) :: :ok
  def told_once(%{kind: :room}, _text, _once), do: :ok

  def told_once(%{room: room, from: from} = heard, text, {what, every_ms}) do
    key = Enum.join(["channel_told", what, room.id, if(what != :room, do: from.external_id)], ":")

    case RateLimitState.hit(key, every_ms, 1) do
      {:allow, _count} ->
        message = %{
          text: text,
          only_for: if(what != :room, do: from.external_id),
          handle: heard.handle,
          reply_to: heard.message_id,
          thread: room.thread
        }

        said = "refused:" <> hash(heard.account_id <> ":" <> heard.event_id)
        Channels.deliver(heard.site_id, room.id, message, said)
        :ok

      {:deny, _wait} ->
        :ok
    end
  end

  @doc "What one event of one account is known by: a platform's id of it may be 200 letters, so it is hashed."
  @spec event_key(Heard.t()) :: String.t()
  def event_key(%{account_id: account_id, event_id: event_id}),
    do: account_id <> ":" <> hash(event_id)

  defp hash(id),
    do: :sha256 |> :crypto.hash(id) |> Base.encode16(case: :lower) |> String.slice(0, 32)
end
