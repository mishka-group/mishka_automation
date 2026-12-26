# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Passed do
  @moduledoc """
  What passed between a site and the chats of one platform, as the page of the platform reads it (#60):
  its accounts and their numbers (`accounts/2`, `numbers/1`), the newest messages of both ways in one order (`list/4`), one of them
  (`fetch/3`), and sending again what was not delivered (`again/2`).

  A line is a `MishkaAutomation.ChannelEvent` that was heard, a
  `MishkaAutomation.ChannelDelivery` that was sent, or a card or an answer of a bot that a person looks at first
  (`MishkaAutomation.Channels.Held`). Its `id` names which: `"in-<id>"`, `"out-<id>"`, `"card-<id>"` or
  `"item-<id>"`.
  """

  require Ash.Query

  alias MishkaAutomation.{
    BotItem,
    ChannelAccount,
    ChannelDelivery,
    ChannelEvent,
    ChannelRoom,
    Scope,
    Wait
  }

  alias MishkaAutomation.Channels.Held

  @numbers [
    :rooms_in,
    :groups_in,
    :channels_in,
    :last_heard,
    :teams_here,
    :team_names,
    :linked,
    :heard_today,
    :sent_today,
    :failed,
    :uncertain,
    :last_failure
  ]
  @views ~w(all waits refused)
  @page 30
  @at_once 200

  @type line :: ChannelEvent.t() | ChannelDelivery.t() | Wait.t() | BotItem.t()

  @doc "The views of the log: everything, what waits for somebody or something, and what was refused."
  @spec views() :: [String.t()]
  def views, do: @views

  @doc "How many lines `list/4` reads at first."
  @spec page() :: pos_integer()
  def page, do: @page

  @doc """
  The accounts of the site `site_id` that `actor` may read, as
  `MishkaAutomation.Channels.Accounts.list/2` reads them, each with its numbers and who connected
  it, and those that were disconnected last. One query, and one for the people.
  """
  @spec accounts(String.t(), map()) :: [ChannelAccount.t()]
  def accounts(site_id, actor) do
    ChannelAccount
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.load([:connected_by_name, :socket | @numbers])
    |> Ash.read!(page: false)
    |> Enum.sort_by(&(&1.state == :disconnected))
  end

  @doc """
  The numbers of `accounts` (`accounts/2`) together: the rooms, the linked people, what passed today, what was not
  delivered and why the newest was not, and what may have arrived. An account that was disconnected is in no room
  and has nobody. No query.
  """
  @spec numbers([ChannelAccount.t()]) :: %{
          rooms: non_neg_integer(),
          groups: non_neg_integer(),
          channels: non_neg_integer(),
          teams: non_neg_integer(),
          team_names: [String.t()],
          linked: non_neg_integer(),
          heard: non_neg_integer(),
          sent: non_neg_integer(),
          failed: non_neg_integer(),
          uncertain: non_neg_integer(),
          why: String.t() | nil
        }
  def numbers(accounts) do
    sum = fn key -> Enum.sum_by(accounts, &Map.fetch!(&1, key)) end
    on = Enum.reject(accounts, &(&1.state == :disconnected))
    there = fn key -> Enum.sum_by(on, &Map.fetch!(&1, key)) end

    %{
      rooms: there.(:rooms_in),
      groups: there.(:groups_in),
      channels: there.(:channels_in),
      teams: there.(:teams_here),
      team_names: on |> Enum.flat_map(& &1.team_names) |> Enum.uniq() |> Enum.sort(),
      linked: there.(:linked),
      heard: sum.(:heard_today),
      sent: sum.(:sent_today),
      failed: sum.(:failed),
      uncertain: sum.(:uncertain),
      why: Enum.find_value(accounts, & &1.last_failure)
    }
  end

  @doc "How many rooms `account` is in and the names of the first `count`, for the question before it ends."
  @spec stops(ChannelAccount.t(), map(), pos_integer()) :: {non_neg_integer(), [String.t()]}
  def stops(%{id: id, site_id: site_id}, actor, count \\ 3) do
    page =
      ChannelRoom
      |> Ash.Query.filter(account_id == ^id and is_nil(out_at))
      |> Ash.Query.sort(name: :asc, id: :asc)
      |> Ash.read!(tenant: site_id, actor: actor, page: [limit: count, count: true])

    {page.count, Enum.map(page.results, &(&1.name || &1.external_id))}
  end

  @doc """
  The newest `count` messages of `accounts` in `view` (`views/0`), both ways, the newest first. Seven
  queries at most: what was heard, what was sent, the rooms it was sent to, what a person looks at first of
  a workflow and of a bot, and their names and rooms.
  """
  @spec list([ChannelAccount.t()], map(), String.t(), pos_integer()) :: [line()]
  def list([], _actor, _view, _count), do: []

  def list([%{site_id: site_id} | _rest] = accounts, actor, view, count) do
    ids = Enum.map(accounts, & &1.id)
    call = [tenant: site_id, actor: actor, page: false]

    heard = ChannelEvent |> newest(ids, count) |> heard(view) |> Ash.read!(call)

    sent =
      ChannelDelivery
      |> newest(ids, count)
      |> sent(view)
      |> Ash.Query.load(:room)
      |> Ash.read!(call)

    held =
      if view == "refused",
        do: [],
        else: Held.list(ids, site_id, actor, count) ++ Held.drafts(ids, site_id, count)

    (heard ++ sent ++ held)
    |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
    |> Enum.take(count)
  end

  defp newest(resource, ids, count) do
    resource
    |> Ash.Query.filter(account_id in ^ids)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(count)
  end

  defp heard(query, "waits"), do: Ash.Query.filter(query, state == :waiting)
  defp heard(query, "refused"), do: Ash.Query.filter(query, state == :refused)
  defp heard(query, _all), do: query

  defp sent(query, "waits"),
    do: Ash.Query.filter(query, state in [:queued, :sending, :uncertain])

  defp sent(query, "refused"), do: Ash.Query.filter(query, state == :failed)
  defp sent(query, _all), do: query

  @doc "The id of a line."
  @spec id(line()) :: String.t()
  def id(%ChannelEvent{id: id}), do: "in-" <> id
  def id(%ChannelDelivery{id: id}), do: "out-" <> id
  def id(%Wait{id: id}), do: "card-" <> id
  def id(%BotItem{id: id}), do: "item-" <> id

  @doc "The line `id` of one of `accounts` with its room, or nil. At most two queries."
  @spec fetch([ChannelAccount.t()], map(), String.t()) :: line() | nil
  def fetch(accounts, actor, "in-" <> id), do: fetch(ChannelEvent, accounts, actor, id)
  def fetch(accounts, actor, "out-" <> id), do: fetch(ChannelDelivery, accounts, actor, id)

  def fetch([%{site_id: site_id} | _rest] = accounts, actor, "card-" <> id),
    do: accounts |> Enum.map(& &1.id) |> Held.fetch(site_id, actor, id)

  def fetch([%{site_id: site_id} | _rest] = accounts, _actor, "item-" <> id),
    do: accounts |> Enum.map(& &1.id) |> Held.draft(site_id, id)

  def fetch(_accounts, _actor, _another), do: nil

  defp fetch(_resource, [], _actor, _id), do: nil

  defp fetch(resource, [%{site_id: site_id} | _rest] = accounts, actor, id) do
    call = [tenant: site_id, actor: actor, error?: false, load: [:room]]

    with {:ok, %{account_id: account_id} = line} <- Ash.get(resource, id, call),
         true <- Enum.any?(accounts, &(&1.id == account_id)) do
      line
    else
      _none -> nil
    end
  end

  @doc """
  Puts the messages of `accounts` that were not delivered in their rooms' queues once more, the
  oldest first, #{@at_once} at most, as `actor`. Answers how many. What may have arrived is left: a
  person sends that again one by one.
  """
  @spec again([ChannelAccount.t()], map()) :: non_neg_integer()
  def again([], _actor), do: 0

  def again([%{site_id: site_id} | _rest] = accounts, actor) do
    ids = Enum.map(accounts, & &1.id)

    ChannelDelivery
    |> Ash.Query.filter(account_id in ^ids and state == :failed)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.limit(@at_once)
    |> Ash.read!(tenant: site_id, actor: actor, page: false)
    |> Enum.count(&match?({:ok, _queued}, Scope.update(&1, :again, %{}, actor)))
  end
end
