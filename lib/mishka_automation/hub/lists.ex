# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Lists do
  @moduledoc """
  Between the people on an MCP's list (`MishkaAutomation.HubMcpPerson`) and the clients that act as
  them there (`MishkaAutomation.HubClient`): which rows of the one a change of the other moves.

  A listed person's row says how many live keys they have, and a client's row says when its person is
  not on the list any more, so each of the two tables follows the other resource (gervaz's `also`)
  and reads the rows named here again (`people_of/1`, `clients_of/1`). One read for a change, of ids
  only.
  """

  require Ash.Query

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson}
  alias MishkaCmsCore.Accounts.User

  @doc """
  Whether the hub refuses each of `clients` (`group`, `user_id`, `site_id` and `revoked_at`) as its
  MCP is only for the people listed and its person is not on the list, in their order. A master needs
  no place on it, and a revoked client is over anyway, so both are false.

  No read when every one is on an MCP in code; else one of each site's MCPs of listed people with
  those listed of them, and one of the accounts, only for those who are on no list.
  """
  @spec off([map()]) :: [boolean()]
  def off(clients) do
    of_code = MapSet.new(Catalog.groups(), & &1.key)

    unlisted =
      clients
      |> Enum.reject(&(&1.revoked_at || MapSet.member?(of_code, &1.group)))
      |> Enum.group_by(& &1.site_id)
      |> Enum.flat_map(fn {site_id, on_site} -> unlisted(site_id, on_site) end)

    masters = masters(unlisted)

    refused =
      for {_site_id, _key, user_id} = place <- unlisted,
          user_id not in masters,
          into: MapSet.new(),
          do: place

    Enum.map(clients, &(is_nil(&1.revoked_at) and MapSet.member?(refused, place(&1))))
  end

  defp place(client), do: {client.site_id, client.group, client.user_id}

  defp unlisted(site_id, clients) do
    keys = clients |> Enum.map(& &1.group) |> Enum.uniq()
    users = clients |> Enum.map(& &1.user_id) |> Enum.uniq()

    people =
      HubMcpPerson |> Ash.Query.filter(user_id in ^users) |> Ash.Query.select([:mcp_id, :user_id])

    listed =
      HubMcp
      |> Ash.Query.filter(key in ^keys and access == :people)
      |> Ash.Query.select([:key])
      |> Ash.Query.load(people: people)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.key, MapSet.new(&1.people, fn person -> person.user_id end)})

    clients
    |> Enum.filter(fn %{group: key, user_id: user_id} ->
      is_map_key(listed, key) and user_id not in listed[key]
    end)
    |> Enum.map(&place/1)
  end

  defp masters([]), do: MapSet.new()

  defp masters(places) do
    users = places |> Enum.map(&elem(&1, 2)) |> Enum.uniq()

    User
    |> Ash.Query.filter(id in ^users and is_nil(site_id))
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false)
    |> MapSet.new(& &1.id)
  end

  @doc "The rows of the list its person is on, for a client made, used, changed or revoked."
  @spec people_of(Ash.Notifier.Notification.t()) :: [String.t()]
  def people_of(%{data: %{group: key, user_id: user_id, site_id: site_id}}) do
    HubMcpPerson
    |> Ash.Query.filter(user_id == ^user_id and mcp.key == ^key)
    |> ids(site_id)
  end

  @doc "The clients of a person on an MCP, for one put on its list or taken off."
  @spec clients_of(Ash.Notifier.Notification.t()) :: [String.t()]
  def clients_of(%{data: %{mcp_id: mcp_id, user_id: user_id, site_id: site_id}}) do
    HubClient
    |> Ash.Query.filter(
      user_id == ^user_id and
        exists(HubMcp, id == ^mcp_id and key == parent(group))
    )
    |> ids(site_id)
  end

  defp ids(query, site_id) do
    query
    |> Ash.Query.select([:id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.id)
  end
end
