# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi.Schema do
  @moduledoc """
  The input schema of one operation's tool (`MishkaAutomation.Hub.Servers.OpenApi.Description`),
  written as JSON Schema from the schemas of an OpenAPI description. Pure.

    * Only the keywords a tool's schema needs are kept, each with a value of its kind: an example,
      an extension or a wrong value is passed over. What OpenAPI 3.0 writes in its own way
      (`nullable`, `exclusiveMinimum: true`) is written as JSON Schema writes it.
    * A reference is not expanded. What it names is attached once under `$defs`, so a schema that
      names itself ends, and a model reads it as it reads an MCP server's.
    * At most #{10_000} parts are read for one tool, so a small text cannot be a long work; the
      schema is then held to `MishkaAutomation.Hub.Strict`'s `schema_object`.
  """

  import MishkaAutomation.Hub.Servers.OpenApi.Helpers

  alias MishkaAutomation.Hub.Strict

  @parts 10_000
  @by_name ~w(properties patternProperties dependentSchemas)
  @several ~w(allOf anyOf oneOf prefixItems)
  @one ~w(items additionalProperties not contains propertyNames if then else)
  @numbers ~w(minimum maximum exclusiveMinimum exclusiveMaximum multipleOf minLength maxLength
              minItems maxItems minProperties maxProperties)
  @texts ~w(title description format pattern contentEncoding contentMediaType)
  @types ~w(string number integer boolean object array null)

  @doc """
  One object of `inputs`, each a map with its `name`, `schema`, whether it is `needed?` and what
  is `said` of it; or `{:left, why}`, a key of `Description.reasons/0`, when a reference leads out
  of `document` or the schema is too big for a tool.
  """
  @spec object([map()], map()) :: {:ok, map()} | {:left, String.t()}
  def object(inputs, document) do
    state = %{document: document, names: %{}, taken: %{}, todo: [], parts: @parts, why: nil}
    {properties, state} = Enum.map_reduce(inputs, state, &property/2)
    {defs, state} = defs(state, %{})

    schema =
      %{
        "type" => "object",
        "properties" => Map.new(properties),
        "required" => for(%{needed?: true, name: name} <- inputs, do: clean(name)),
        "$defs" => defs
      }
      |> Map.reject(fn {key, held} -> key != "properties" and held in [[], %{}] end)

    cond do
      state.why -> {:left, state.why}
      not Strict.within?(schema, :schema_object) -> {:left, "too_big"}
      true -> {:ok, schema}
    end
  end

  defp property(input, state) do
    {schema, state} = schema(input.schema, state)
    {{clean(input.name), said(schema, input.said)}, state}
  end

  defp said(%{} = schema, said) do
    case text(said, 2000) do
      nil -> schema
      text -> Map.put(schema, "description", text)
    end
  end

  defp said(_any, _said), do: %{}

  defp defs(%{todo: []} = state, made), do: {made, state}

  defp defs(%{todo: [{ref, name} | rest]} = state, made) do
    {held, state} = ref |> at(state.document) |> schema(%{state | todo: rest})
    defs(state, Map.put(made, name, held))
  end

  defp schema(_node, %{why: why} = state) when is_binary(why), do: {%{}, state}
  defp schema(node, state) when is_boolean(node), do: {node, state}

  defp schema(%{} = node, state) do
    {held, state} =
      node
      |> modern()
      |> Enum.flat_map_reduce(state, &keyword/2)

    {Map.new(held), state}
  end

  defp schema(_node, state), do: {%{}, state}

  defp keyword({"$ref", ref}, state) when is_binary(ref), do: referred(ref, spent(state))

  defp keyword({key, %{} = held}, state) when key in @by_name do
    {named, state} =
      held
      |> Enum.filter(&is_binary(elem(&1, 0)))
      |> Enum.map_reduce(spent(state), fn {name, node}, state ->
        {schema, state} = schema(node, state)
        {{clean(name), schema}, state}
      end)

    {[{key, Map.new(named)}], state}
  end

  defp keyword({key, [_one | _more] = held}, state) when key in @several do
    {schemas, state} = Enum.map_reduce(held, spent(state), &schema/2)
    {[{key, schemas}], state}
  end

  defp keyword({key, held}, state) when key in @one and (is_map(held) or is_boolean(held)) do
    {schema, state} = schema(held, spent(state))
    {[{key, schema}], state}
  end

  defp keyword({key, held}, state) when key in @numbers and is_number(held),
    do: {[{key, held}], spent(state)}

  defp keyword({key, held}, state) when key in @texts and is_binary(held),
    do: {[{key, text(held, 2000) || ""}], spent(state)}

  defp keyword({"type", held}, state) do
    case Enum.filter(List.wrap(held), &(&1 in @types)) do
      [] -> {[], state}
      [type] -> {[{"type", type}], spent(state)}
      types -> {[{"type", types}], spent(state)}
    end
  end

  defp keyword({"required", held}, state) when is_list(held),
    do: {[{"required", for(name <- held, is_binary(name), do: clean(name))}], spent(state)}

  defp keyword({key, held}, state) when key in ["enum", "const", "default"] do
    {value, state} = value(held, state)
    {if(key == "enum" and not match?([_one | _more], value), do: [], else: [{key, value}]), state}
  end

  defp keyword({"uniqueItems", held}, state) when is_boolean(held),
    do: {[{"uniqueItems", held}], spent(state)}

  defp keyword(_other, state), do: {[], spent(state)}

  # What OpenAPI 3.0 writes in its own way, as JSON Schema writes it.
  defp modern(%{"nullable" => true, "type" => type} = node) when is_binary(type),
    do: node |> Map.delete("nullable") |> Map.put("type", [type, "null"]) |> modern()

  defp modern(%{"exclusiveMinimum" => true, "minimum" => least} = node),
    do: node |> Map.delete("minimum") |> Map.put("exclusiveMinimum", least) |> modern()

  defp modern(%{"exclusiveMaximum" => true, "maximum" => most} = node),
    do: node |> Map.delete("maximum") |> Map.put("exclusiveMaximum", most)

  defp modern(node), do: node

  # A value a schema gives as it stands: a default, a choice.
  defp value(_held, %{why: why} = state) when is_binary(why), do: {nil, state}

  defp value(%{} = held, state) do
    {pairs, state} =
      Enum.map_reduce(held, spent(state), fn {key, inner}, state ->
        {inner, state} = value(inner, state)
        {{key |> to_text() |> clean(), inner}, state}
      end)

    {Map.new(pairs), state}
  end

  defp value(held, state) when is_list(held), do: Enum.map_reduce(held, spent(state), &value/2)
  defp value(held, state) when is_binary(held), do: {clean(held), spent(state)}

  defp value(held, state) when is_number(held) or is_boolean(held) or is_nil(held),
    do: {held, spent(state)}

  defp value(held, state), do: {to_text(held), spent(state)}

  defp to_text(held) when is_binary(held), do: held
  defp to_text(held) when is_number(held) or is_atom(held), do: to_string(held)
  defp to_text(_other), do: "?"

  defp spent(%{parts: 0} = state), do: %{state | why: state.why || "too_big"}
  defp spent(%{parts: parts} = state), do: %{state | parts: parts - 1}

  defp referred(ref, %{names: names} = state) do
    case names do
      %{^ref => name} -> {[{"$ref", "#/$defs/" <> name}], state}
      _new -> ref |> at(state.document) |> first_referred(ref, state)
    end
  end

  defp first_referred(nil, _ref, state), do: {[], %{state | why: "reference"}}

  defp first_referred(_held, ref, state) do
    name = def_name(ref, state.taken)

    referred(ref, %{
      state
      | names: Map.put(state.names, ref, name),
        taken: Map.put(state.taken, name, true),
        todo: [{ref, name} | state.todo]
    })
  end

  defp def_name(ref, taken) do
    base =
      ref
      |> String.replace_prefix("#/components/schemas/", "")
      |> String.replace(~r/[^A-Za-z0-9._-]+/, "_")
      |> String.trim("_")
      |> String.slice(0, 100)

    [base]
    |> Stream.concat(Stream.map(Stream.iterate(2, &(&1 + 1)), &"#{base}_#{&1}"))
    |> Enum.find(&(not is_map_key(taken, &1)))
  end
end
