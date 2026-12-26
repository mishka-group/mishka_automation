# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Rooms do
  @moduledoc """
  The rooms of a chat a team or a bot lives in (#58, #59), as their pages show them, and what a person sets for all
  the rooms of a team on one platform at once: who may give work, how an answer goes out, and whether the team
  rests there.

  Each is kept on the room (`MishkaAutomation.ChannelRoom`), where it may be stricter than its account and never
  looser (`MishkaAutomation.Channels.Rules`), and is written as the room's own form writes it, with the same rights.
  """

  alias MishkaAutomation.{Bot, BotTeam, ChannelRoom, Scope}
  alias MishkaAutomation.Channels.Rules

  require Ash.Query

  @doc """
  The rooms where people reach `record`, by name, with their accounts: a team's own, a member's team's, or those of a
  bot on its own. One the account was taken out of, or whose account is disconnected, is left out. None for a
  `person` who may not read the chats of the site. One query.
  """
  @spec of(BotTeam.t() | Bot.t(), map()) :: [ChannelRoom.t()]
  def of(%BotTeam{id: id} = team, person), do: read([team_id: id], team.site_id, person)
  def of(%Bot{team_id: nil, id: id} = bot, person), do: read([bot_id: id], bot.site_id, person)
  def of(%Bot{team_id: id} = bot, person), do: read([team_id: id], bot.site_id, person)

  defp read(whose, site_id, person) do
    ChannelRoom
    |> Ash.Query.filter(^whose)
    |> Ash.Query.filter(is_nil(out_at) and account.state != :disconnected)
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.load(account: [:linked])
    |> Ash.read(tenant: site_id, actor: person, page: false)
    |> case do
      {:ok, rooms} -> rooms
      {:error, _may_not_read_them} -> []
    end
  end

  @doc "Those of `rooms` on the platform `key`."
  @spec on([ChannelRoom.t()], String.t()) :: [ChannelRoom.t()]
  def on(rooms, key), do: Enum.filter(rooms, &(&1.account.platform == key))

  @doc "How the rule `:work` or `:reply` stands in every one of `rooms`, or nil when they differ."
  @spec rule([ChannelRoom.t()], :work | :reply) :: String.t() | nil
  def rule(rooms, name) do
    case rooms |> Enum.map(&stands(&1, name)) |> Enum.uniq() do
      [one] -> one
      _they_differ -> nil
    end
  end

  defp stands(room, :work), do: Rules.work(room.account, room)
  defp stands(room, :reply), do: Rules.reply(room.account, room)

  @doc "What a rule may be set to in `rooms`: as loose as the loosest of their accounts, or stricter."
  @spec choices([ChannelRoom.t()], :work | :reply) :: [String.t()]
  def choices(rooms, name) do
    order = if name == :work, do: Rules.people(roles?(rooms)), else: Rules.replies()
    loosest = rooms |> Enum.map(&Map.fetch!(Rules.of(&1.account), name)) |> Enum.uniq()
    Enum.drop_while(order, &(&1 not in loosest))
  end

  # A role that nobody picked lets nobody in, so it is no answer yet.
  defp roles?(rooms), do: rooms != [] and Enum.all?(rooms, &(Rules.of(&1.account).roles != []))

  @doc "Who may ask a bot of `rooms`, by the rule of their account, or nil when their accounts differ."
  @spec ask([ChannelRoom.t()]) :: String.t() | nil
  def ask(rooms) do
    case rooms |> Enum.map(&Rules.of(&1.account).ask) |> Enum.uniq() do
      [one] -> one
      _they_differ -> nil
    end
  end

  @doc "Whether every one of `rooms` is held."
  @spec resting?([ChannelRoom.t()]) :: boolean()
  def resting?(rooms), do: rooms != [] and Enum.all?(rooms, & &1.paused_at)

  @doc "Arranges all of `rooms` in one go as `person`: all of them, or none."
  @spec arrange([ChannelRoom.t()], map(), map()) :: {:ok, [ChannelRoom.t()]} | {:error, term()}
  def arrange(rooms, params, person),
    do: Ash.transact(ChannelRoom, fn -> each(rooms, params, person) end)

  defp each(rooms, params, person) do
    Enum.reduce_while(rooms, {:ok, []}, fn room, {:ok, done} ->
      case Scope.update(room, :arrange, params, person, quiet()) do
        {:ok, room} -> {:cont, {:ok, [room | done]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  # They change together, in one transaction.
  defp quiet, do: [context: %{warn_on_transaction_hooks?: false}]
end
