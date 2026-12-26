# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.QueryFields do
  @moduledoc """
  What a read's `filter`, `sort` and aggregate `result_type` may name: what the answer may hold,
  and nothing more. A read that never answers a sensitive field would still tell it to whoever
  filters by it, sorts by it or asks for its smallest value, so `hidden/3` finds the first name
  that is not the caller's to ask about, at any depth and through any relationship:

    * a sensitive attribute, calculation or aggregate (`MishkaAutomation.Hub.Limits.secrets/1`),
      of the read's own resource, of a related one (`%{"owner" => %{"email" => ...}}`,
      `"owner.email"`) or of an embedded value;
    * a relationship only a master reads (`master_`) for anyone else, one whose read skips the
      tenant with nothing that holds it to the site (`MishkaAutomation.Hub.Parity.skips_tenant?/2`),
      and one to a resource with no policies.

  An aggregate may not name a field whose words are another's for each reader, those of a decision
  card (`MishkaAutomation.Resources.Preparations.Veiled`): the database would answer the smallest of
  them before the read says whose they are.

  Everything else is Ash's to judge: an unknown field, an operator, the policies of a related
  read and the field policies of what a filter names. `offered/1` leaves the same fields out of
  what a tool's schema lists. Read from the compiled resources: no query.

  `sorted/1` reads the simple forms of a sort (`["-inserted_at"]`) as the full one, and
  `conditions?/1` says whether a filter has a shape Ash AI can read, so a wrong one is refused in
  words and never crashes the read.
  """

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Limits, Parity}
  alias MishkaAutomation.Resources.Preparations.Veiled

  @groups ~w(and or not)
  @kinds [:filterable_fields, :sortable_fields, :aggregatable_fields]

  @doc """
  The first option of `args` (a read's arguments) that names what the caller may not ask about on
  `resource`, with that name as the call wrote it, or nil. `mode` is `:twin` for a master's read
  with no tenant, `:tenant` for any other.

      QueryFields.hidden(User, %{"sort" => [%{"field" => "token"}]}, :tenant)
      #=> {"sort", "token"}
  """
  @spec hidden(module(), map(), :twin | :tenant) :: {String.t(), String.t()} | nil
  def hidden(resource, args, mode) do
    [
      {"filter", fn -> filtered(args["filter"], resource, mode) end},
      {"sort", fn -> sort_names(args["sort"], resource, mode) end},
      {"result_type", fn -> aggregated(args["result_type"], resource, mode) end}
    ]
    |> Enum.find_value(fn {option, find} ->
      case find.() do
        nil -> nil
        name -> {option, name}
      end
    end)
  end

  @doc """
  The sort of a read in Ash AI's form, or `:error` when it is no sort: a list of names or of
  `%{"field" => name, "direction" => "asc" | "desc"}`, one of them alone, or names joined by
  commas. A name with `-` before it is the last first. A list may be longer than a read takes.

      QueryFields.sorted(["-inserted_at", "title"])
      #=> {:ok, [%{"field" => "inserted_at", "direction" => "desc"}, %{"field" => "title", "direction" => "asc"}]}
  """
  @spec sorted(term()) :: {:ok, [map()]} | :error
  def sorted(sort) when is_binary(sort),
    do: sort |> String.split(",", trim: true) |> sorted()

  def sorted(%{} = sort), do: sorted([sort])

  def sorted(sorts) when is_list(sorts) do
    read = Enum.map(sorts, &one_sort/1)

    case :error in read do
      true -> :error
      false -> {:ok, read}
    end
  end

  def sorted(_sort), do: :error

  defp one_sort(name) when is_binary(name) do
    case String.trim(name) do
      "-" <> name -> directed(name, "desc")
      "+" <> name -> directed(name, "asc")
      name -> directed(name, "asc")
    end
  end

  defp one_sort(%{"field" => name} = sort) when is_binary(name) do
    case Map.get(sort, "direction") do
      nil -> directed(name, "asc")
      direction when is_binary(direction) -> directed(name, String.downcase(direction))
      _no_direction -> :error
    end
  end

  defp one_sort(_no_sort), do: :error

  defp directed(name, direction) when name != "" and direction in ["asc", "desc"],
    do: %{"field" => name, "direction" => direction}

  defp directed(_name, _direction), do: :error

  @doc """
  Whether `filter` has the shape of one: a condition (`%{"field" =>, "operator" =>, "value" =>}`),
  a list of them, a group of them under `and`, `or` or `not`, or Ash's own form, whose keys are the
  fields. The fields, operators and values themselves are Ash's to judge.
  """
  @spec conditions?(term()) :: boolean()
  def conditions?(conditions) when is_list(conditions), do: Enum.all?(conditions, &conditions?/1)

  def conditions?(%{"field" => name, "operator" => operator} = condition),
    do: is_binary(name) and is_binary(operator) and is_map_key(condition, "value")

  def conditions?(%{"field" => name} = condition) when is_binary(name),
    do: Map.keys(condition) not in [["field"], ["field", "value"]]

  def conditions?(%{} = filter) do
    Enum.all?(filter, fn
      {group, nested} when group in @groups -> conditions?(nested)
      {_field, _condition} -> true
    end)
  end

  def conditions?(_filter), do: false

  @doc """
  `tool`, an `AshAi.Tool`, listing only the fields a read may be asked about, for its input
  schema; as it is when its resource has no sensitive public field and none said to each reader.
  """
  @spec offered(struct()) :: struct()
  def offered(%{resource: resource, action: %{type: :read}} = tool) do
    case by_reader(resource) != [] or Enum.any?(Info.public_fields(resource), &sensitive?/1) do
      true -> Enum.reduce(@kinds, tool, &Map.put(&2, &1, open(resource, &1)))
      false -> tool
    end
  end

  def offered(tool), do: tool

  defp open(resource, kind) do
    for field <- AshAi.Tool.query_fields(resource, kind),
        not sensitive?(field),
        not (kind == :aggregatable_fields and field.name in by_reader(resource)),
        do: field.name
  end

  # The fields of `resource` that say to each reader what they may open.
  defp by_reader(MishkaAutomation.Wait), do: Veiled.words()
  defp by_reader(_resource), do: []

  defp sensitive?(field), do: Map.get(field, :sensitive?, false) == true

  # A condition (`%{"field" =>, "operator" =>, "value" =>}`), a group of them, a list, or Ash's own
  # form, whose keys are fields and relationships.
  defp filtered(conditions, resource, mode) when is_list(conditions),
    do: Enum.find_value(conditions, &filtered(&1, resource, mode))

  defp filtered(%{"field" => name, "operator" => _operator}, resource, mode)
       when is_binary(name),
       do: named(name, resource, mode)

  defp filtered(%{} = filter, resource, mode),
    do: Enum.find_value(filter, &condition(&1, resource, mode))

  defp filtered(_value, _resource, _mode), do: nil

  defp condition({group, nested}, resource, mode) when group in @groups,
    do: filtered(nested, resource, mode)

  defp condition({name, nested}, resource, mode) when is_binary(name) do
    case step(name, resource, mode) do
      :hidden -> name
      {:into, inner} -> filtered(nested, inner, mode)
      :field -> named(name, resource, mode)
    end
  end

  defp condition(_other, _resource, _mode), do: nil

  # Ash AI joins the sorts with a comma, so a name that holds one is several.
  defp sort_names(sorts, resource, mode) when is_list(sorts) do
    sorts
    |> Enum.flat_map(fn
      %{"field" => name} when is_binary(name) -> String.split(name, ",", trim: true)
      _other -> []
    end)
    |> Enum.find_value(
      &(&1
        |> String.trim_leading("+")
        |> String.trim_leading("-")
        |> named(resource, mode))
    )
  end

  defp sort_names(_sorts, _resource, _mode), do: nil

  defp aggregated(%{"field" => name}, resource, mode) when is_binary(name) do
    case name in Enum.map(by_reader(resource), &Atom.to_string/1) do
      true -> name
      false -> named(name, resource, mode)
    end
  end

  defp aggregated(_type, _resource, _mode), do: nil

  # A name, or a path of them joined by a dot: hidden when any step of it is.
  defp named(name, resource, mode) do
    name
    |> String.split(".", trim: true)
    |> Enum.reduce_while(resource, fn part, resource ->
      case step(String.trim_leading(part, "+") |> String.trim_leading("-"), resource, mode) do
        :hidden -> {:halt, :hidden}
        {:into, inner} -> {:cont, inner}
        :field -> {:cont, nil}
      end
    end)
    |> case do
      :hidden -> name
      _open -> nil
    end
  end

  defp step(_name, nil, _mode), do: :field

  defp step(name, resource, mode) do
    {_left_out, holders} = Limits.secrets(resource)

    cond do
      name in Limits.sensitive_fields(resource) ->
        :hidden

      not is_map_key(holders, name) ->
        :field

      open_relationship?(Info.relationship(resource, name), resource, mode) ->
        {:into, holders[name]}

      true ->
        :hidden
    end
  end

  # An embedded value is no relationship: its fields are walked as they are.
  defp open_relationship?(nil, _resource, _mode), do: true

  defp open_relationship?(%{name: name, destination: destination}, resource, mode) do
    Ash.Policy.Authorizer in Info.authorizers(destination) and
      (mode == :twin or
         not (String.starts_with?(Atom.to_string(name), "master_") or
                Parity.skips_tenant?(resource, [name])))
  end
end
