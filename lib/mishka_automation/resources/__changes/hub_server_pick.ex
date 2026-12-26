# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubServerPick do
  @moduledoc """
  Which operations of an API's description are tools (`MishkaAutomation.HubServer :pick`): `add`
  joins those that are now (`MishkaAutomation.Hub.Servers.OpenApi.picks/1`), `drop` leaves them, and
  the names are kept in the order the description lists them.

  Only an operation the last read offered can join, and at most `limits/0` of the kind stay; more is
  refused with a sentence and nothing changes. A picked operation the description no longer lists
  keeps its place, so it is a tool again when it is back, until a person takes it out.

  The row is locked while its picks are read, so two people who pick at once lose none.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Servers.OpenApi
  alias MishkaAutomation.Hub.Strict
  alias MishkaAutomation.HubServer

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &pick/1)

  defp pick(changeset) do
    server = locked(changeset.data)
    known = for %{"left" => nil, "name" => name} <- server.offered, do: name
    add = Changeset.get_argument(changeset, :add)

    picked =
      ordered(
        Enum.uniq(OpenApi.picks(server) ++ add) -- Changeset.get_argument(changeset, :drop),
        known
      )

    most = OpenApi.limits().max_tools

    case {add -- known, length(picked)} do
      {[], count} when count <= most ->
        Changeset.force_change_attribute(changeset, :picked, picked)

      {[], count} ->
        refused(
          changeset,
          gettext(
            "That makes {$count :number} tools, and a server has at most {$most :number}. Take some out first.",
            count: count,
            most: most
          )
        )

      {unknown, _count} ->
        refused(
          changeset,
          gettext("{$keys} can't be a tool.", keys: Strict.names(unknown))
        )
    end
  end

  defp locked(%{id: id, site_id: site_id}) do
    HubServer
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:picked, :tools, :offered])
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(authorize?: false, tenant: site_id)
  end

  defp ordered(names, known) do
    asked = Map.from_keys(names, true)
    listed = Enum.filter(known, &is_map_key(asked, &1))
    listed ++ (names -- listed)
  end

  defp refused(changeset, message),
    do: Changeset.add_error(changeset, field: :add, message: message)
end
