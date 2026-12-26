# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.Holders do
  @moduledoc """
  Who holds one of the two CMS permissions Automation is opened with, and changing it: the window "Who
  has ..." of Settings, "Who may use it" (#31).

  The CMS gives a permission to a person, not to a role, so the window lists people. `"open"` is
  anything under `admin:dashboard:automation`, `"api"` anything under `admin:api:automation`, a
  wildcard above it included (`MishkaAutomation.Settings.Roles.of_permission/2`).

  Everything is changed through the core's own actions as the person on the page
  (`MishkaAutomation.People.CmsAccess`), so its policies decide: whoever holds the permission area gives
  only what they hold themselves, to people of their own site. `of/3` says the same before they try:

    * `changes?`, or `why` not: no site is picked (a person belongs to one site), or the reader
      does not hold the permission area, or not what they would give. `why` says who can;
    * `locked`: who keeps it whatever the window says, with why: a master, who belongs to no site (read
      as `MishkaAutomation.People.shown/2` says, "A master" to a site's people), an owner, who holds it with all of
      Automation or a wildcard above it, and the reader themselves;
    * `free`: everybody else. With no site picked each says their `site`, since two sites may each
      have a Ben Okafor.

  Whoever is added gets `gives/1`. Whoever is taken off loses everything they hold under the permission.
  A save is all of it or nothing, and `undo/2` puts back exactly what it changed.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.People
  alias MishkaAutomation.People.CmsAccess
  alias MishkaAutomation.Settings.Roles
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.{Permission, User}
  alias MishkaCmsCore.Runtime.States.SiteState

  @keys %{
    "open" => {{:under, "admin:dashboard:automation"}, "admin:dashboard:automation:workflow"},
    "api" => {{:under, "admin:api:automation"}, "admin:api:automation:workflow"}
  }

  @typedoc "Who keeps it, each with why."
  @type locked :: %{
          id: String.t(),
          name: String.t(),
          site: String.t() | nil,
          why: :master | :owner | :you
        }

  @typedoc "What `of/3` answers."
  @type t :: %{
          which: String.t(),
          free: [%{id: String.t(), name: String.t(), site: String.t() | nil}],
          locked: [locked()],
          changes?: boolean(),
          why: String.t() | nil
        }

  @typedoc """
  What a save did, for `undo/2`: the permission ids by person, and whether there is an Undo (`undo?`): not
  when nothing changed, nor when the reader took what they may not give back. `lost` names who holds
  nothing of Automation any more.
  """
  @type done :: %{
          given: %{String.t() => [String.t()]},
          taken: %{String.t() => [String.t()]},
          undo?: boolean(),
          lost: [String.t()]
        }

  @doc "The permission `which` is about: it, or anything under it."
  @spec key(String.t()) :: String.t()
  def key(which) do
    {{:under, key}, _given} = Map.fetch!(@keys, which)
    key
  end

  @doc "The permission a person added to `which` gets."
  @spec gives(String.t()) :: String.t()
  def gives(which), do: @keys |> Map.fetch!(which) |> elem(1)

  @doc "Whether there is such a permission."
  @spec known?(term()) :: boolean()
  def known?(which), do: is_map_key(@keys, which)

  @doc """
  Who holds `which` on `site_id` (every site's people for nil) and what `reader` may change there. One
  read of the people with their permissions, by email.
  """
  @spec of(String.t(), String.t() | nil, map()) :: t()
  def of(which, site_id, reader) do
    people =
      User
      |> Ash.Query.select([:id, :email, :name, :site_id])
      |> Ash.Query.load(permissions: [:id, :name])
      |> Roles.of_permission(key(which))
      |> on_site(site_id)
      |> Ash.Query.sort(email: :asc, id: :asc)
      |> Ash.read!(authorize?: false, tenant: nil)

    {locked, free} =
      people
      |> Enum.map(
        &%{
          id: &1.id,
          name: People.shown(&1, reader),
          site: if(is_nil(site_id), do: site_name(&1)),
          why: kept(&1, which, reader)
        }
      )
      |> Enum.split_with(& &1.why)

    why = why_not(which, site_id, reader)

    %{
      which: which,
      free: Enum.map(free, &Map.delete(&1, :why)),
      locked: locked,
      changes?: is_nil(why),
      why: why
    }
  end

  @doc "The permissions `reader` may give and take on `site_id`; none with no site picked."
  @spec changes(String.t() | nil, map() | nil) :: [String.t()]
  def changes(site_id, reader),
    do: for(which <- Map.keys(@keys), is_nil(why_not(which, site_id, reader)), do: which)

  # From the sites the node keeps in memory, no query.
  defp site_name(%{site_id: nil}), do: nil

  defp site_name(%{site_id: site_id}) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _gone -> gettext("another site")
    end
  end

  defp on_site(query, nil), do: query

  defp on_site(query, site_id),
    do: Ash.Query.filter(query, site_id == ^site_id or is_nil(site_id))

  defp kept(%{site_id: nil}, _which, _reader), do: :master

  defp kept(%{id: id} = person, which, reader) do
    cond do
      owner?(person, which) -> :owner
      id == reader.id -> :you
      true -> nil
    end
  end

  defp owner?(person, which) do
    all = key(which) <> ":*"
    Enum.any?(person.permissions, &AccessPermissions.covers?(&1.name, all))
  end

  defp why_not(_which, nil, _reader),
    do: gettext("A person belongs to one site. Pick a site to change who has it there.")

  defp why_not(which, _site_id, reader) do
    case may(which, reader) do
      :ok -> nil
      {:error, why} -> why
    end
  end

  defp gives?(which, reader), do: AccessPermissions.beyond(reader, [gives(which)]) == []

  @doc """
  Gives `which` to the people `add` and takes it from the people `take` (ids), as `reader`, all of it or
  nothing. Someone who holds it already, or no longer, is passed over. `{:error, sentence}` with what
  stands against it.
  """
  @spec change(String.t(), [String.t()], [String.t()], map()) ::
          {:ok, done()} | {:error, String.t() | term()}
  def change(which, add, take, reader) do
    with :ok <- may(which, reader),
         {:ok, people} <- people(add ++ take, reader),
         :ok <- none_kept(take, people, which, reader),
         {:ok, id} <- given_id(which, add) do
      given = for person <- picked(people, add), rows(person, which) == [], do: {person, [id]}

      taken =
        for person <- picked(people, take),
            [_ | _] = ids <- [rows(person, which)],
            do: {person, ids}

      done = %{
        given: by_id(given),
        taken: by_id(taken),
        undo?: given ++ taken != [] and gives_back?(taken, reader),
        lost: for({person, ids} <- taken, lost?(person, ids), do: People.shown(person, reader))
      }

      with :ok <- written(given, taken, reader), do: {:ok, done}
    end
  end

  @doc "Puts back what a save did (`change/4`), as `reader`: all of it or nothing."
  @spec undo(done(), map()) :: :ok | {:error, term()}
  def undo(%{given: given, taken: taken}, reader) do
    with {:ok, people} <- people(Map.keys(given) ++ Map.keys(taken), reader) do
      written(again(people, taken), again(people, given), reader)
    end
  end

  defp again(people, ids), do: for(person <- people, back = ids[person.id], do: {person, back})

  defp may(which, reader) do
    with :ok <- CmsAccess.may_change(reader),
         true <- gives?(which, reader) do
      :ok
    else
      _not_theirs ->
        {:error,
         gettext(
           "A master gives and takes it, and so does whoever holds both it and the permission area of the CMS (admin:dashboard:permission) on this site."
         )}
    end
  end

  # A site's reader finds nobody of another site, and the core refuses them again.
  defp people([], _reader), do: {:ok, []}

  defp people(ids, reader) do
    ids = Enum.uniq(ids)

    found =
      User
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.load(permissions: [:id, :name])
      |> of_reader(reader)
      |> Ash.read!(authorize?: false, tenant: nil)

    case length(found) == length(ids) do
      true -> {:ok, found}
      false -> {:error, gettext("Somebody you picked is not on this site any more.")}
    end
  end

  defp of_reader(query, %{site_id: nil}), do: query
  defp of_reader(query, %{site_id: site_id}), do: Ash.Query.filter(query, site_id == ^site_id)

  defp none_kept(take, people, which, reader) do
    case people |> picked(take) |> Enum.find_value(&kept(&1, which, reader)) do
      nil -> :ok
      why -> {:error, kept_text(why)}
    end
  end

  @doc "Why somebody keeps the permission, in one sentence."
  @spec kept_text(:master | :owner | :you) :: String.t()
  def kept_text(:master), do: gettext("A master reaches every site and is not changed here.")
  def kept_text(:owner), do: gettext("Owners cannot lose this permission.")
  def kept_text(:you), do: gettext("You cannot change your own permissions.")

  defp picked(people, ids), do: Enum.filter(people, &(&1.id in ids))

  defp rows(person, which) do
    key = key(which)

    for %{id: id, name: name} <- person.permissions,
        under?(name, key),
        do: id
  end

  defp under?(name, key), do: name == key or String.starts_with?(name, key <> ":")

  defp gives_back?(taken, reader) do
    names =
      for {person, ids} <- taken, %{id: id, name: name} <- person.permissions, id in ids, do: name

    AccessPermissions.beyond(reader, Enum.uniq(names)) == []
  end

  defp lost?(person, taken) do
    Enum.all?(person.permissions, fn %{id: id, name: name} ->
      id in taken or not Enum.any?(Map.keys(@keys), &under?(name, key(&1)))
    end)
  end

  defp by_id(changes), do: Map.new(changes, fn {person, ids} -> {person.id, ids} end)

  defp given_id(_which, []), do: {:ok, nil}

  defp given_id(which, _add) do
    name = gives(which)

    case Permission |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false) do
      %{id: id} -> {:ok, id}
      nil -> {:error, gettext("The CMS has no such permission yet. Install Automation again.")}
    end
  end

  defp written(given, taken, reader) do
    User
    |> Ash.transact(fn ->
      with :ok <- each(given, &CmsAccess.give(&1, &2, reader)),
           do: each(taken, &CmsAccess.take(&1, &2, reader))
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp each(changes, write) do
    Enum.reduce_while(changes, :ok, fn {person, ids}, :ok ->
      case write.(person, ids) do
        :ok -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end
end
