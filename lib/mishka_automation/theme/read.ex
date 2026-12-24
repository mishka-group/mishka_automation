# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Read do
  @moduledoc """
  The rows of a site's theme, read as the person who asks (`MishkaAutomation.Theme`, #215): every
  row of a part for an export (`rows/3`), or the ones a bundle's items are about for a comparison
  (`rows/4`), and what they stand on (`ground/3`).

  A part whose resource the person may not read is `:forbidden`, never an empty list.

  ## Queries

  One for each part, one for each part a link points to whose rows were not read (two when a shared
  row answers it), one for the site's files the rows name, and one for the site. None for a row.
  """

  require Ash.Query

  alias MishkaAutomation.Theme.{Carry, Part}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Helpers
  alias MishkaCmsCore.Runtime.{Media, Site}

  @doc "The parts a caller names by key, every installed one for none; `{:error, unknown}` else."
  @spec parts([String.t()] | nil) :: {:ok, [map()]} | {:error, [String.t()]}
  def parts(none) when none in [nil, []], do: {:ok, Part.all()}

  def parts(keys) do
    all = Part.all()

    case keys -- Enum.map(all, & &1.key) do
      [] -> {:ok, Enum.filter(all, &(&1.key in keys))}
      unknown -> {:error, unknown}
    end
  end

  @doc "`actor` as the site's own person: a master acts on the site they named."
  @spec person(map(), String.t()) :: map()
  def person(actor, site_id) do
    case AdminSite.master?(actor) do
      true -> AdminSite.acting(actor, site_id)
      false -> actor
    end
  end

  @doc """
  The rows of `part` on the site `site_id` that `actor` may read, by name; `:about` narrows them to
  the ones a list of items is about, `:names` to the ones of these names, `:ids` to the ones of these ids, and `:lock` holds them until
  the transaction ends.
  """
  @spec rows(map(), String.t(), map(), keyword()) :: {:ok, [struct()]} | :forbidden
  def rows(part, site_id, actor, opts \\ []) do
    opts_of = [actor: person(actor, site_id), tenant: site_id]

    with true <- Ash.can?({part.resource, :read}, opts_of[:actor], tenant: site_id),
         {:ok, rows} <-
           part.resource
           |> Ash.Query.for_read(:read, %{}, opts_of)
           |> about(part, opts[:about])
           |> named(part, opts[:names])
           |> of_ids(opts[:ids])
           |> only(part, opts[:only_names])
           |> Ash.Query.sort(part.identity)
           |> locked(opts[:lock])
           |> Ash.read(page: false) do
      {:ok, Enum.filter(rows, &(opts[:only_names] || Part.travels?(part.module, &1)))}
    else
      false -> :forbidden
      {:error, %Ash.Error.Forbidden{}} -> :forbidden
      {:error, error} -> raise error
    end
  end

  defp about(query, _part, nil), do: query
  defp about(query, %{single: true}, _items), do: query

  defp about(query, part, items) do
    [first | _rest] = part.identity

    # Whatever holds one of their names, or one of the values no two rows may share.
    any =
      for field <- [first | part.unique],
          values = items |> Enum.map(& &1["fields"][Atom.to_string(field)]) |> Enum.uniq(),
          do: [{field, [in: Enum.reject(values, &is_nil/1)]}]

    Ash.Query.filter_input(query, or: any)
  end

  defp named(query, _part, none) when none in [nil, []], do: query

  defp named(query, part, names),
    do: Ash.Query.filter_input(query, [{hd(part.identity), [in: names]}])

  defp only(query, part, true), do: Ash.Query.select(query, [:id | part.identity])
  defp only(query, _part, _none), do: query

  defp of_ids(query, nil), do: query
  defp of_ids(query, ids), do: Ash.Query.filter(query, id in ^ids)

  defp locked(query, true), do: Ash.Query.lock(query, :for_update)
  defp locked(query, _none), do: query

  @doc "The site `site_id`: its id, name, host and address."
  @spec site(String.t()) :: {:ok, map()} | :error
  def site(site_id) do
    case Ash.get(Site, site_id, action: :get_any, authorize?: false) do
      {:ok, %{id: id, name: name, host: host}} ->
        {:ok, %{id: id, name: name, host: host, url: Helpers.site_url(host, "")}}

      _gone ->
        :error
    end
  end

  @doc """
  What the rows `read` (`[{part, rows}]`) of `site` stand on (`t:Carry.ground/0`): the names of the
  rows and files they link to, and every id that must not leave with them.
  """
  @spec ground(map(), [{map(), [struct()]}], map()) :: Carry.ground()
  def ground(site, read, actor) do
    names = names(read, site.id, actor)
    files = site.id |> files(read) |> Map.new(&{&1.relative_path, &1})
    ids = for {_part, rows} <- read, row <- rows, do: row.id
    linked = Enum.flat_map(names, fn {_part, named} -> Map.keys(named) end)

    Map.merge(site, %{
      names: names,
      files: Map.new(files, fn {path, file} -> {path, file.name} end),
      paths: %{},
      ids: MapSet.new([site.id | ids] ++ linked ++ Enum.map(Map.values(files), & &1.id))
    })
  end

  defp files(site_id, read) do
    addresses =
      for({part, rows} <- read, row <- rows, field <- part.fields, do: Map.fetch!(row, field))
      |> Carry.plain()
      |> Carry.addresses(site_id)

    media(site_id, addresses, &Ash.Query.filter(&1, relative_path in ^addresses))
  end

  @doc "The addresses of the site's files named `names`, by name."
  @spec paths(String.t(), [String.t()]) :: %{String.t() => String.t()}
  def paths(site_id, names) do
    site_id
    |> media(names, &Ash.Query.filter(&1, name in ^names))
    |> Map.new(&{&1.name, &1.relative_path})
  end

  defp media(_site_id, [], _narrow), do: []

  defp media(site_id, _wanted, narrow) do
    Media
    |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
    |> narrow.()
    |> Ash.Query.select([:id, :name, :relative_path])
    |> Ash.read!(page: false)
  end

  # The names of the rows the links of `read` point to, by part and id: a row read already names
  # itself, the others are read, the site's own first, then the ones every site shares.
  defp names(read, site_id, actor) do
    own =
      Map.new(read, fn {part, rows} ->
        {part.key, Map.new(rows, &{&1.id, Carry.row_name(part, &1)})}
      end)

    parts = Map.new(Part.all(), &{&1.key, &1})

    wanted =
      for {part, rows} <- read,
          link <- part.links,
          row <- rows,
          id = Map.fetch!(row, link.field),
          not is_nil(id) and is_nil(get_in(own, [link.part, id])),
          uniq: true,
          do: {link.part, id}

    wanted
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.reduce(own, fn {key, ids}, names ->
      found = parts |> Map.get(key) |> linked(ids, site_id, actor)
      Map.update(names, key, found, &Map.merge(&1, found))
    end)
  end

  defp linked(nil, _ids, _site_id, _actor), do: %{}

  defp linked(part, ids, site_id, actor) do
    own = by_id(part, ids, actor: person(actor, site_id), tenant: site_id)

    case Enum.reject(ids, &Map.has_key?(own, &1)) do
      [] -> own
      left -> Map.merge(own, shared(part, left, &Ash.Query.filter(&1, id in ^left)))
    end
  end

  defp by_id(part, ids, opts) do
    part.resource
    |> Ash.Query.for_read(:read, %{}, opts)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read(page: false)
    |> case do
      {:ok, rows} -> Map.new(rows, &{&1.id, Carry.row_name(part, &1)})
      {:error, _refused} -> %{}
    end
  end

  # The rows of a resource every site shares (`site_id` nil), such as the core's layouts.
  defp shared(part, _wanted, narrow) do
    case Ash.Resource.Info.multitenancy_global?(part.resource) do
      true ->
        part.resource
        |> Ash.Query.for_read(:read, %{}, authorize?: false)
        |> Ash.Query.filter(is_nil(site_id))
        |> narrow.()
        |> Ash.read!(page: false)
        |> Map.new(&{&1.id, Carry.row_name(part, &1)})

      _own_only ->
        %{}
    end
  end

  @doc """
  The ids of the rows of the part `key` the site's rows may link to by `names`: its own, else a
  shared one.
  """
  @spec ids(String.t(), [String.t()], String.t(), map()) :: %{String.t() => String.t()}
  def ids(_key, [], _site_id, _actor), do: %{}

  def ids(key, names, site_id, actor) do
    case Enum.find(Part.all(), &(&1.key == key)) do
      nil ->
        %{}

      part ->
        own = part |> rows(site_id, actor, names: names, only_names: true) |> named_ids(part)
        part |> shared_ids(names -- Map.keys(own), names) |> Map.merge(own)
    end
  end

  defp shared_ids(_part, [], _names), do: %{}

  defp shared_ids(%{identity: [first | _rest]} = part, _left, names) do
    part
    |> shared(names, &Ash.Query.filter_input(&1, [{first, [in: names]}]))
    |> Map.new(fn {id, name} -> {name, id} end)
  end

  defp named_ids({:ok, rows}, part), do: Map.new(rows, &{Carry.row_name(part, &1), &1.id})
  defp named_ids(:forbidden, _part), do: %{}
end
