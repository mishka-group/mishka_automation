# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.ChatRoom do
  @moduledoc """
  The source `chat_room` (#46): what people hand to the bot in one room of a chat becomes notes of a memory. Nobody's
  words are kept unless a person adds this source for the room, and the room is told first.

  | `keeps` | What becomes a note |
  |---|---|
  | `:marked` | what is said to the bot with "keep" in front (`@bot keep: the shop is closed on Friday`), or the message such a "keep" answers, when the bot heard it |
  | `:links` | the page behind each `https://` link somebody posts, read as a link a person adds (`MishkaAutomation.Knowledge.Source.Link`) |
  | `:all` | every message the account hears there; which those are is set where the chat is connected |

  `whose` says from whom: `:linked`, the people who linked their account of the site, or `:everybody`. What a
  stranger writes in an open group would otherwise be found as the site's own knowledge.

  ## The room is told

  The first run writes one sentence into the room: what is kept from now on, for which site, and how to have it
  deleted (`told/1`). Until the platform took it nothing is kept, and what was written before never is. Another
  `keeps` or `whose` is told again. A room the sentence cannot reach keeps nothing.

  A note says the platform and the room it is from and never who wrote it. "Forget me" deletes the notes of what they
  wrote (`MishkaAutomation.Bots.Forget`). A link code, a command and what another bot wrote are never kept.
  A run reads the messages of the last seven days as the person who added the source, so it stops with their right to
  read the site's chats.
  """
  use MishkaAutomation.Knowledge.Source,
    key: "chat_room",
    label: "A chat room",
    summary:
      "Messages that people mark for the bot, or the links they post, in one room of a connected chat.",
    mode: :capture,
    kind: :chat

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelDelivery, ChannelEvent, ChannelIdentity, ChannelRoom, Channels}
  alias MishkaAutomation.Knowledge.Source.ChatMessage
  alias MishkaAutomation.Plugins

  @engine %{private: %{ash_oban?: true}}
  @days 7
  @most 500
  @said_to_the_bot [:mention, :reply, :command]
  @heard [:mention, :reply, :room]
  @keep ~r/\A\s*\/?keep\b[\s:,.-]*(?<said>.*)\z/isu
  @this ["", "this", "that", "it"]
  @link ~r{https://[^\s<>"'()]+}u

  @impl true
  def check_source(%{room_id: id}) when is_binary(id), do: :ok
  def check_source(_source), do: {:error, gettext("Pick a room.")}

  @impl true
  def check(input), do: ChatMessage.check(input)

  @impl true
  def fetch(input, context), do: ChatMessage.fetch(input, context)

  @impl true
  def entries(source, %{actor: actor, site_id: site_id}) do
    with {:ok, room} <- room(source.room_id, actor, site_id),
         {:ok, since} <- told(source, room) do
      heard = heard(source, room, since, actor)

      {:ok,
       %{
         entries:
           heard |> Enum.flat_map(&entry(&1, source.keeps, room, since)) |> Enum.uniq_by(& &1.key),
         complete: false,
         failed: 0,
         refused: 0
       }}
    end
  end

  @doc "The room `id` of the site a source may keep from, as `actor` may read it: a group or a channel the account is in, where a team or a bot lives."
  @spec room(String.t() | nil, map(), String.t()) :: {:ok, ChannelRoom.t()} | {:error, String.t()}
  def room(id, actor, site_id) do
    ChannelRoom
    |> open()
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(:account)
    |> Ash.read_one(actor: actor, tenant: site_id)
    |> case do
      {:ok, %{id: _id} = room} ->
        {:ok, room}

      _not_there ->
        {:error, gettext("No team and no bot lives in this room, or you may not read it.")}
    end
  end

  @doc "`query` narrowed to the rooms a source may keep from."
  @spec open(Ash.Query.t() | module()) :: Ash.Query.t()
  def open(query),
    do:
      Ash.Query.filter(
        query,
        kind != :direct and is_nil(out_at) and account.state in [:connected, :paused, :failing] and
          (not is_nil(team_id) or not is_nil(bot_id))
      )

  @doc "What the room is told before anything of it is kept."
  @spec sentence(map(), String.t()) :: String.t()
  def sentence(source, site) do
    Enum.join(
      [
        what(source.keeps, site),
        if(source.whose == :linked,
          do: gettext("That is for people who linked their account of the site.")
        ),
        gettext("Write \"forget me\" to me to have what you wrote deleted.")
      ]
      |> Enum.reject(&is_nil/1),
      " "
    )
  end

  defp what(:marked, site),
    do:
      gettext(
        "From now on, what you mark for me here goes into the notes of {$site}: write to me with \"keep\" in front, or answer a message with it.",
        site: site
      )

  defp what(:links, site),
    do:
      gettext("From now on, the pages behind the links posted here go into the notes of {$site}.",
        site: site
      )

  defp what(:all, site),
    do:
      gettext("From now on, every message I can read here goes into the notes of {$site}.",
        site: site
      )

  @doc "What `text` marks, when it says so: the words after its `keep`, `:answered` when there are none, nil for anything else."
  @spec marked(String.t() | nil) :: String.t() | :answered | nil
  def marked(text) when is_binary(text) do
    case Regex.named_captures(@keep, text) do
      %{"said" => said} ->
        said = String.trim(said)
        if String.downcase(said) in @this, do: :answered, else: said

      nil ->
        nil
    end
  end

  def marked(_none), do: nil

  ## The room is told

  defp told(%{told_at: %DateTime{} = at}, _room), do: {:ok, at}

  defp told(%{id: id, site_id: site_id} = source, room) do
    key = Enum.join(["source", id, source.keeps, source.whose], ":")

    ChannelDelivery
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(room_id == ^room.id and key == ^key)
    |> Ash.read_one!()
    |> case do
      %{state: :sent, sent_at: at} ->
        source
        |> Ash.Changeset.for_update(:ran, %{told_at: at}, tenant: site_id, context: @engine)
        |> Ash.update!()

        {:ok, at}

      %{state: state} when state in [:failed, :uncertain] ->
        {:error,
         gettext("The room could not be told, so nothing of it is kept. Its page says why.")}

      %{} ->
        waits()

      nil ->
        text = sentence(source, MishkaCmsCore.Mail.from_name(site_id))
        with {:ok, _id} <- Channels.deliver(site_id, room.id, %{text: text}, key), do: waits()
    end
  end

  defp waits,
    do: {:error, gettext("The room is told first. What people write after that is kept.")}

  ## What was heard

  defp heard(source, room, since, actor) do
    week = DateTime.add(DateTime.utc_now(), -@days, :day)

    room
    |> events(actor)
    |> Ash.Query.filter(inserted_at > ^Enum.max([since, week], DateTime) and state == :told)
    |> Ash.Query.filter(kind in ^kinds(source.keeps))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@most)
    |> Ash.read!(page: false)
    |> of_whom(source.whose, room, actor)
    |> Enum.reverse()
  end

  defp events(room, actor),
    do:
      ChannelEvent
      |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: room.site_id)
      |> Ash.Query.filter(
        account_id == ^room.account_id and room_external_id == ^room.external_id
      )
      |> Ash.Query.filter(not from_bot? and not is_nil(from_external_id))
      |> Ash.Query.filter((not is_nil(text) and text != "") or command == "keep")

  defp kinds(:marked), do: @said_to_the_bot
  defp kinds(_every_message), do: @heard

  defp of_whom(events, :everybody, _room, _actor), do: events

  defp of_whom(events, _linked, room, actor) do
    writers = events |> Enum.map(& &1.from_external_id) |> Enum.uniq()

    linked =
      ChannelIdentity
      |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: room.site_id)
      |> Ash.Query.filter(account_id == ^room.account_id and external_id in ^writers)
      |> Ash.read!(page: false)
      |> MapSet.new(& &1.external_id)

    Enum.filter(events, &(&1.from_external_id in linked))
  end

  defp entry(event, :links, _room, _since) do
    for [link] <- Regex.scan(@link, event.text || "") do
      url = String.replace(link, ~r/[.,;:!?]+\z/, "")

      %{
        key: String.slice(url, 0, 2000),
        title: url,
        hash: hash(url),
        source: "link",
        input: %{url: url}
      }
    end
  end

  defp entry(%{text: blank}, :all, _room, _since) when blank in [nil, ""], do: []
  defp entry(event, :all, room, _since), do: [note(event, event.text, room)]

  defp entry(event, :marked, room, since) do
    case marks(event) do
      nil -> []
      :answered -> event |> answered(since) |> Enum.map(&note(&1, &1.text, room))
      words -> [note(event, words, room)]
    end
  end

  @doc "What the message `heard` marks, as `marked/1` says it: its words, or those behind the command `/keep`."
  @spec marks(%{optional(atom()) => term()}) :: String.t() | :answered | nil
  def marks(%{kind: :command, command: "keep", text: text}), do: marked("keep #{text}")
  def marks(%{kind: :command}), do: nil
  def marks(%{text: text}), do: marked(text)

  @doc "The message a \"keep\" answers, in a list of one, or none: when it answers none, or one that was not heard since the room was told."
  @spec answered(%{optional(atom()) => term()}, DateTime.t()) :: [ChannelEvent.t()]
  def answered(%{reply_to: nil}, _since), do: []

  def answered(%{reply_to: message_id, account_id: account_id} = keep, since) do
    ChannelEvent
    |> Ash.Query.for_read(:engine_read, %{}, tenant: keep.site_id, context: @engine)
    |> Ash.Query.filter(account_id == ^account_id and room_external_id == ^keep.room_external_id)
    |> Ash.Query.filter(message_id == ^message_id and inserted_at > ^since and not from_bot?)
    |> Ash.Query.filter(kind in ^@heard and state == :told and not is_nil(text) and text != "")
    |> Ash.Query.limit(1)
    |> Ash.read!(page: false)
  end

  defp note(event, text, room),
    do: %{
      key: event.id,
      title: MishkaAutomation.Knowledge.Source.Text.first_line(text),
      hash: hash(text),
      source: "chat_message",
      writer: writer(event.account_id, event.from_external_id),
      input: %{text: text, from: name(room)}
    }

  @doc "Whose words an entry holds, by which they are found again when that person asks to be forgotten."
  @spec writer(String.t(), String.t()) :: String.t()
  def writer(account_id, external_id), do: hash(account_id <> ":" <> external_id)

  @doc "What a source of `room` is called: the platform and the room."
  @spec name(ChannelRoom.t()) :: String.t()
  def name(%{account: %{platform: platform}} = room) do
    label =
      case Plugins.fetch(:platforms, platform) do
        {:ok, module} -> module.info().label
        :error -> platform
      end

    String.slice("#{label} · #{room.name || room.external_id}", 0, 200)
  end

  defp hash(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)
end
