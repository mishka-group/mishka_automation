# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubSignInRows do
  @moduledoc """
  The reads of the sign-ins tables (`MishkaAutomation.Resources.Fragments.HubSignInAdmin`): the
  newest first, `server` and `person` keeping one server's or one person's, and what a row draws:
  whose sign-in it is, in one site as the reader may see them (`user_text`), on All sites (a
  master, no tenant) the account itself; and its server's name and prefix, read on All sites
  through `MishkaAutomation.HubServer`'s `:master_hub_list` (a removed server has no sign-in).
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.HubServer

  @impl true
  def prepare(query, _opts, context) do
    query
    |> kept(:server_id, Ash.Query.get_argument(query, :server))
    |> kept(:user_id, Ash.Query.get_argument(query, :person))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.load(who(query.tenant, context.actor) ++ server(query.tenant, context.actor))
  end

  defp kept(query, _field, nil), do: query
  defp kept(query, :server_id, id), do: Ash.Query.filter(query, server_id == ^id)
  defp kept(query, :user_id, id), do: Ash.Query.filter(query, user_id == ^id)

  defp who(nil, %{site_id: nil}), do: [user: [:email, :name]]
  defp who(_site, _reader), do: [:user_text]

  defp server(nil, actor),
    do: [
      server:
        HubServer
        |> Ash.Query.for_read(:master_hub_list, %{}, actor: actor)
        |> Ash.Query.select([:name])
    ]

  defp server(_site, _actor), do: [server: [:name]]
end
