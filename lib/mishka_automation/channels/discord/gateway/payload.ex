# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Gateway.Payload do
  @moduledoc """
  What goes over the kept connection to Discord (`MishkaAutomation.Channels.Discord.Gateway`), as text
  and back. It reads and builds, and nothing else.

  Two intents are asked for, the messages of servers and the direct ones. Neither is a privileged one:
  Discord sends the text of a message that mentions the bot, and of one written to it alone, and leaves
  every other text empty. The intent of the servers themselves is not among them, since Discord would
  then describe every server at each sign-in.
  """

  import Bitwise

  @guild_messages bsl(1, 9)
  @direct_messages bsl(1, 12)
  @several 3

  @typedoc "One frame of Discord's: its number, its data, and for an event its place and its name."
  @type frame :: %{op: integer(), d: term(), s: non_neg_integer() | nil, t: String.t() | nil}

  @typedoc "What a connection goes on with: Discord's name of it, its last event, where to go, and the bot's own id."
  @type session :: %{
          id: String.t(),
          seq: non_neg_integer() | nil,
          url: String.t() | nil,
          me: String.t()
        }

  @doc "The intents of a sign-in, as one number."
  @spec intents() :: pos_integer()
  def intents, do: @guild_messages + @direct_messages

  @doc "Reads one frame."
  @spec read(String.t()) :: {:ok, frame()} | :error
  def read(text) do
    case JSON.decode(text) do
      {:ok, %{"op" => op} = frame} when is_integer(op) ->
        {:ok, %{op: op, d: frame["d"], s: frame["s"], t: frame["t"]}}

      _another ->
        :error
    end
  end

  @doc "The sign-in of a new session."
  @spec identify(String.t()) :: String.t()
  def identify(token) do
    write(2, %{
      "token" => token,
      "intents" => intents(),
      "properties" => %{"os" => "linux", "browser" => "mishka", "device" => "mishka"}
    })
  end

  @doc "Goes on with `session` where it stopped."
  @spec resume(String.t(), session()) :: String.t()
  def resume(token, session),
    do: write(6, %{"token" => token, "session_id" => session.id, "seq" => session.seq})

  @doc "A heartbeat, with the last event that came."
  @spec heartbeat(non_neg_integer() | nil) :: String.t()
  def heartbeat(seq), do: write(1, seq)

  defp write(op, data), do: JSON.encode!(%{"op" => op, "d" => data})

  @doc "The session a new sign-in was given, or `:error` for an answer that names none."
  @spec session(term(), non_neg_integer() | nil) :: {:ok, session()} | :error
  def session(%{"session_id" => id, "user" => %{"id" => me}} = ready, seq)
      when is_binary(id) and is_binary(me),
      do: {:ok, %{id: id, seq: seq, url: ready["resume_gateway_url"], me: me}}

  def session(_another, _seq), do: :error

  @doc "The session that was kept as JSON, or nil for none, or for one this version cannot read."
  @spec kept(term()) :: session() | nil
  def kept(%{"id" => id, "seq" => seq, "url" => url, "me" => me})
      when is_binary(id) and is_binary(me),
      do: %{id: id, seq: seq, url: url, me: me}

  def kept(_none), do: nil

  @doc """
  Whether `message` is for the bot with the id `me`: a person wrote it to the bot alone, or named it. A
  name of everybody or of a role is not the bot's. A private chat of several people is no message to the
  bot alone, so there too it has to be named.
  """
  @spec for_us?(term(), String.t()) :: boolean()
  def for_us?(%{"author" => %{"bot" => true}}, _me), do: false
  def for_us?(%{"webhook_id" => id}, _me) when is_binary(id), do: false

  def for_us?(%{"guild_id" => guild} = message, me) when is_binary(guild), do: names?(message, me)
  def for_us?(%{"channel_type" => @several} = message, me), do: names?(message, me)
  def for_us?(%{"author" => %{"id" => id}}, me), do: id != me
  def for_us?(_another, _me), do: false

  defp names?(message, me),
    do: message["mentions"] |> List.wrap() |> Enum.any?(&match?(%{"id" => ^me}, &1))
end
