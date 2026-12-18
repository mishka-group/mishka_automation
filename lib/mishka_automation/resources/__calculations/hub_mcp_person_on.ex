# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.HubMcpPersonOn do
  @moduledoc """
  What a person has on each MCP of the person page's list (`MishkaAutomation.HubMcp` `:hub_list` with a `person`,
  owner item 5), for the `person` argument (a `MishkaCmsCore.Accounts.User` with its permissions):

    * `how`: `:master` (a master may use every MCP), `:listed` (on its list), `:staff` or
      `:everyone` (through their permissions);
    * `listed_id`: their row on its list (`MishkaAutomation.HubMcpPerson`), nil when none, what
      Take off removes;
    * `refusal`: why they may not use it yet (`MishkaAutomation.Hub.Auth.refusal/3`, the door's
      rule), nil when they may: a listed site user while the site keeps its users out waits;
    * `who`: the person's name as the page shows it, for the sentences of a row;
    * `keys`, `agents`, `last_used_at` and `calls`: their live keys and agent sign-ins there, the
      last use and their calls today (`MishkaAutomation.Hub.Numbers.person_on/3`).

  Three reads for every site of the rows, whatever their count: their list rows, then the two of
  `person_on/3`.

      calculate :person_on, :map, MishkaAutomation.Resources.Calculations.HubMcpPersonOn do
        argument :person, :struct, constraints: [instance_of: MishkaCmsCore.Accounts.User]
      end
  """

  use Ash.Resource.Calculation

  require Ash.Query

  alias MishkaAutomation.Hooks.HubMadeGroups
  alias MishkaAutomation.Hub.{Auth, Caller, Group, Numbers}
  alias MishkaAutomation.{HubMcpPerson, People}

  @impl true
  def load(_query, _opts, _context),
    do: [:id, :site_id, :key, :name, :summary, :tools, :reads_only, :access, :rules]

  @impl true
  def calculate(records, _opts, %{arguments: %{person: person}}) do
    on =
      records
      |> Enum.group_by(& &1.site_id)
      |> Enum.reduce(%{}, fn {site_id, rows}, on -> Map.merge(on, site(site_id, rows, person)) end)

    Enum.map(records, &Map.fetch!(on, &1.id))
  end

  defp site(site_id, rows, person) do
    listed = listed(site_id, rows, person)
    {:ok, numbers} = Numbers.person_on(site_id, Enum.map(rows, &{&1.key, person.id}))

    Map.new(rows, fn mcp ->
      {mcp.id,
       Map.merge(Map.fetch!(numbers, {mcp.key, person.id}), %{
         how: how(mcp, person, listed),
         who: People.display(person),
         listed_id: Map.get(listed, mcp.id),
         refusal: refusal(mcp, person, site_id, listed)
       })}
    end)
  end

  defp listed(site_id, rows, person) do
    ids = for %{access: :people, id: id} <- rows, do: id

    HubMcpPerson
    |> Ash.Query.filter(user_id == ^person.id and mcp_id in ^ids)
    |> Ash.Query.select([:id, :mcp_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.mcp_id, &1.id})
  end

  defp how(_mcp, %{site_id: nil}, _listed), do: :master
  defp how(%{access: :people, id: id}, _person, listed) when is_map_key(listed, id), do: :listed
  defp how(%{access: access}, _person, _listed), do: access

  defp refusal(mcp, person, site_id, listed) do
    with {:ok, group} <- mcp |> HubMadeGroups.group() |> Group.builder(),
         {:ok, caller} <- Caller.builder(%{user: person, site_id: site_id, group: group.key}) do
      Auth.refusal(caller, group, listed |> Map.keys() |> MapSet.new())
    else
      _unbuilt -> :not_staff
    end
  end
end
