# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Chat do
  @moduledoc """
  A site with a real account on the practice chat (`MishkaAutomation.Channels.Practice`), for a test
  of whatever is heard or said there: a bot, a workflow, a hook on `"automation:channel:heard"`.
  Everything goes the way it goes for a person: the account is connected in its steps, and what
  somebody writes is signed and posted to the site's own address.

      setup :serve_localhost!
      setup :automation_site

      test "an order is read in a chat", ctx do
        chat = connect_chat!(ctx)
        say(chat, "/order 12")
        drain()
        assert [%{taken_by: "my_extension"}] = events(chat)
      end

  The site is the one its host names, so the test takes `serve_localhost!/1` and is `async: false`.
  `room/0` and `person/0` are the private chat with Lena; `group/0` is a group.
  """

  alias MishkaAutomation.{ChannelAccount, ChannelDelivery, ChannelEvent, ChannelRoom, Scope}
  alias MishkaAutomation.Channels.Practice
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Test.Engine

  @typedoc "A connected account, the token of its bot, and who plays the people."
  @type t :: %{account: ChannelAccount.t(), token: String.t()}

  @plays %{"practice" => Practice, "telegram" => Practice.Telegram}
  @lena %{id: "41", name: "Lena Fischer"}
  @private %{id: "p41", name: "Lena Fischer", kind: :direct}
  @group %{id: "g7", name: "Support chat", kind: :group}

  @doc "The person who writes unless a test names another."
  @spec person() :: World.person()
  def person, do: @lena

  @doc "The private chat with `person/0`."
  @spec room() :: World.room()
  def room, do: @private

  @doc "A group the bot can be in."
  @spec group() :: World.room()
  def group, do: @group

  @doc """
  An account of the context's site on the practice chat, connected by its admin (`by:` another
  person) in all of its steps. `name:` is its bot's. `plays: "telegram"` connects it on Telegram,
  which the practice chat then plays (`MishkaAutomation.Channels.Practice.Telegram`).
  """
  @spec connect_chat!(map(), keyword()) :: t()
  def connect_chat!(%{site: site} = ctx, opts \\ []) do
    by = opts[:by] || ctx.admin
    platform = opts[:plays] || "practice"
    token = World.make_bot(opts[:name] || "Shop helper", site.id, @plays[platform])

    {:ok, account} =
      Scope.create(ChannelAccount, :connect, %{platform: platform}, by, site.id)

    chat =
      %{account: account, token: token}
      |> step(:next, by)
      |> step(:check, by, %{values: %{"token" => token}})
      |> step(:next, by)
      |> step(:set_up, by)
      |> step(:next, by)

    200 = say(chat, "/start")
    :ok = Engine.drain()

    chat |> read() |> step(:next, by) |> step(:next, by)
  end

  @doc "Runs one action of the chat's account as `by`."
  @spec step(t(), atom(), map(), map()) :: t()
  def step(chat, action, by, params \\ %{}) do
    {:ok, account} = Scope.update(chat.account, action, params, by)
    %{chat | account: account}
  end

  @doc "The chat with its account as it is now."
  @spec read(t()) :: t()
  def read(%{account: account} = chat),
    do: %{chat | account: Ash.reload!(account, tenant: account.site_id, authorize?: false)}

  @doc """
  Somebody writes `text`: in the private chat as `person/0`, or `in:` a room and `as:` a person.
  Answers how the site answered, 200 when it was kept.
  """
  @spec say(t(), String.t(), keyword()) :: pos_integer() | :nowhere | :kept
  def say(chat, text, opts \\ []) do
    {_event, status} =
      World.say(chat.token, opts[:in] || @private, opts[:as] || @lena, text, opts)

    status
  end

  @doc "What the chat told the site, the oldest first."
  @spec events(t()) :: [ChannelEvent.t()]
  def events(chat), do: rows(ChannelEvent, chat)

  @doc "The rooms its account is in or was in, the oldest first."
  @spec rooms(t()) :: [ChannelRoom.t()]
  def rooms(chat), do: rows(ChannelRoom, chat)

  @doc "What the site sent, or waits to send, to its rooms, the first asked for first."
  @spec deliveries(t()) :: [ChannelDelivery.t()]
  def deliveries(chat), do: rows(ChannelDelivery, chat)

  @doc "What was said in `in:` a room, the private chat unless it is named, as `{who, text}`."
  @spec lines(t(), keyword()) :: [{String.t(), String.t()}]
  def lines(chat, opts \\ []) do
    {:ok, bot} = World.bot(chat.token)
    room = opts[:in] || @private
    for line <- get_in(bot.rooms, [room.id, :lines]) || [], do: {line.from.name, line.text}
  end

  @doc "How the chat ends the sends from now on (`MishkaAutomation.Channels.Practice.World.answer_with/2`)."
  @spec answer_with(t(), World.answers()) :: :ok
  def answer_with(chat, answers), do: World.answer_with(chat.token, answers)

  defp rows(resource, %{account: account}) do
    resource
    |> Ash.Query.filter_input(%{account_id: %{eq: account.id}})
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(tenant: account.site_id, authorize?: false, page: false)
  end
end
