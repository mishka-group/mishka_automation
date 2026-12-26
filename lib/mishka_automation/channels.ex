# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels do
  @moduledoc """
  What a site hears from its chats and says in them (#22, #48, ADR 0056). This is the one door
  between a chat platform and the rest of Automation, in both directions, so a bot, a workflow and a
  decision card know no platform, and a platform knows none of them.

      Channels.deliver(site_id, room_id, %{text: "The post is live."}, "post:9f3a:live")

  A platform is a plugin (`MishkaAutomation.Channels.Platform`). What a person reads about each is in
  `docs/channels.md`.

  ## Hearing

  `heard/1` tells one `MishkaAutomation.Channels.Heard` on `"automation:channel:heard"`, once its row
  is kept. The event carries `heard` and `outcome`, nil until somebody takes it. A hook that takes
  it says so, and one that finds an outcome leaves it alone:

      defmodule MyExtension.HearsOrders do
        use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{priority: 40}

        @impl true
        def call(%{heard: %{kind: :command, command: "order"} = heard, outcome: nil} = data) do
          {:ok, order} = MyExtension.order(heard)
          {:reply, %{data | outcome: %{by: "my_extension", note: "Order \#{order.number} was read."}}}
        end

        def call(data), do: {:reply, data}
      end

  The same event can be told twice, when a node dies in the middle, so a hook does its work once for
  one `{account_id, event_id}`. `note` is what the log of the channel shows: a sentence with no text
  of the chat in it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.{Heard, Message, Outbox, People}
  alias MishkaAutomation.Events
  alias MishkaInstaller.Event.Hook

  @key_length 200

  @typedoc "Who took what was heard, and one sentence for the log of the channel."
  @type outcome :: %{
          required(:by) => String.t(),
          required(:note) => String.t(),
          optional(:hide) => boolean(),
          optional(:forget) => boolean()
        }

  @doc """
  Tells what `heard` says to whoever waits for a chat, and answers who took it: the first hook's
  `t:outcome/0`, or nil when nobody did.
  """
  @spec heard(Heard.t()) :: outcome() | nil
  def heard(%Heard{} = heard) do
    case Hook.call(Events.channel_heard(), %{heard: heard, outcome: nil}) do
      %{outcome: %{by: by, note: note} = outcome} when is_binary(by) and is_binary(note) ->
        outcome

      _nobody ->
        nil
    end
  end

  @doc """
  Puts `message` (a `MishkaAutomation.Channels.Message`, or the map of one) in the room `room_id` of the site, to be sent in its
  turn, and answers the id of the delivery. `key` names this one message for its sender, such as a
  step run's id: the same key in the same room is the same message, and is never sent twice.

  It answers before the platform does. How the send ended is on the delivery, and on the page of
  the channel.

  A site with no such room, or whose account was taken out of it, is answered `{:error, sentence}`.
  """
  @spec deliver(String.t(), String.t(), Message.t() | map(), String.t()) ::
          {:ok, String.t()} | {:error, String.t()}
  def deliver(site_id, room_id, message, key)
      when is_binary(site_id) and is_binary(room_id) and is_binary(key) do
    with {:ok, message} <- written(message),
         :ok <- named(key),
         {:ok, delivery} <- Outbox.put(site_id, room_id, message, key),
         do: {:ok, delivery.id}
  end

  @doc """
  Answers whoever wrote `heard` with one `sentence`, alone where the chat can: a press is answered as one, and what
  was written in a room under its message. The same event is answered once.
  """
  @spec tell(Heard.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def tell(%Heard{} = heard, sentence) do
    message = %{
      text: sentence,
      only_for: heard.from.external_id,
      handle: heard.handle,
      thread: heard.room.thread,
      reply_to: if(heard.room.kind == :direct, do: nil, else: heard.message_id)
    }

    key = "said:" <> People.hash(heard.account_id <> ":" <> heard.event_id)
    deliver(heard.site_id, heard.room.id, message, key)
  end

  @doc """
  Puts `message` in the place of the one that was delivered to the room with the key `of_key`, in its
  turn, with a `key` of its own. Its buttons are the new message's, so one without any takes them
  away. A platform that changes no message, or one that never got it, leaves it as it is.
  """
  @spec change(String.t(), String.t(), String.t(), Message.t() | map(), String.t()) ::
          {:ok, String.t()} | {:error, String.t()}
  def change(site_id, room_id, of_key, message, key)
      when is_binary(site_id) and is_binary(room_id) and is_binary(of_key) and is_binary(key) do
    with {:ok, message} <- written(message),
         :ok <- named(key),
         {:ok, delivery} <- Outbox.change(site_id, room_id, of_key, message, key),
         do: {:ok, delivery.id}
  end

  defp written(%Message{} = message), do: {:ok, message}

  defp written(%{} = attrs) do
    case Message.builder(attrs) do
      {:ok, message} -> {:ok, message}
      {:error, _errors} -> {:error, gettext("This message cannot be sent as it is written.")}
    end
  end

  defp named(key) when byte_size(key) in 1..@key_length, do: :ok
  defp named(_key), do: {:error, gettext("A message needs a key of its own, at most 200 bytes.")}
end
