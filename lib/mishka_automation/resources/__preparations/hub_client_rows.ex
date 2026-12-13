# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubClientRows do
  @moduledoc """
  The reads of the MCP hub page's Clients (`MishkaAutomation.Resources.Fragments.HubClientAdmin`):
  the newest first, `connected: true` keeping only the clients connected now (not revoked, used in
  the last `MishkaAutomation.Resources.Fragments.HubClientAdmin.connected_minutes/0` minutes),
  `person` keeping one person's (whom they act as, One person's Agent access tab), and what a row
  draws: whether it is connected now, how many calls it made today and whom it acts as, in one site as the reader may
  see them (`user_text`), on All sites (a master, no tenant) the account itself, since
  `user_text` reads in the site's tenant, which All sites has not.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.Resources.Fragments.HubClientAdmin

  @impl true
  def prepare(query, _opts, context) do
    query
    |> connected(Ash.Query.get_argument(query, :connected))
    |> person(Ash.Query.get_argument(query, :person))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.load([:connected_now, :calls_today | who(query.tenant, context.actor)])
  end

  defp connected(query, true) do
    since = DateTime.add(DateTime.utc_now(), -HubClientAdmin.connected_minutes() * 60, :second)
    Ash.Query.filter(query, is_nil(revoked_at) and last_used_at >= ^since)
  end

  defp connected(query, _all), do: query

  defp person(query, nil), do: query
  defp person(query, user_id), do: Ash.Query.filter(query, user_id == ^user_id)

  defp who(nil, %{site_id: nil}), do: [user: [:email, :name]]
  defp who(_site, _reader), do: [:user_text]
end
