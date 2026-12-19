# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Limits do
  @moduledoc """
  What an action checks of its input, added to the input schema `describe_tool` answers (#201),
  so an agent sends a value the action takes the first time:

    * Ash: each input's type, whether it may be nil and its constraints (`maxLength`, `enum`…)
      come from Ash AI's schema (`AshAi.Tools.parameter_schema/2`); the action's and the
      resource's `one_of` and `string_length` validations add an `enum` and a length;
    * guarded_struct: a resource with `GuardedStruct.AshResource` declares each field's
      `derives` (`GuardedStruct.AshResource.Info.field/2`): an `enum` becomes `enum` (a list,
      or the text form `String[a::b]`, `Atom[...]` or `Integer[...]`, read as guarded_struct
      reads it), a
      `max_len` or `min_len` a `maxLength`/`minLength` (a text), `maximum`/`minimum` (a number)
      or `maxItems`/`minItems` (a list), and `not_empty` a length of at least one;
    * a sensitive input (`sensitive?: true`, a password, a token) is left out of the schema, so
      no description names it.

  A bound already in the schema is kept when it is stricter. Read from the compiled resource:
  no query.

      Limits.put(schema, MishkaCmsCore.Runtime.Redirect, :create)
      #=> status gets "enum": [301, 302, 307, 308], from_path "minLength": 1
  """

  alias Ash.Resource.Validation
  alias GuardedStruct.AshResource.Info, as: Guarded
  alias GuardedStruct.Derive.ValidationDerive

  @doc """
  `schema` (an input schema whose action inputs are under `"input"`) with what the action
  `action` of `resource` checks, and without its sensitive inputs (see the moduledoc).
  """
  @spec put(map(), module(), atom() | nil) :: map()
  def put(
        %{"properties" => %{"input" => %{"properties" => %{} = inputs}}} = schema,
        resource,
        action
      )
      when is_atom(resource) and not is_nil(action) do
    case Ash.Resource.Info.action(resource, action) do
      nil ->
        schema

      found ->
        secret = sensitive(resource, found)
        checks = validations(resource, found)
        declared = declared(resource)

        limited =
          for {name, property} <- Map.drop(inputs, secret), into: %{} do
            {name,
             property
             |> guarded(resource, declared[name])
             |> validated(Map.get(checks, name, []))}
          end

        schema
        |> put_in(["properties", "input", "properties"], limited)
        |> update_in(
          ["properties", "input"],
          &Map.update(&1, "required", [], fn r -> r -- secret end)
        )
    end
  end

  def put(schema, _resource, _action), do: schema

  @doc """
  The names of `resource`'s attributes that are sensitive (`sensitive?: true`), as text: a
  call's answer never holds them (`MishkaAutomation.Hub.Call`) and a read's `fields` never
  names them (`MishkaAutomation.Hub.Tool.field_names/1`).
  """
  @spec secret_fields(module()) :: [String.t()]
  def secret_fields(resource) do
    for %{sensitive?: true, name: name} <- Ash.Resource.Info.attributes(resource),
        do: to_string(name)
  end

  @doc """
  What `MishkaAutomation.Hub.Call.unsecret/2` leaves out of a record of `resource`: the names of
  its sensitive attributes, calculations and aggregates, as text, and the fields that hold other
  records, by name, with the resource of those records: every relationship, and every attribute
  of an embedded resource. `{[], %{}}` for anything that is not a resource. No query.

      Limits.secrets(MishkaCmsCore.Accounts.User)
      #=> {["hashed_password", ...], %{"site" => MishkaCmsCore.Runtime.Site, ...}}
  """
  @spec secrets(module()) :: {[String.t()], %{String.t() => module()}}
  def secrets(resource) when is_atom(resource) and not is_nil(resource) do
    case Ash.Resource.Info.resource?(resource) do
      true -> {sensitive_fields(resource), holders(resource)}
      false -> {[], %{}}
    end
  end

  def secrets(_none), do: {[], %{}}

  defp sensitive_fields(resource),
    do:
      for(
        %{sensitive?: true, name: name} <-
          Ash.Resource.Info.attributes(resource) ++
            Ash.Resource.Info.calculations(resource) ++ Ash.Resource.Info.aggregates(resource),
        do: to_string(name)
      )

  defp holders(resource) do
    related =
      for %{name: name, destination: destination} <- Ash.Resource.Info.relationships(resource),
          do: {to_string(name), destination}

    embedded =
      for %{name: name, type: type} <- Ash.Resource.Info.attributes(resource),
          inner = embedded(type),
          not is_nil(inner),
          do: {to_string(name), inner}

    Map.new(related ++ embedded)
  end

  defp embedded({:array, type}), do: embedded(type)

  defp embedded(type) when is_atom(type) do
    case Ash.Resource.Info.resource?(type) and Ash.Resource.Info.embedded?(type) do
      true -> type
      false -> nil
    end
  end

  defp embedded(_type), do: nil

  @doc "The names of `action`'s inputs of `resource` that are sensitive, as text."
  @spec sensitive(module(), map()) :: [String.t()]
  def sensitive(resource, action) do
    arguments = for %{sensitive?: true, name: name} <- action.arguments, do: to_string(name)

    accepted =
      for name <- Map.get(action, :accept, []) || [],
          %{sensitive?: true} <- [Ash.Resource.Info.attribute(resource, name)],
          do: to_string(name)

    arguments ++ accepted
  end

  # The `one_of` and `string_length` validations on the action, its own and the resource's.
  defp validations(resource, action) do
    own = for %Validation{} = validation <- Map.get(action, :changes, []), do: validation

    (own ++ Ash.Resource.Info.validations(resource, action.type))
    |> Enum.flat_map(fn %Validation{validation: {module, opts}} -> check(module, opts) end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp check(Validation.OneOf, opts),
    do: [{to_string(opts[:attribute]), {:enum, List.wrap(opts[:values])}}]

  defp check(Validation.StringLength, opts) do
    for {key, bound} <- [min: :min_len, max: :max_len, exact: :exact], is_integer(opts[key]) do
      {to_string(opts[:attribute]), {bound, opts[key]}}
    end
  end

  defp check(_module, _opts), do: []

  defp validated(property, checks), do: Enum.reduce(checks, property, &bounded(&2, &1))

  # The fields a resource declares with guarded_struct, by their name as text.
  defp declared(resource) do
    case GuardedStruct.AshResource in Spark.extensions(resource) do
      true -> Map.new(Guarded.fields(resource), &{to_string(&1), &1})
      false -> %{}
    end
  end

  defp guarded(property, _resource, nil), do: property

  defp guarded(property, resource, field) do
    case Guarded.field(resource, field) do
      %{__derive_ops__: %{validate: ops}} when is_list(ops) ->
        ops |> Enum.flat_map(&ops/1) |> Enum.reduce(property, &bounded(&2, &1))

      _none ->
        property
    end
  end

  defp ops(%{optional: inner}) when is_list(inner), do: Enum.flat_map(inner, &ops/1)
  defp ops({_op, _value} = op), do: [op]
  defp ops(:not_empty), do: [{:min_len, 1}]
  defp ops(_op), do: []

  defp bounded(property, {:enum, values}) when is_list(values) and values != [],
    do: Map.put_new(property, "enum", Enum.map(values, &said/1))

  defp bounded(property, {:enum, "Integer" <> listed}),
    do:
      bounded(
        property,
        {:enum,
         for(
           text <- Enum.map(ValidationDerive.convert_enum(listed), &Integer.parse/1),
           match?({_n, ""}, text),
           do: elem(text, 0)
         )}
      )

  defp bounded(property, {:enum, kind_listed}) when is_binary(kind_listed) do
    case String.split(kind_listed, "[", parts: 2) do
      [kind, listed] when kind in ["String", "Atom"] ->
        bounded(property, {:enum, ValidationDerive.convert_enum("[" <> listed)})

      _other ->
        property
    end
  end

  defp bounded(property, {:exact, length}),
    do: property |> bounded({:min_len, length}) |> bounded({:max_len, length})

  defp bounded(property, {bound, value})
       when bound in [:min_len, :max_len] and is_integer(value) do
    case {property["type"], bound} do
      {"string", :max_len} -> stricter(property, "maxLength", value, &min/2)
      {"string", :min_len} -> stricter(property, "minLength", value, &max/2)
      {"integer", :max_len} -> stricter(property, "maximum", value, &min/2)
      {"integer", :min_len} -> stricter(property, "minimum", value, &max/2)
      {"array", :max_len} -> stricter(property, "maxItems", value, &min/2)
      {"array", :min_len} -> stricter(property, "minItems", value, &max/2)
      _other -> property
    end
  end

  defp bounded(property, _op), do: property

  defp stricter(property, key, value, pick),
    do: Map.update(property, key, value, &pick.(&1, value))

  defp said(value) when is_atom(value) and not is_boolean(value) and not is_nil(value),
    do: Atom.to_string(value)

  defp said(value), do: value
end
