# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubRows do
  @moduledoc """
  Rows for any set of resources, made from what the resources declare and from no list by hand, so
  a test of the hub's nested answers covers a new resource the day it is added.

  `rows!/3` writes for each resource with a table one row on each of two sites, then a second one
  on each whose references point to the other site's rows, as damaged data would: a read that
  follows a relationship without looking at the site answers those, and nothing else would show it.
  Every sensitive attribute of a text or a binary holds `marker/0`, and so does what a version
  keeps of one, so an answer that holds the marker anywhere leaks. A version is always on its
  record's own site, as only the record's changes write it. References are written as they are: the foreign keys are off for the
  test's own transaction (`session_replication_role`).
  """

  alias Ash.Resource.Info

  @marker "hub-secret"
  @texts [:text, :string, :citext, :ci_string]
  @whole [:integer, :bigint]
  @numbers [:float, :decimal | @whole]
  # A row that has one of two references, never both, is made with the other.
  @without %{
    MishkaAutomation.BotRule => [:team_id],
    MishkaAutomation.ChannelRoom => [:team_id]
  }

  @doc "What every sensitive attribute of a row starts with."
  @spec marker() :: String.t()
  def marker, do: @marker

  @doc """
  Writes the rows of `resources` on `site` and `other` (ids): `%{ids: %{site => MapSet}, failed:
  [{resource, reason}]}`, the primary keys (as text) of the rows that name a site, by that site, and the
  resources whose row the database refused.
  """
  @spec rows!([module()], String.t(), String.t()) :: %{ids: map(), failed: list()}
  def rows!(resources, site, other) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    repo.query!("SET LOCAL session_replication_role = replica")

    tables = Enum.filter(resources, &(Ash.DataLayer.data_layer(&1) == AshPostgres.DataLayer))

    keys =
      for at <- [site, other], resource <- tables, into: %{}, do: {{at, resource}, key(resource)}

    made =
      for resource <- tables,
          {at, linked, own} <- [
            {site, site, keys[{site, resource}]},
            {other, other, keys[{other, resource}]},
            {site, other, key(resource)},
            {other, site, key(resource)}
          ],
          at == linked or is_nil(Info.relationship(resource, :version_source)),
          do: {resource, at, own, seeded(resource, at, own, &keys[{linked, &1}])}

    %{
      ids:
        for(
          {resource, at, own, :ok} <- made,
          Info.attribute(resource, :site_id),
          id <- Map.values(own),
          reduce: %{}
        ) do
          ids -> Map.update(ids, at, MapSet.new([to_string(id)]), &MapSet.put(&1, to_string(id)))
        end,
      failed:
        for(
          {resource, _at, own, {:error, reason}} <- made,
          own in Map.values(keys),
          do: {resource, reason}
        )
    }
  end

  defp key(resource),
    do:
      for(
        name <- Info.primary_key(resource),
        attribute = Info.attribute(resource, name),
        into: %{},
        do: {name, value(attribute.type, apart(resource, attribute))}
      )

  # A whole number of a key or an identity tells rows apart: its least is another one for each row.
  defp apart(resource, %{name: name, constraints: constraints} = attribute) do
    unique? =
      attribute.primary_key? or Enum.any?(Info.identities(resource), &(name in &1.keys))

    case unique? and Ash.Type.storage_type(attribute.type, constraints) in @whole do
      true ->
        least = constraints[:min] || 1
        most = constraints[:max] || least + 999_999
        nth = rem(System.unique_integer([:positive]), most - least + 1)
        Keyword.put(constraints, :min, least + nth)

      false ->
        constraints
    end
  end

  defp seeded(resource, site, key, linked) do
    references =
      for %{type: :belongs_to} = reference <- Info.relationships(resource),
          %{} = their <- [linked.(reference.destination)],
          id = their[reference.destination_attribute],
          into: %{},
          do: {reference.source_attribute, id}

    references = Map.drop(references, Map.get(@without, resource, []))

    # A row that joins two others has their references as its key.
    key = Map.merge(key, Map.take(references, Map.keys(key)))
    references = Map.put(references, "versioned", versioned(resource))

    attributes =
      for attribute <- Info.attributes(resource),
          not is_map_key(key, attribute.name),
          made = %{attribute | constraints: apart(resource, attribute)},
          into: %{},
          do: {attribute.name, attribute(made, references, site)}

    # A row of a table with its own rule about its values may refuse the made ones: said by name.
    try do
      Ash.Seed.seed!(resource, Map.merge(attributes, key), tenant: site)
      :ok
    rescue
      error -> {:error, Exception.message(error)}
    end
  end

  # The sensitive attributes of the record a version of AshPaperTrail is of.
  defp versioned(resource) do
    case Info.relationship(resource, :version_source) do
      %{destination: source} ->
        for %{sensitive?: true, name: name} <- Info.attributes(source), do: Atom.to_string(name)

      nil ->
        []
    end
  end

  defp attribute(%{name: :site_id}, _references, site), do: site

  defp attribute(%{name: name}, references, _site) when is_map_key(references, name),
    do: references[name]

  # What a version keeps of its record: every sensitive value of it.
  defp attribute(%{name: name}, %{"versioned" => [_one | _more] = secret}, _site)
       when name in [:changes, :version_action_inputs],
       do: Map.new(secret, &{&1, @marker <> unique()})

  defp attribute(%{sensitive?: true} = attribute, _references, _site) do
    case Ash.Type.storage_type(attribute.type, attribute.constraints) do
      kind when kind in [:binary | @texts] -> @marker <> unique()
      _other when attribute.allow_nil? -> :__skip__
      _other -> value(attribute.type, attribute.constraints)
    end
  end

  defp attribute(%{default: default}, _references, _site) when not is_nil(default), do: :__skip__
  defp attribute(%{allow_nil?: true}, _references, _site), do: :__skip__
  defp attribute(attribute, _references, _site), do: value(attribute.type, attribute.constraints)

  # One value a type takes: a short one where the type names a simple kind, else the first its own
  # generator gives. A number is always the same one: a random one now and then met a rule of its table,
  # such as an index for vectors of 3072 dimensions.
  defp value({:array, _type}, _constraints), do: []
  defp value(Ash.Type.UUID, _constraints), do: Ash.UUID.generate()
  defp value(Ash.Type.UUIDv7, _constraints), do: Ash.UUIDv7.generate()
  defp value(Ash.Type.Vector, _constraints), do: [1.0, 0.0, 0.0]
  defp value(Ash.Type.Term, _constraints), do: %{}
  defp value(Ash.Type.Map, _constraints), do: %{}
  defp value(Ash.Type.Boolean, _constraints), do: false
  defp value(Ash.Type.Date, _constraints), do: Date.utc_today()

  defp value(type, constraints) do
    storage = Ash.Type.storage_type(type, constraints)

    cond do
      storage in [:utc_datetime, :utc_datetime_usec] ->
        DateTime.utc_now()

      # Bytes that are no text, as a packed value holds.
      storage == :binary ->
        <<0xBD, unique()::binary>>

      function_exported?(type, :values, 0) ->
        hd(type.values())

      is_list(constraints[:one_of]) ->
        hd(constraints[:one_of])

      Ash.Type.NewType.new_type?(type) ->
        value(Ash.Type.NewType.subtype_of(type), Ash.Type.NewType.constraints(type, constraints))

      true ->
        Enum.find(likely(storage, constraints), &taken?(type, &1, constraints)) ||
          generated(type, constraints)
    end
  end

  defp likely(storage, constraints) when storage in @texts, do: texts(constraints)

  defp likely(storage, constraints) when storage in @numbers,
    do: [constraints[:min], 1, constraints[:max]]

  defp likely(_storage, _constraints), do: []

  # Short texts of the shapes the CMS's own patterns take: a name, a prefixed id, an address.
  defp texts(constraints) do
    name = String.pad_trailing("row#{unique()}", constraints[:min_length] || 1, "x")
    [name, "rcpt_" <> name, name <> "@example.com", "row", "ab"]
  end

  defp taken?(type, text, constraints) do
    with {:ok, cast} <- Ash.Type.cast_input(type, text, constraints),
         {:ok, held} <- Ash.Type.apply_constraints(type, cast, constraints) do
      not is_nil(held)
    else
      _refused -> false
    end
  end

  defp generated(type, constraints), do: type |> Ash.Type.generator(constraints) |> Enum.at(0)

  defp unique,
    do: [:positive] |> System.unique_integer() |> Integer.to_string(36) |> String.downcase()
end
