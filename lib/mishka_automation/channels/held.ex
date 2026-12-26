# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Held do
  @moduledoc """
  What a chat still waits for because a person looks first (#60): the open cards of the runs that the
  messages of an account started, for the log of the chat (`MishkaAutomation.Channels.Passed`). An answer that
  asks is one (`MishkaAutomation.Channels.Reply`), and so is any other step of such a run.

  A card is a `MishkaAutomation.Wait` with only what the log says of it: when it was asked, whom it asks
  (`asked/1`), the room, who wrote there, and whether it is the answer itself. Its text is not read, so whoever may
  read the chat needs no right to the decisions. The card opens only for who may answer it.

  The answer of a bot that a person looks at first (`MishkaAutomation.BotItem` in the state `:draft`) is one too
  (`drafts/3`, `draft/3`), by the same rule: when, where, to whom and who sends it, never what it says.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  require Ash.Query

  alias MishkaAutomation.{BotItem, ChannelRoom, Wait}
  alias MishkaAutomation.Decisions.People

  @engine %{private: %{ash_oban?: true}}

  @doc """
  The newest `count` open cards of the accounts `ids` of the site `site_id`, which the reader `actor` may read. One
  query, and one for the names of the people they ask.
  """
  @spec list([String.t()], String.t(), map(), pos_integer()) :: [Wait.t()]
  def list(ids, site_id, actor, count) do
    ids
    |> open(site_id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(count)
    |> Ash.read!()
    |> named(actor)
  end

  @doc "The open card `id` of one of the accounts `ids`, as `list/4` reads it, or nil."
  @spec fetch([String.t()], String.t(), map(), String.t()) :: Wait.t() | nil
  def fetch(ids, site_id, actor, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Wait{} = card <- ids |> open(site_id) |> Ash.Query.filter(id == ^id) |> Ash.read_one!() do
      [card] |> named(actor) |> hd()
    else
      _none -> nil
    end
  end

  @doc """
  The newest `count` answers of bots that wait for a person in the chats of the accounts `ids`. One query, and one for
  their rooms.
  """
  @spec drafts([String.t()], String.t(), pos_integer()) :: [BotItem.t()]
  def drafts(ids, site_id, count) do
    ids
    |> ready(site_id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(count)
    |> Ash.read!()
    |> in_rooms(site_id)
  end

  @doc "The waiting answer `id` of a bot in a chat of the accounts `ids`, as `drafts/3` reads it, or nil."
  @spec draft([String.t()], String.t(), String.t()) :: BotItem.t() | nil
  def draft(ids, site_id, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %BotItem{} = item <-
           ids |> ready(site_id) |> Ash.Query.filter(id == ^id) |> Ash.read_one!() do
      [item] |> in_rooms(site_id) |> hd()
    else
      _none -> nil
    end
  end

  # An item names its message by its account (`MishkaAutomation.Channels.Taking.event_key/1`).
  defp ready(ids, site_id) do
    BotItem
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(state == :draft and fragment("split_part(?, ':', 1)", event_key) in ^ids)
    |> Ash.Query.select([
      :id,
      :site_id,
      :bot_id,
      :inserted_at,
      :state,
      :room,
      :guest_name,
      :event_key
    ])
    |> Ash.Query.load(:bot_name)
  end

  defp in_rooms(items, site_id) do
    ids = Enum.map(items, & &1.room)

    rooms =
      ChannelRoom
      |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!(page: false)
      |> Map.new(&{&1.id, &1.name || &1.external_id})

    Enum.map(items, &Ash.Resource.put_metadata(&1, :room_name, rooms[&1.room]))
  end

  @doc "Whom a card or the answer of a bot waits for, in a few words."
  @spec asked(Wait.t() | BotItem.t()) :: String.t()
  def asked(%BotItem{bot_name: name}),
    do: gettext("whoever answers for {$bot}", bot: name)

  def asked(%Wait{} = card),
    do: People.who(asks(card), Ash.Resource.get_metadata(card, :named) || %{})

  @doc "The account whose message started the card's run, or was asked of the bot."
  @spec account_id(Wait.t() | BotItem.t()) :: String.t()
  def account_id(%BotItem{event_key: key}), do: key |> String.split(":", parts: 2) |> hd()
  def account_id(%Wait{calculations: %{account_id: id}}), do: id

  @doc "The room of the message, who wrote it, and whether the card is the answer to it."
  @spec told(Wait.t() | BotItem.t()) :: %{
          room: String.t() | nil,
          from: String.t() | nil,
          answer?: boolean()
        }
  def told(%BotItem{} = item),
    do: %{
      room: Ash.Resource.get_metadata(item, :room_name),
      from: item.guest_name,
      answer?: true
    }

  def told(%Wait{calculations: told}),
    do: %{room: told.room, from: told.from, answer?: told.answer? == true}

  defp open(ids, site_id) do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, context: @engine)
    |> Ash.Query.filter(
      state == :open and kind == :decision and run.started_by_kind == :chat and
        fragment("? ->> 'account_id'", run.input) in ^ids
    )
    |> Ash.Query.select([:id, :site_id, :inserted_at, :asked, :given_to_id, :state])
    |> Ash.Query.calculate(:account_id, :string, expr(fragment("? ->> 'account_id'", run.input)))
    |> Ash.Query.calculate(:room, :string, expr(fragment("? ->> 'room_name'", run.input)))
    |> Ash.Query.calculate(:from, :string, expr(fragment("? ->> 'from'", run.input)))
    |> Ash.Query.calculate(
      :answer?,
      :boolean,
      expr(fragment("(? ->> 'answers_chat')::boolean", decision))
    )
  end

  # A card that was given to somebody waits for them.
  defp asks(%{given_to_id: id}) when is_binary(id), do: ["user:" <> id]
  defp asks(%{asked: asked}), do: asked

  defp named(cards, actor) do
    people =
      for(card <- cards, "user:" <> id <- asks(card), do: id)
      |> MishkaAutomation.People.by_id(actor)

    Enum.map(cards, &Ash.Resource.put_metadata(&1, :named, people))
  end
end
