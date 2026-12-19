# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Include do
  @moduledoc """
  The related records a call asked for with `include` (#225), loaded into its answer after the
  action ran, as JSON:API's `include` answers them: each record of the answer gets each named
  relationship, a list for a relationship to many and one record (or nothing) for one to one.

  The paths are those `MishkaAutomation.Hub.Tool.include_paths/1` offers the caller, already
  checked by `MishkaAutomation.Hub.Tool.arranged/2`. They are loaded with one `Ash.load/3` of the
  answer's records, as the call's actor, tenant and context, with the related reads' own
  policies and field policies: one query a path, whatever the number of records. The records'
  own values are reused (`reuse_values?: true`), so the answer's records are not read again for
  the attributes that join them. Each related
  query selects the destination's public attributes that are not sensitive and its primary key,
  and a relationship to many holds at most `related` records each
  (`MishkaAutomation.Hub.Tool.include_limits/0`). A field its policies forbid is left out, and
  `MishkaAutomation.Hub.Call.unsecret/2` still walks the whole answer after this.

  An answer with no records (a count, a generic action's value) and a call with no paths are
  answered as they came, with no query.
  """

  alias Ash.Resource.Info
  alias AshAi.Serializer
  alias MishkaAutomation.Hub.{Limits, Tool}

  @typedoc "What `AshAi.Tools.execute/4` answered, its JSON already decoded."
  @type answered() :: {:ok, term(), term()} | {:error, String.t()}

  @doc """
  `answered` with the records of `paths` (lists of relationship names) of `resource` put into
  each record, read with `opts` (`actor`, `tenant`, `context`), or `{:error, text}` when the
  load fails. `opts[:fields]` names, by related resource, the fields its records answer
  (`MishkaAutomation.Hub.Tool.related_fields/2`): only those and the primary key, a calculation
  or an aggregate among them loaded; a resource it does not name answers every public attribute
  that is not sensitive. See the moduledoc.
  """
  @spec into(answered(), module(), [[atom()]], map()) :: answered()
  def into({:ok, answer, raw}, resource, [_ | _] = paths, opts) do
    tree = tree(paths)
    fields = opts[:fields] || %{}

    case records(raw) do
      [] ->
        {:ok, answer, raw}

      records ->
        records
        |> Ash.load(loads(resource, tree, fields),
          actor: opts[:actor],
          tenant: opts[:tenant],
          context: opts[:context] || %{},
          authorize?: true,
          reuse_values?: true
        )
        |> merged(answer, raw, resource, {tree, fields})
    end
  end

  def into(answered, _resource, _paths, _opts), do: answered

  defp merged({:ok, loaded}, answer, raw, resource, {tree, fields}) do
    held = Enum.map(List.wrap(loaded), &related(&1, resource, tree, fields))
    {:ok, put_related(answer, held), raw}
  end

  defp merged({:error, error}, _answer, _raw, _resource, _tree),
    do: {:error, AshAi.Tool.Errors.format(error)}

  # The paths as a tree of names: `[[:a], [:b, :c]]` is `%{a: %{}, b: %{c: %{}}}`.
  defp tree(paths),
    do:
      Enum.reduce(paths, %{}, fn path, tree ->
        update_in(tree, Enum.map(path, &Access.key(&1, %{})), & &1)
      end)

  defp records(%{results: results}) when is_list(results), do: results
  defp records(records) when is_list(records), do: Enum.filter(records, &is_struct/1)
  defp records(%{__struct__: _resource, __meta__: _meta} = record), do: [record]
  defp records(_value), do: []

  defp loads(resource, tree, fields) do
    for {name, children} <- tree do
      relationship = Info.relationship(resource, name)
      {name, query(relationship, children, fields)}
    end
  end

  defp query(%{destination: destination, cardinality: cardinality}, children, fields) do
    destination
    |> Ash.Query.select(selected(destination, fields))
    |> limited(cardinality)
    |> Ash.Query.load(loaded(destination, fields) ++ loads(destination, children, fields))
  end

  defp limited(query, :many), do: Ash.Query.limit(query, Tool.include_limits()[:related])
  defp limited(query, :one), do: query

  # The attributes a related query selects: those `fields` names for its type, else every
  # public one that is not sensitive; the primary key always.
  defp selected(resource, fields) do
    {secret, _nested} = Limits.secrets(resource)

    public =
      for %{name: name} <- Info.public_attributes(resource),
          Atom.to_string(name) not in secret,
          do: name

    case fields do
      %{^resource => named} -> Info.primary_key(resource) ++ Enum.filter(public, &(&1 in named))
      _all -> Info.primary_key(resource) ++ public
    end
  end

  # The calculations and aggregates `fields` names for the related type: loaded on its query.
  defp loaded(resource, fields) do
    case fields do
      %{^resource => named} -> Enum.reject(named, &(is_atom(&1) and Info.attribute(resource, &1)))
      _none -> []
    end
  end

  # One record's related records as data, by relationship name, through Ash AI's serializer so
  # they read as the record itself does.
  defp related(record, resource, tree, fields) do
    for {name, children} <- tree,
        %{destination: destination, cardinality: cardinality} =
          Info.relationship(resource, name),
        value = Map.get(record, name),
        not match?(%Ash.NotLoaded{}, value) and not match?(%Ash.ForbiddenField{}, value),
        into: %{} do
      type = if cardinality == :many, do: {:array, destination}, else: destination

      {Atom.to_string(name),
       value
       |> Serializer.serialize_value(type, [], nil,
         load: loaded(destination, fields) ++ names(destination, children, fields),
         select: selected(destination, fields)
       )
       |> Jason.encode!()
       |> JSON.decode!()}
    end
  end

  # The loads Ash AI's serializer answers under each related record: its calculations named in
  # `fields`, and its own related records.
  defp names(resource, tree, fields) do
    for {name, children} <- tree do
      destination = Info.relationship(resource, name).destination
      {name, loaded(destination, fields) ++ names(destination, children, fields)}
    end
  end

  defp put_related(%{"results" => results} = page, held) when is_list(results),
    do: %{page | "results" => put_related(results, held)}

  defp put_related(records, held) when is_list(records),
    do: Enum.zip_with(records, held, &Map.merge/2)

  defp put_related(%{} = record, [held]), do: Map.merge(record, held)
  defp put_related(answer, _held), do: answer
end
