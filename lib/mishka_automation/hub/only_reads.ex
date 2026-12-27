# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OnlyReads do
  @moduledoc """
  Whether a client of the hub (`MishkaAutomation.HubClient`) only reads: its own Read only, or its
  MCP's (`MishkaAutomation.Hub.Group.only_reads?/1`), one in code or one the site made, paused or not.
  The one meaning of it, for what a client may be given (`:trust_live`), for what it loses
  (`MishkaAutomation.Resources.Changes.HubLiveTrust`) and for every page
  (`MishkaAutomation.HubClient`'s `only_reads`).

  An MCP whose tools all happen to read is not one that only reads: the next tool added to it may write.
  """

  require Ash.Query

  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaAutomation.HubMcp

  @doc "Whether `client` only reads. One read of its MCP, for one the site made and a client that may write."
  @spec client?(map()) :: boolean()
  def client?(client), do: [client] |> clients() |> hd()

  @doc """
  Whether each of `clients` (`read_only`, `group` and `site_id`) only reads, in their order: one
  read for each site whose own MCPs they are on, none when every one is on an MCP in code.
  """
  @spec clients([map()]) :: [boolean()]
  def clients(clients) do
    of_code = Map.new(Catalog.groups(), &{&1.key, Group.only_reads?(&1)})
    made = made(clients, of_code)

    Enum.map(clients, fn client ->
      client.read_only or Map.get(of_code, client.group, false) or
        MapSet.member?(made, {client.site_id, client.group})
    end)
  end

  defp made(clients, of_code) do
    clients
    |> Enum.reject(&(&1.read_only or is_map_key(of_code, &1.group)))
    |> Enum.group_by(& &1.site_id, & &1.group)
    |> Enum.flat_map(fn {site_id, keys} ->
      HubMcp
      |> Ash.Query.filter(key in ^Enum.uniq(keys) and (reads_only or access == :open))
      |> Ash.Query.select([:key, :site_id])
      |> Ash.read!(authorize?: false, tenant: site_id)
      |> Enum.map(&{site_id, &1.key})
    end)
    |> MapSet.new()
  end
end
