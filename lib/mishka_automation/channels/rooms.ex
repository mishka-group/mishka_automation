# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Rooms do
  @moduledoc """
  The rooms of a site's chats (`MishkaAutomation.ChannelRoom`) as something a person picks: where a
  workflow listens, where a step or an alert writes.

  A picked room is kept as `"room.<id>"`, and every room of one account as `"account.<id>"`, the key
  the account has among the site's channels (`MishkaAutomation.Hooks.ChatAccounts`). A key names a
  row and gives no right: it is always read on the site that holds it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelAccount, ChannelRoom, Plugins}

  @live [:connected, :paused, :failing]

  @doc "The key of a room."
  @spec key(ChannelRoom.t() | String.t()) :: String.t()
  def key(%{id: id}), do: key(id)
  def key(id) when is_binary(id), do: "room." <> id

  @doc "The key of every room of an account."
  @spec account_key(String.t()) :: String.t()
  def account_key(id), do: "account." <> id

  @doc "The id in the key of a room, or nil for any other text."
  @spec id_of(term()) :: String.t() | nil
  def id_of("room." <> id), do: uuid(id)
  def id_of(_another), do: nil

  defp uuid(id) do
    case Ash.Type.cast_input(:uuid, id, []) do
      {:ok, id} -> id
      _not_one -> nil
    end
  end

  @doc """
  The rooms of the site `site_id` that something may be written to, as `{words, key}`, by name: those
  `actor` may read (`:system` reads every one) whose account is connected and still in them, on
  `platform` alone when it is named. One query.
  """
  @spec options(String.t() | nil, map() | :system | nil, String.t() | nil) ::
          [{String.t(), String.t()}]
  def options(site_id, actor, platform \\ nil) do
    for room <- rooms(site_id, actor),
        platform in [nil, room.account.platform],
        do: {label(room, room.account), key(room)}
  end

  @doc """
  Where a workflow may listen, as `{words, key}`: every room of each account first, then each room
  (`options/2`). Two queries.
  """
  @spec places(String.t() | nil, map() | nil) :: [{String.t(), String.t()}]
  def places(site_id, actor) do
    accounts =
      for account <- accounts(site_id, actor) do
        {gettext("Every room of {$account}", account: account_label(account)),
         account_key(account.id)}
      end

    accounts ++ options(site_id, actor)
  end

  @doc """
  `options` with `kept` among them when what a form holds is no longer offered, so it is not
  dropped unseen.
  """
  @spec with_kept([{String.t(), String.t()}], String.t() | nil) :: [{String.t(), String.t()}]
  def with_kept(options, kept) when kept in [nil, ""], do: options

  def with_kept(options, kept) do
    case Enum.any?(options, fn {_words, key} -> key == kept end) do
      true -> options
      false -> options ++ [{gettext("A room that is not here any more"), kept}]
    end
  end

  @doc """
  What the key of a room or an account names on the site `site_id`, in words, or nil when it is not
  there. One query, as the system: whoever sees the key already sees what holds it.
  """
  @spec name(String.t() | nil, term()) :: String.t() | nil
  def name(site_id, "room." <> _id = key) do
    with %{} = room <- fetch(site_id, key), do: label(room, room.account)
  end

  def name(site_id, "account." <> id) when is_binary(site_id) do
    with id when is_binary(id) <- uuid(id),
         {:ok, %{} = account} <-
           Ash.get(ChannelAccount, id, tenant: site_id, authorize?: false, error?: false) do
      gettext("Every room of {$account}", account: account_label(account))
    else
      _none -> nil
    end
  end

  def name(_site_id, _another), do: nil

  @doc "The room a key names on the site `site_id`, with its account, or nil. One query with a join."
  @spec fetch(String.t() | nil, term()) :: ChannelRoom.t() | nil
  def fetch(site_id, key) when is_binary(site_id) do
    with id when is_binary(id) <- id_of(key),
         {:ok, %{} = room} <-
           Ash.get(ChannelRoom, id,
             tenant: site_id,
             authorize?: false,
             error?: false,
             load: [:account]
           ) do
      room
    else
      _none -> nil
    end
  end

  def fetch(_site_id, _key), do: nil

  @doc "A room as a page names it, with its account, since two accounts may be in rooms of one name."
  @spec label(ChannelRoom.t(), ChannelAccount.t()) :: String.t()
  def label(room, account),
    do: Enum.join([room.name || room.external_id, account_label(account)], " · ")

  defp account_label(account),
    do: Enum.join([account.name | List.wrap(platform(account))], " · ")

  defp platform(account) do
    case Plugins.fetch(:platforms, account.platform) do
      {:ok, module} -> module.info().label
      :error -> nil
    end
  end

  defp rooms(site_id, actor) when is_binary(site_id) do
    ChannelRoom
    |> Ash.Query.filter(is_nil(out_at) and account.state in ^@live)
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.load(:account)
    |> read(site_id, actor)
  end

  defp rooms(_no_site, _actor), do: []

  defp accounts(site_id, actor) when is_binary(site_id) do
    ChannelAccount
    |> Ash.Query.filter(state in ^@live)
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> read(site_id, actor)
  end

  defp accounts(_no_site, _actor), do: []

  defp read(query, site_id, :system),
    do: Ash.read!(query, tenant: site_id, authorize?: false, page: false)

  defp read(query, site_id, actor) do
    case Ash.read(query, tenant: site_id, actor: actor, page: false) do
      {:ok, rows} -> rows
      {:error, _not_allowed} -> []
    end
  end
end
