# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubMcpForPerson do
  @moduledoc """
  What `MishkaAutomation.HubMcp :hub_list` and `:master_hub_list` load: with no `person`
  argument, the `load` option (the hub page's numbers). With one, the person page's "MCPs they may
  use" (owner item 5): it reads that person once, with their permissions, and keeps the MCPs they
  may use (`MishkaAutomation.Hub.Auth.mcps_filter/2`, the
  same rule as the door) and those of listed people that list them but they may not use yet (a
  site user while the site keeps its users out), so a list says what waits. Each row loads
  `person_on` with the person read here, so the calculation reads them no more.

  A person of another site than the read's, or none, finds nothing. On a master's read of every
  site (`:master_hub_list`) a master's list is every MCP of every site, a site person's is their
  own site's.

      prepare {MishkaAutomation.Resources.Preparations.HubMcpForPerson, load: [:numbers, :listed]}
  """

  use Ash.Resource.Preparation

  require Ash.Query

  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.Hub.Auth
  alias MishkaCmsCore.Accounts.User

  @impl true
  def init(opts), do: {:ok, opts}

  @impl true
  def prepare(query, opts, _context) do
    case Ash.Query.get_argument(query, :person) do
      nil ->
        Ash.Query.load(query, Keyword.get(opts, :load, []))

      user_id ->
        case person(user_id) do
          {:ok, %User{} = person} -> kept(query, person, query.tenant)
          _none -> Ash.Query.filter(query, false)
        end
    end
  end

  defp kept(query, %User{site_id: nil} = person, _site_id) do
    query
    |> Ash.Query.filter(^Auth.mcps_filter(person, nil))
    |> Ash.Query.load(person_on: %{person: person})
  end

  defp kept(query, %User{id: user_id, site_id: site_id} = person, site_id) do
    waits = expr(access == :people and exists(people, user_id == ^user_id))

    query
    |> Ash.Query.filter(^Auth.mcps_filter(person, site_id) or ^waits)
    |> Ash.Query.load(person_on: %{person: person})
  end

  defp kept(query, %User{site_id: site_id} = person, nil) do
    query
    |> Ash.Query.filter(site_id == ^site_id)
    |> kept(person, site_id)
  end

  defp kept(query, _person, _site_id), do: Ash.Query.filter(query, false)

  defp person(user_id) when is_binary(user_id),
    do: Ash.get(User, user_id, load: [permissions: [:name]], authorize?: false, tenant: nil)

  defp person(_user_id), do: :error
end
