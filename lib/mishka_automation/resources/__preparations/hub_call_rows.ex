# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubCallRows do
  @moduledoc """
  The reads of the hub's call log (`MishkaAutomation.Resources.Fragments.HubCallAdmin`): the
  newest first, kept to one client (`client_id`), one tool (`tool`; a name ending in `:` keeps
  every tool it starts, `outside:<prefix>:` one outside server's) or one outcome (`outcome`,
  one of `MishkaAutomation.HubCall.outcomes/0`, or `not_done` for what was refused or failed; another
  word reads nothing) when given, and what a
  line draws: its client's name and whom it acted as, in one site as the reader may see them
  (`user_text`), on All sites the account itself and the client by `HubClient :master_of_calls`.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.{HubCall, HubClient}

  @impl true
  def prepare(query, _opts, context) do
    query
    |> client(Ash.Query.get_argument(query, :client_id))
    |> tool(Ash.Query.get_argument(query, :tool))
    |> outcome(Ash.Query.get_argument(query, :outcome))
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.load(
      [client: client_fields(query.tenant, context.actor)] ++ who(query.tenant, context.actor)
    )
  end

  defp client(query, nil), do: query
  defp client(query, id), do: Ash.Query.filter(query, client_id == ^id)

  defp tool(query, nil), do: query
  defp tool(query, ""), do: query

  defp tool(query, name) do
    case String.ends_with?(name, ":") do
      true -> Ash.Query.filter(query, string_starts_with(tool, ^name))
      false -> Ash.Query.filter(query, tool == ^name)
    end
  end

  defp outcome(query, nil), do: query
  defp outcome(query, "not_done"), do: Ash.Query.filter(query, outcome in [:refused, :failed])

  defp outcome(query, word) do
    case Enum.find(HubCall.outcomes(), &(Atom.to_string(&1) == word)) do
      nil -> Ash.Query.filter(query, false)
      outcome -> Ash.Query.filter(query, outcome == ^outcome)
    end
  end

  # On All sites (no tenant) a client of any site is read by the master's own read, as its call is.
  defp client_fields(nil, actor),
    do:
      HubClient
      |> Ash.Query.for_read(:master_of_calls, %{}, actor: actor)
      |> Ash.Query.select(fields())

  defp client_fields(_site, _actor), do: Ash.Query.select(HubClient, fields())

  defp fields, do: [:id, :site_id, :name, :kind]

  defp who(nil, %{site_id: nil}), do: [user: [:email, :name]]
  defp who(_site, _reader), do: [:user_text]
end
