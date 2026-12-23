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
  the attributes that join them, unless the call's `fields` left one out: one query more then, on
  the call's site. Each related
  query selects the destination's public attributes that are not sensitive and its primary key,
  and a relationship to many holds at most `related` records each
  (`MishkaAutomation.Hub.Tool.include_limits/0`); `into/4` names the paths whose list goes on past
  them, so the answer says so. A field its policies forbid is left out, and
  `MishkaAutomation.Hub.Call.unsecret/2` still walks the whole answer after this.

  A related record of another site never comes back, whatever its relationship reads: every
  related query of a resource with a site is held to the call's (`opts[:site_id]`), or to the
  records of no site, also for a master, whose read runs with no tenant.

  A calculation whose value Ash AI cannot write as JSON is loaded here the same way, on the
  answer's own records and on related ones (a record inside it holds its public
  fields that are not sensitive).

  An answer with no records (a count, a generic action's value) and a call with no paths are
  answered as they came, with no query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias AshAi.Serializer
  alias MishkaAutomation.Hub.{Limits, Tool}

  @typedoc "What `AshAi.Tools.execute/4` answered, its JSON already decoded."
  @type answered() :: {:ok, term(), term()} | {:error, String.t()}

  @doc """
  `{answered, first_only}`: `answered` with the records of `paths` (lists of relationship names)
  of `resource` put into each record, read with `opts` (`actor`, `tenant`, `context`, `site_id`),
  or `{:error, text}` when the load fails, and the paths (`"comments.replies"`) that hold only the
  first of a longer list. `opts[:fields]` names, by related resource, the fields its records answer
  (`MishkaAutomation.Hub.Tool.related_fields/2`): only those and the primary key, a calculation
  or an aggregate among them loaded; a resource it does not name answers every public attribute
  that is not sensitive. `opts[:own]` names calculations of `resource` itself to put into each
  record beside them (`MishkaAutomation.Hub.Tool.afterwards/3`), loaded as
  `opts[:on]` (an `actor`, a `tenant` and a `context` of their own) when given. See the moduledoc.
  """
  @spec into(answered(), module(), [[atom()]], map()) :: {answered(), [String.t()]}
  def into({:ok, answer, raw}, resource, paths, opts) do
    tree = tree(paths)
    own = opts[:own] || []
    how = %{fields: opts[:fields] || %{}, site_id: opts[:site_id], tenant: opts[:tenant]}

    related = loads(resource, tree, how)

    case records(raw) do
      records when records == [] or (own == [] and related == []) ->
        {{:ok, answer, raw}, []}

      records ->
        on = opts[:on] || opts

        with {:ok, records} <- load(records, own ++ unread(records, resource, tree), on),
             {:ok, records} <- load(records, related, opts) do
          {records, first_only} = first_ones(records, tree, [])

          held =
            Enum.map(records, &Map.merge(own(&1, own), related(&1, resource, tree, how.fields)))

          {{:ok, put_related(answer, held), raw}, Enum.uniq(first_only)}
        else
          {:error, error} -> {{:error, AshAi.Tool.Errors.format(error)}, []}
        end
    end
  end

  def into(answered, _resource, _paths, _opts), do: {answered, []}

  # The attributes that join the related records and that the call's `fields` left out: read on the
  # record's own site, since a master's twin runs with no tenant.
  defp unread([record | _records], resource, tree) do
    for {name, _children} <- tree,
        %{source_attribute: attribute} = Info.relationship(resource, name),
        match?(%{^attribute => %Ash.NotLoaded{}}, record),
        uniq: true,
        do: attribute
  end

  defp load(records, [], _opts), do: {:ok, records}

  # A calculation is its extension's own code, and Ash raises what it raises: the call fails with
  # its sentence, as Ash AI answers one of the read itself.
  defp load(records, loads, opts) do
    Ash.load(records, loads,
      actor: opts[:actor],
      tenant: opts[:tenant],
      context: opts[:context] || %{},
      authorize?: true,
      reuse_values?: true
    )
  rescue
    error -> {:error, Ash.Error.to_error_class(error)}
  end

  defp own(record, own) do
    for load <- own,
        name = name(load),
        value = Map.get(record, name),
        not match?(%Ash.NotLoaded{}, value) and not match?(%Ash.ForbiddenField{}, value),
        into: %{},
        do: {Atom.to_string(name), data(value)}
  end

  defp name({name, _arguments}), do: name
  defp name(name), do: name

  defp data(value), do: value |> json() |> Jason.encode!() |> JSON.decode!()

  # Each list of related records cut to the first ones an answer holds, at every step, with the
  # paths whose list was longer: the queries ask for one record more to tell.
  defp first_ones(records, tree, path) do
    most = Tool.include_limits()[:related]

    Enum.map_reduce(records, [], fn record, longer ->
      Enum.reduce(tree, {record, longer}, fn {name, children}, {record, longer} ->
        {value, more} = first_of(Map.get(record, name), children, path ++ [name], most)
        {Map.put(record, name, value), more ++ longer}
      end)
    end)
  end

  defp first_of(values, children, path, most) when is_list(values) do
    {shown, rest} = Enum.split(values, most)
    {shown, longer} = first_ones(shown, children, path)
    {shown, if(rest == [], do: longer, else: [Enum.join(path, ".") | longer])}
  end

  defp first_of(%{results: results, more?: more?}, children, path, _most)
       when is_list(results) do
    {shown, longer} = first_ones(results, children, path)
    {shown, if(more?, do: [Enum.join(path, ".") | longer], else: longer)}
  end

  defp first_of(%{__meta__: _meta} = value, children, path, _most) do
    {[value], longer} = first_ones([value], children, path)
    {value, longer}
  end

  defp first_of(value, _children, _path, _most), do: {value, []}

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

  defp loads(resource, tree, how) do
    for {name, children} <- tree do
      relationship = Info.relationship(resource, name)
      {name, query(relationship, children, how)}
    end
  end

  defp query(%{destination: destination} = relationship, children, how) do
    destination
    |> Ash.Query.select(selected(destination, how.fields))
    |> limited(relationship)
    |> on_site(site_attribute(destination), how.site_id)
    |> with_tenant(relationship, children, how)
    |> Ash.Query.load(loaded(destination, how.fields) ++ loads(destination, children, how))
  end

  # One more than an answer holds, so it can say that the list goes on. A read that answers only
  # pages (`required? true`) is asked for its first page, which says the same itself.
  defp limited(query, %{cardinality: :one}), do: query

  defp limited(query, relationship) do
    related = Tool.include_limits()[:related]

    case read_action(relationship) do
      %{pagination: %{required?: true}} -> Ash.Query.page(query, limit: related)
      _whole -> Ash.Query.limit(query, related + 1)
    end
  end

  defp read_action(%{destination: destination, read_action: nil}),
    do: Info.primary_action(destination, :read)

  defp read_action(%{destination: destination, read_action: name}),
    do: Info.action(destination, name)

  # The site a row is on, a tenant or a plain reference.
  defp site_attribute(resource) do
    case {Info.multitenancy_attribute(resource), Info.attribute(resource, :site_id)} do
      {nil, %{name: name}} -> name
      {attribute, _site_id} -> attribute
    end
  end

  # A master's read runs with no tenant, which a related resource kept to one site refuses: it is
  # read on the call's site, and so is all under it. A `master_` relationship under it refuses a
  # tenant in turn, so a query that goes on to one runs without, its counts too, held to the site
  # by `on_site/3`.
  defp with_tenant(
         query,
         %{destination: destination} = relationship,
         children,
         %{tenant: nil} = how
       ) do
    refused? =
      not is_nil(Info.multitenancy_strategy(destination)) and
        not Info.multitenancy_global?(destination) and
        match?(%{multitenancy: :enforce}, read_action(relationship))

    cond do
      not refused? ->
        query

      Enum.any?(children, &masters?/1) ->
        Ash.Query.set_context(query, %{shared: %{multitenancy: :allow_global}})

      true ->
        Ash.Query.set_tenant(query, how.site_id)
    end
  end

  defp with_tenant(query, _relationship, _children, _how), do: query

  defp masters?({name, _children}), do: name |> Atom.to_string() |> String.starts_with?("master_")

  defp on_site(query, attribute, site_id) when is_nil(attribute) or is_nil(site_id), do: query

  defp on_site(query, attribute, site_id),
    do: Ash.Query.do_filter(query, or: [[{attribute, site_id}], [{attribute, [is_nil: true]}]])

  # The attributes a related query selects: those `fields` names for its type, else every
  # public one that is not sensitive; the primary key always.
  defp selected(resource, fields) do
    secret = Limits.sensitive_fields(resource)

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
       |> data()}
    end
  end

  # A calculation may answer a struct, which no JSON holds: a record as its public fields that are
  # not sensitive, as a related record has, and any other as its fields. Nor does JSON hold bytes
  # that are no text (a packed snapshot), so they are named by their size.
  defp json(%resource{__meta__: _meta} = record),
    do: record |> Map.take(selected(resource, %{})) |> json()

  defp json(%_struct{} = value) do
    case Jason.Encoder.impl_for(value) do
      Jason.Encoder.Any -> value |> Map.from_struct() |> json()
      _encoded -> value
    end
  end

  defp json(%{} = map), do: Map.new(map, fn {key, value} -> {key, json(value)} end)
  defp json(values) when is_list(values), do: Enum.map(values, &json/1)

  defp json(value) when is_binary(value) do
    case String.valid?(value) do
      true ->
        value

      false ->
        plain("default", gettext_noop("binary data, {$bytes} bytes"),
          bytes: Integer.to_string(byte_size(value))
        )
    end
  end

  defp json(value), do: value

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
