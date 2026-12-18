# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubRuleOwner do
  @moduledoc """
  Keeps a read of `MishkaAutomation.HubRule` to one scope's rules (#193): one MCP's with the
  argument `mcp_id`, one key's with `client_id`, else the rules of no row (a site's or All
  sites'). With `site?: true`, a read of no row also keeps the argument `site_id`'s rules alone
  (nil: All sites').
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, opts, _context) do
    case {Ash.Query.get_argument(query, :mcp_id), Ash.Query.get_argument(query, :client_id)} do
      {mcp_id, _client_id} when is_binary(mcp_id) ->
        Ash.Query.filter(query, mcp_id == ^mcp_id)

      {nil, client_id} when is_binary(client_id) ->
        Ash.Query.filter(query, client_id == ^client_id)

      {nil, nil} ->
        query
        |> Ash.Query.filter(is_nil(mcp_id) and is_nil(client_id))
        |> site(opts[:site?], Ash.Query.get_argument(query, :site_id))
    end
  end

  defp site(query, true, nil), do: Ash.Query.filter(query, is_nil(site_id))
  defp site(query, true, site_id), do: Ash.Query.filter(query, site_id == ^site_id)
  defp site(query, _any_site, _site_id), do: query
end
