# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Schema do
  @moduledoc """
  A shape an admin makes in the admin, saved as data: a workflow's inputs, the form a person
  answers on a human step, the payload a trigger brings. Code cannot be compiled from what an
  admin types, so the shape stays data and guarded_struct checks it twice:

    * **Saving the shape:** `builder/1` checks the shape itself, with `MishkaAutomation.Schema.Field`
      for every field (names unique and safe, types from a fixed list, rules that fit the type,
      groups and lists at most `MishkaAutomation.Schema.Field.max_depth/0` deep).
    * **Checking a value:** `cast/2` walks the built shape. Each field's rules become a `derives`
      string (`derives/1`) that `GuardedStruct.Validate.run/2` checks; it returns an error for a
      bad string and never raises.

  Field names stay strings, in the shape and in the value: nothing an admin types becomes an atom,
  and nothing is evaluated (`docs/agents/guarded-struct.md`, "Admin-defined shapes").

  An error of `cast/2` has guarded_struct's shape, with `:field` the path of the field as a string
  (`"address.city"`, `"items.2.sku"`), so a form shows it on the field it belongs to.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias GuardedStruct.Validate
  alias MishkaAutomation.Schema.Field

  @typedoc "A checked value: string keys, values of the field types."
  @type value :: %{optional(String.t()) => term()}

  @typedoc "One error of `cast/2`."
  @type error :: %{field: String.t(), action: atom(), message: String.t()}

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :fields, list(),
      default: [],
      derives: "validate(list, max_len=100)",
      doc:
        "The top level of the shape, in the order the form shows them, each built with `MishkaAutomation.Schema.Field`."
  end

  # The fields are built here, not by `structs:`: guarded_struct hands a main validator the plain
  # fields only, and the names must be compared once the fields are built.
  @doc false
  def check(attrs) do
    with {:ok, fields} <- Field.build_list(Map.get(attrs, :fields) || []) do
      check_defaults(Map.put(attrs, :fields, fields))
    end
  end

  # A default must pass its own field's rules, so a shape never offers a value it would refuse.
  defp check_defaults(attrs) do
    attrs.fields
    |> Enum.reject(&is_nil(&1.default))
    |> Enum.find_value({:ok, attrs}, fn field ->
      case cast_field(field, field.default, field.name) do
        {:ok, _value} ->
          nil

        {:error, [%{message: message} | _]} ->
          {:error,
           [
             %{
               field: :fields,
               action: :main_validator,
               message:
                 gettext("The default of %{name}: %{message}", name: field.name, message: message)
             }
           ]}
      end
    end)
  end

  @doc """
  Checks `value` against a built shape. Keys of `value` may be strings or atoms (a form sends
  strings); the result has string keys, every field of the shape present (its default, or `nil`),
  and no key the shape does not have.
  """
  @spec cast(t(), map()) :: {:ok, value()} | {:error, [error()]}
  def cast(%__MODULE__{fields: fields}, value) when is_map(value),
    do: cast_fields(fields, value, nil)

  def cast(%__MODULE__{}, _value),
    do: {:error, [%{field: "", action: :map, message: gettext("The value must be a map.")}]}

  @doc """
  The `derives` string of one field's rules: its type, its length bounds and its format. The
  bounds of a number, which may be negative, and choices and the inner fields of groups and lists
  are checked by `cast/2` itself.
  """
  @spec derives(Field.t()) :: String.t()
  def derives(%Field{type: type} = field) do
    ops = type_ops(type) ++ bound_ops(field) ++ format_ops(field)
    "validate(" <> Enum.join(ops, ", ") <> ")"
  end

  defp type_ops(type) when type in ~w(string text), do: ["string"]
  defp type_ops("integer"), do: ["integer"]
  defp type_ops("float"), do: ["number"]
  defp type_ops("boolean"), do: ["boolean"]
  defp type_ops("date"), do: ["date"]
  defp type_ops("datetime"), do: ["datetime"]
  defp type_ops(type) when type in ~w(multi_select list), do: ["list"]
  defp type_ops("group"), do: ["map"]
  defp type_ops("select"), do: ["string"]

  defp bound_ops(%Field{type: type}) when type in ~w(integer float), do: []

  defp bound_ops(%Field{min: min, max: max}) do
    Enum.reject(
      [min && "min_len=#{format_number(min)}", max && "max_len=#{format_number(max)}"],
      &is_nil/1
    )
  end

  defp format_number(number), do: Integer.to_string(number)

  # `url` is checked in `cast/2`: guarded_struct's `url` op asks DNS, which a form check must not.
  defp format_ops(%Field{format: format}) when format in ~w(email slug hostname uuid hex_color),
    do: [if(format == "email", do: "email_r", else: format)]

  defp format_ops(_field), do: []

  defp cast_fields(fields, value, prefix) do
    Enum.reduce(fields, {%{}, []}, fn field, {acc, errors} ->
      path = join(prefix, field.name)

      case cast_field(field, fetch(value, field.name), path) do
        {:ok, cast} -> {Map.put(acc, field.name, cast), errors}
        {:error, more} -> {acc, errors ++ more}
      end
    end)
    |> case do
      {acc, []} -> {:ok, acc}
      {_acc, errors} -> {:error, errors}
    end
  end

  defp cast_field(field, raw, path) do
    case blank?(raw) do
      true when field.required and is_nil(field.default) ->
        fail(path, :required_fields, gettext("%{label} is required.", label: field.label))

      true ->
        {:ok, empty(field)}

      false ->
        with {:ok, value} <- coerce(field, raw, path),
             {:ok, value} <- run_derives(field, value, path) do
          check_content(field, value, path)
        end
    end
  end

  defp empty(%Field{default: nil, type: type}) when type in ~w(multi_select list), do: []
  defp empty(%Field{default: default}), do: default

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false

  # A form sends text; a value from an API or a trigger may already be typed. Both end as the type.
  defp coerce(%Field{type: type}, raw, path) when type in ~w(string text select),
    do: if(is_binary(raw), do: {:ok, String.trim(raw)}, else: not_type(path))

  defp coerce(%Field{type: "integer"}, raw, _path) when is_integer(raw), do: {:ok, raw}

  defp coerce(%Field{type: "integer"}, raw, path) when is_binary(raw) do
    case Integer.parse(String.trim(raw)) do
      {number, ""} -> {:ok, number}
      _ -> not_type(path)
    end
  end

  defp coerce(%Field{type: "float"}, raw, _path) when is_number(raw), do: {:ok, raw}

  defp coerce(%Field{type: "float"}, raw, path) when is_binary(raw) do
    case Float.parse(String.trim(raw)) do
      {number, ""} -> {:ok, number}
      _ -> not_type(path)
    end
  end

  defp coerce(%Field{type: "boolean"}, raw, _path) when is_boolean(raw), do: {:ok, raw}

  defp coerce(%Field{type: "boolean"}, raw, _path) when raw in ["true", "on", "1"],
    do: {:ok, true}

  defp coerce(%Field{type: "boolean"}, raw, _path) when raw in ["false", "off", "0"],
    do: {:ok, false}

  defp coerce(%Field{type: "date"}, raw, path) when is_binary(raw) do
    case Date.from_iso8601(String.trim(raw)) do
      {:ok, _date} -> {:ok, String.trim(raw)}
      _ -> not_type(path)
    end
  end

  defp coerce(%Field{type: "datetime"}, raw, path) when is_binary(raw) do
    case DateTime.from_iso8601(String.trim(raw)) do
      {:ok, datetime, _offset} -> {:ok, DateTime.to_iso8601(datetime)}
      _ -> not_type(path)
    end
  end

  defp coerce(%Field{type: "multi_select"}, raw, path) when is_list(raw) do
    if Enum.all?(raw, &is_binary/1), do: {:ok, Enum.uniq(raw)}, else: not_type(path)
  end

  defp coerce(%Field{type: "group"}, raw, _path) when is_map(raw), do: {:ok, raw}
  defp coerce(%Field{type: "list"}, raw, _path) when is_list(raw), do: {:ok, raw}

  # A form sends a list as a map keyed "0", "1"…, in the order of its keys.
  defp coerce(%Field{type: type}, raw, _path)
       when type in ~w(list multi_select) and is_map(raw) do
    {:ok,
     raw
     |> Enum.sort_by(fn {key, _} -> index_of(key) end)
     |> Enum.map(fn {_key, item} -> item end)}
  end

  defp coerce(_field, _raw, path), do: not_type(path)

  defp index_of(key) do
    case Integer.parse(to_string(key)) do
      {n, ""} -> n
      _ -> :infinity
    end
  end

  # Dates are kept as their ISO text, so the guard is a parse, done above; the derive ops for
  # them expect structs.
  defp run_derives(%Field{type: type}, value, _path) when type in ~w(date datetime),
    do: {:ok, value}

  defp run_derives(field, value, path) do
    case Validate.run(derives(field), value) do
      {:ok, value} -> {:ok, value}
      {:error, errors} -> {:error, Enum.map(errors, &at(&1, path))}
    end
  end

  defp check_content(%Field{type: "select", options: options}, value, path) do
    if Enum.any?(options, &(&1.value == value)),
      do: {:ok, value},
      else: fail(path, :enum, gettext("Pick one of the offered options."))
  end

  defp check_content(%Field{type: "multi_select", options: options}, values, path) do
    allowed = MapSet.new(options, & &1.value)

    if Enum.all?(values, &MapSet.member?(allowed, &1)),
      do: {:ok, values},
      else: fail(path, :enum, gettext("Pick only the offered options."))
  end

  defp check_content(%Field{format: "url"}, value, path) do
    case URI.new(value) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        {:ok, value}

      _ ->
        fail(path, :url, gettext("Enter a web address that starts with http:// or https://."))
    end
  end

  defp check_content(%Field{type: "group", fields: fields}, value, path),
    do: cast_fields(fields, value, path)

  defp check_content(%Field{type: "list", fields: fields}, items, path) do
    items
    |> Stream.with_index()
    |> Enum.reduce({[], []}, fn {item, index}, {acc, errors} ->
      item_path = join(path, Integer.to_string(index))

      result =
        if is_map(item), do: cast_fields(fields, item, item_path), else: not_type(item_path)

      case result do
        {:ok, cast} -> {[cast | acc], errors}
        {:error, more} -> {acc, errors ++ more}
      end
    end)
    |> case do
      {acc, []} -> {:ok, Enum.reverse(acc)}
      {_acc, errors} -> {:error, errors}
    end
  end

  defp check_content(%Field{type: type, min: min, max: max} = field, value, path)
       when type in ~w(integer float) do
    cond do
      is_number(min) and value < min ->
        fail(path, :min, gettext("%{label} is at least %{min}.", label: field.label, min: min))

      is_number(max) and value > max ->
        fail(path, :max, gettext("%{label} is at most %{max}.", label: field.label, max: max))

      true ->
        {:ok, value}
    end
  end

  defp check_content(_field, value, _path), do: {:ok, value}

  # A value's keys are strings from a form, or atoms from code that built the map itself. The
  # atom is looked up only when it already exists, so no lookup ever makes one.
  defp fetch(value, name) do
    case Map.fetch(value, name) do
      {:ok, found} ->
        found

      :error ->
        try do
          Map.get(value, String.to_existing_atom(name))
        rescue
          ArgumentError -> nil
        end
    end
  end

  defp at(error, path), do: %{error | field: path}

  defp join(nil, name), do: name
  defp join(prefix, name), do: prefix <> "." <> name

  defp not_type(path),
    do: fail(path, :type, gettext("This value is not of the field's type."))

  defp fail(path, action, message),
    do: {:error, [%{field: path, action: action, message: message}]}
end
