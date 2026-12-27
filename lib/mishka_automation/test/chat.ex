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

  alias MishkaAutomation.{
    ChannelAccount,
    ChannelDelivery,
    ChannelEvent,
    ChannelIdentity,
    ChannelLinkCode,
    ChannelRoom,
    Scope
  }

  alias MishkaAutomation.Channels.{Accounts, Practice}
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomation.Test.Engine

  @typedoc "A connected account, the token of its bot, and who plays the people."
  @type t :: %{account: ChannelAccount.t(), token: String.t()}

  @plays %{
    "practice" => Practice,
    "telegram" => Practice.Telegram,
    "slack" => Practice.Slack,
    "discord" => Practice.Discord
  }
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
  person) in all of its steps. `name:` is its bot's. `plays: "telegram"`, `"slack"` or `"discord"`
  connects it on that platform, which the practice chat then plays
  (`MishkaAutomation.Channels.Practice.Telegram`, `MishkaAutomation.Channels.Practice.Slack`,
  `MishkaAutomation.Channels.Practice.Discord`).
  """
  @spec connect_chat!(map(), keyword()) :: t()
  def connect_chat!(%{site: site} = ctx, opts \\ []) do
    by = opts[:by] || ctx.admin
    platform = opts[:plays] || "practice"

    {:ok, account} =
      Scope.create(ChannelAccount, :connect, %{platform: platform}, by, site.id)

    guide = guide(account)
    token = made(platform, guide, opts[:name] || "Shop helper", site)
    Enum.reduce(guide.steps, %{account: account, token: token}, &(&2 |> done(&1, by) |> next(by)))
  end

  defp guide(account) do
    {:ok, platform} = Accounts.platform(account)
    Accounts.guide(account, platform, Accounts.host(account.site_id))
  end

  defp made("slack", guide, name, site) do
    [%{code: manifest} | _rest] = guide.steps
    {:ok, token} = manifest |> String.replace("Mishka", name) |> Practice.Slack.make_app(site.id)
    token
  end

  defp made("discord", _guide, name, site), do: Practice.Discord.make_app(name, site.id)
  defp made(platform, _guide, name, site), do: World.make_bot(name, site.id, @plays[platform])

  # What a person does at each kind of step (`MishkaAutomation.Channels.Platform.Guide`).
  defp done(chat, %{kind: :fields}, by), do: step(chat, :check, by, %{values: keys(chat)})
  defp done(chat, %{kind: :auto}, by), do: step(chat, :set_up, by)

  defp done(
         %{account: %{platform: "discord"}} = chat,
         %{kind: :wait, waits_for: :handshake} = at,
         _by
       ) do
    :ok = Practice.Discord.save_address(chat.token, at.code)
    read(chat)
  end

  defp done(chat, %{kind: :wait, waits_for: :handshake}, _by) do
    200 = Practice.Slack.test_address(chat.token)
    read(chat)
  end

  defp done(chat, %{kind: :wait}, _by) do
    200 = say(chat, "/start")
    :ok = Engine.drain()
    read(chat)
  end

  defp done(chat, _said_or_seen, _by), do: chat

  defp next(chat, by), do: step(chat, :next, by)

  defp keys(%{account: %{platform: "slack"}, token: token}), do: Practice.Slack.keys(token)
  defp keys(%{account: %{platform: "discord"}, token: token}), do: Practice.Discord.keys(token)
  defp keys(%{token: token}), do: %{"token" => token}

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
  @spec say(t(), String.t(), keyword()) :: pos_integer() | :nowhere | :told | :kept
  def say(chat, text, opts \\ []) do
    {_event, status} =
      World.say(chat.token, opts[:in] || @private, opts[:as] || @lena, text, opts)

    status
  end

  @doc """
  Links `as:` a person of the chat, `person/0` unless it is named, to `user` of the site, as they do
  it: a code of the site is sent to the bot in a private chat.
  """
  @spec link!(t(), map(), keyword()) :: :ok
  def link!(%{account: account} = chat, user, opts \\ []) do
    who = opts[:as] || @lena
    {:ok, row} = make_code(chat, user, user)

    200 =
      say(chat, sent_as(account.platform, row.__metadata__.code),
        as: who,
        in: %{id: "p" <> who.id, name: who.name, kind: :direct}
      )

    :ok = Engine.drain()

    [_one] =
      ChannelIdentity
      |> Ash.Query.filter_input(%{
        account_id: %{eq: account.id},
        external_id: %{in: [who.id, "U" <> who.id]},
        user_id: %{eq: user.id}
      })
      |> Ash.read!(tenant: account.site_id, authorize?: false, page: false)

    :ok
  end

  # In Slack a slash is Slack's own, so the code is sent alone.
  defp sent_as("slack", code), do: code
  defp sent_as("discord", code), do: "/link " <> code
  defp sent_as(_platform, code), do: "/start " <> code

  @doc "A code for `user`, made by `by`, in the metadata `code` of its row."
  @spec make_code(t(), map(), map()) :: {:ok, ChannelLinkCode.t()} | {:error, term()}
  def make_code(chat, user, by), do: make_code(chat, user, by, %{})

  @doc "`make_code/3` with more `params` of `:make`; no `user` makes one for whoever has it."
  @spec make_code(t(), map() | nil, map(), map()) ::
          {:ok, ChannelLinkCode.t()} | {:error, term()}
  def make_code(%{account: account}, user, by, more) do
    whom = if user, do: %{user_id: user.id}, else: %{whom: :any}
    params = %{account_id: account.id} |> Map.merge(whom) |> Map.merge(more)
    Scope.create(ChannelLinkCode, :make, params, by, account.site_id)
  end

  @doc """
  Presses the button `label` of the newest message that has one in `in:` a room, `as:` a person.
  Answers how the site answered.
  """
  @spec press_button(t(), String.t(), keyword()) :: pos_integer() | :nowhere | :told | :kept
  def press_button(chat, label, opts \\ []) do
    room = opts[:in] || @private
    {:ok, bot} = World.bot(chat.token)

    {id, action} =
      bot.rooms
      |> get_in([room.id, :lines])
      |> Enum.reverse()
      |> Enum.find_value(fn line ->
        button = Enum.find(line.buttons, &(&1["label"] == label))
        button && {line.id, button["action"]}
      end)

    {_event, status} = World.press(chat.token, room, opts[:as] || @lena, id, action)
    status
  end

  @doc """
  Answers the bot's newest message in `in:` a room with `text`, `as:` a person: a reply, or the thread it is in
  where the platform has threads alone. Answers how the site answered.
  """
  @spec answer_bot(t(), String.t(), keyword()) :: pos_integer() | :nowhere | :kept
  def answer_bot(chat, text, opts \\ []) do
    room = opts[:in] || @private
    {:ok, bot} = World.bot(chat.token)

    %{id: id} =
      bot.rooms |> get_in([room.id, :lines]) |> Enum.filter(& &1.from[:bot?]) |> List.last()

    say(chat, text, [reply_to: id] ++ opts)
  end

  @doc """
  Sends the form that the last press opened, where the platform has forms (Discord), with `text` in its field.
  Answers how the site answered.
  """
  @spec fill_form(t(), String.t(), keyword()) :: pos_integer() | :nowhere | :kept
  def fill_form(chat, text, opts \\ []) do
    {_event, status} =
      World.fill(chat.token, opts[:in] || @private, opts[:as] || @lena, text)

    status
  end

  @doc """
  Gives the newest message of `in:` a room to the bot, `as:` a person, with the command in the menu of a
  message, where the platform has one (Discord). Answers how the site answered.
  """
  @spec give(t(), keyword()) :: pos_integer() | :nowhere | :told | :kept
  def give(chat, opts \\ []) do
    room = opts[:in] || @private
    {:ok, bot} = World.bot(chat.token)
    %{id: id} = bot.rooms |> get_in([room.id, :lines]) |> List.last()
    {_event, status} = World.give(chat.token, room, opts[:as] || @lena, id)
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

  @doc """
  The card of an agent's call that changes the page “The mug” and acts as `person`, who is asked, or `asks` is.
  `more` is merged into its `decision`.
  """
  @spec hub_card!(
          map(),
          MishkaCmsCore.Accounts.User.t(),
          MishkaCmsCore.Accounts.User.t() | nil,
          map()
        ) :: MishkaAutomation.Wait.t()
  def hub_card!(ctx, person, asks \\ nil, more \\ %{}) do
    asked = ["user:" <> (asks || person).id]

    decision =
      Map.merge(
        %{
          "kind" => "approval",
          "title" => "Claude Code wants to change the page “The mug”",
          "body" => "title: Blue mugs",
          "tool" => "runtime:page:update",
          "agent" => "claude-code",
          "app" => "Claude Code",
          "via" => "key",
          "card_class" => "hub",
          "about" => %{"section" => "page", "title" => "The mug"},
          "acts_as" => person.id,
          "answered_by" => asked
        },
        more
      )

    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: decision,
        title: decision["title"],
        asked: asked,
        acts_with: ["admin:dashboard:*"],
        until: DateTime.add(DateTime.utc_now(), 3600, :second)
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp rows(resource, %{account: account}) do
    resource
    |> Ash.Query.filter_input(%{account_id: %{eq: account.id}})
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(tenant: account.site_id, authorize?: false, page: false)
  end
end
