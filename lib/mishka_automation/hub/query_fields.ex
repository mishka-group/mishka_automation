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

  Everything else is Ash's to judge: an unknown field, an operator, the policies of a related
  read and the field policies of what a filter names. `offered/1` leaves the same fields out of
  what a tool's schema lists. Read from the compiled resources: no query.
  """

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Limits, Parity}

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
      {"sort", fn -> sorted(args["sort"], resource, mode) end},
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
  `tool`, an `AshAi.Tool`, listing only the fields a read may be asked about, for its input
  schema; as it is when its resource has no sensitive public field.
  """
  @spec offered(struct()) :: struct()
  def offered(%{resource: resource, action: %{type: :read}} = tool) do
    case Enum.any?(Info.public_fields(resource), &sensitive?/1) do
      true -> Enum.reduce(@kinds, tool, &Map.put(&2, &1, open(resource, &1)))
      false -> tool
    end
  end

  def offered(tool), do: tool

  defp open(resource, kind) do
    for field <- AshAi.Tool.query_fields(resource, kind),
        not sensitive?(field),
        do: field.name
  end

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
  defp sorted(sorts, resource, mode) when is_list(sorts) do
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

  defp sorted(_sorts, _resource, _mode), do: nil

  defp aggregated(%{"field" => name}, resource, mode) when is_binary(name),
    do: named(name, resource, mode)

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
