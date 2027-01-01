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

  ## How a value is read

    * A form sends text, and an API or a trigger may send typed values; both end as the field's
      type. A form sends a list as a map keyed `"0"`, `"1"`…, read in the order of its keys.
    * A number (`float`) typed whole stays whole (`"20"` is `20`), and one typed with a point or
      an exponent is a decimal (`"20.5"`, `"20.0"`), so a body sent on carries what was typed.
    * A key is read as given, or as an atom only when that atom already exists, so no lookup ever
      makes one.
    * Dates and times are kept as ISO text; their check is the parse, since the `date` and
      `datetime` ops expect structs.
    * `url` is checked here, not by guarded_struct's `url` op, which asks DNS.
    * Fields are built by the main validator, not by `structs:`, because guarded_struct hands a
      main validator only the plain fields and the names are compared once built. A default must
      pass its own field, so a shape never offers a value it would refuse.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias GuardedStruct.Validate
  alias MishkaAutomation.Schema.Field

  @typedoc "A checked value: string keys, values of the field types."
  @type value :: %{optional(String.t()) => term()}

  @typedoc "A row of a form that asks for a run's input (`input_rows/2`)."
  @type input_row :: %{
          required(:name) => String.t(),
          required(:placeholder) => String.t(),
          optional(:kind) => :lines | :file,
          optional(:label) => String.t(),
          optional(:optional?) => true,
          optional(:json?) => true
        }

  @typedoc "One error of `cast/2`."
  @type error :: %{field: String.t(), action: atom(), message: String.t()}

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :fields, list(),
      default: [],
      derives: "validate(list, max_len=100)",
      doc:
        "The top level of the shape, in the order the form shows them, each built with `MishkaAutomation.Schema.Field`."
  end

  @doc false
  def check(attrs) do
    with {:ok, fields} <- Field.build_list(Map.get(attrs, :fields) || []) do
      attrs
      |> Map.put(:fields, fields)
      |> check_defaults()
    end
  end

  defp check_defaults(attrs) do
    attrs.fields
    |> Enum.reject(&is_nil(&1.default))
    |> Enum.find_value({:ok, attrs}, &default_error/1)
  end

  defp default_error(field) do
    field
    |> cast_field(field.default, field.name)
    |> default_error(field)
  end

  defp default_error({:ok, _value}, _field), do: nil

  defp default_error({:error, [%{message: message} | _]}, field) do
    text =
      plain("default", gettext_noop("The default of {$name}: {$message}"),
        name: field.name,
        message: message
      )

    {:error, [%{field: :fields, action: :main_validator, message: text}]}
  end

  @doc """
  The rows a "Run now" or sandbox form asks for a stored input shape (`%{"fields" => [...]}`, as a
  draft or a version keeps it): each field's name and the placeholder of its box. A field with a
  `default` shows it (text as it is, anything else as JSON), the value an empty box runs with. A
  list or a group without one is typed as JSON, so its placeholder shows the shape, such as
  `[{"address": "…"}]`; `cast/2` reads that text back. Any other field shows its `help`. A long
  text, a list and a group have `kind: :lines`, a box of more than one line, and a field of the format `file` has
  `kind: :file`, picked from the media library. `label` is what the shape calls the field, and a field
  that need not be given has `optional?: true`. With no shape, one row named `input`, which no step
  reads, so it need not be given.
  """
  @spec input_rows(map() | nil) :: [input_row()]
  def input_rows(%{"fields" => [_ | _] = fields}),
    do:
      for(
        field <- fields,
        do:
          %{name: field["name"], placeholder: placeholder(field)}
          |> Map.merge(kind(field))
          |> Map.merge(called(field))
          |> Map.merge(optional(field))
      )

  def input_rows(_shape), do: [%{name: "input", placeholder: "value", optional?: true}]

  @doc """
  `input_rows/1`, but a workflow with no input shape asks for `read`, the names its steps read
  under `input` (`MishkaAutomation.Workflow.Definition.input_names/1`), before falling back to one
  row named `input`. A name of `groups` (`input_groups/1` of the same module) is typed as JSON in a
  box of more lines, its placeholder the names the steps read in it, or a list for one with none
  (`read_groups/2`).
  """
  @spec input_rows(map() | nil, [String.t()], %{String.t() => [String.t()]}) :: [input_row()]
  def input_rows(shape, read, groups \\ %{})
  def input_rows(%{"fields" => [_ | _]} = shape, _read, _groups), do: input_rows(shape)

  def input_rows(_shape, [_ | _] = read, groups) do
    for name <- read do
      case groups do
        %{^name => inner} -> %{name: name, placeholder: named(inner), kind: :lines}
        _one_value -> %{name: name, placeholder: "value"}
      end
    end
  end

  def input_rows(shape, [], _groups), do: input_rows(shape)

  @doc """
  `input` as a person typed it for a workflow with no input shape: a text under a name of `groups`
  (`MishkaAutomation.Workflow.Definition.input_groups/1`) is read as JSON, since the steps read
  values inside it. Anything else stays as it is; a text that is no group or list is refused.
  """
  @spec read_groups(map(), %{String.t() => [String.t()]}) :: {:ok, map()} | {:error, [error()]}
  def read_groups(input, groups) do
    Enum.reduce(input, {input, []}, fn {name, value}, {read, errors} ->
      with true <- is_binary(value) and is_map_key(groups, name),
           {:ok, decoded} when is_map(decoded) or is_list(decoded) <- JSON.decode(value) do
        {Map.put(read, name, decoded), errors}
      else
        false -> {read, errors}
        _no_group -> {read, [no_group(name, groups[name]) | errors]}
      end
    end)
    |> collected()
  end

  defp no_group(name, inner),
    do: %{
      field: name,
      action: :json,
      message:
        plain("default", gettext_noop("Write it as JSON, such as {$example}."),
          example: named(inner)
        )
    }

  defp named([]), do: ~s(["…"])
  defp named(inner), do: inner |> Map.new(&{&1, "…"}) |> JSON.encode!()

  defp placeholder(%{"default" => default}) when is_binary(default) and default != "",
    do: default

  defp placeholder(%{"default" => default}) when not is_nil(default) and default != "",
    do: JSON.encode!(default)

  defp placeholder(%{"type" => "list", "fields" => [_ | _] = inner}),
    do: "[" <> example(inner) <> "]"

  defp placeholder(%{"type" => type}) when type in ~w(list multi_select), do: ~s(["…"])
  defp placeholder(%{"type" => "group", "fields" => [_ | _] = inner}), do: example(inner)
  defp placeholder(%{"help" => help}) when is_binary(help) and help != "", do: help
  defp placeholder(_field), do: "value"

  defp called(%{"name" => name, "label" => label})
       when is_binary(label) and label not in ["", name],
       do: %{label: label}

  defp called(_field), do: %{}

  defp optional(%{"required" => true, "default" => default}) when default in [nil, ""], do: %{}
  defp optional(%{"required" => true} = field) when not is_map_key(field, "default"), do: %{}
  defp optional(_field), do: %{optional?: true}

  defp kind(%{"type" => type}) when type in ~w(text list group), do: %{kind: :lines}
  defp kind(%{"format" => "file"}), do: %{kind: :file}
  defp kind(_field), do: %{}

  defp example(fields), do: fields |> Map.new(&{&1["name"], "…"}) |> JSON.encode!()

  @doc """
  `input` with `file_id`, the file a person picked on a form, under the shape's first field of the
  format `file`; the input as it is with no file, or a shape that takes none.
  """
  @spec with_file(t() | nil, map(), String.t() | nil) :: map()
  def with_file(%{fields: fields}, input, file_id) when is_binary(file_id) do
    case Enum.find(fields, &(&1.format == "file")) do
      %{name: name} -> Map.put(input, name, file_id)
      nil -> input
    end
  end

  def with_file(_shape, input, _file_id), do: input

  @doc """
  Checks `value` against a built shape. Keys of `value` may be strings or atoms (a form sends
  strings); the result has string keys, every field of the shape present (its default, or `nil`),
  and no key the shape does not have.
  """
  @spec cast(t(), map()) :: {:ok, value()} | {:error, [error()]}
  def cast(%{fields: fields}, value) when is_map(value),
    do: cast_fields(fields, value, nil)

  def cast(%{fields: _fields}, _value),
    do: {:error, [%{field: "", action: :map, message: gettext("The value must be a map.")}]}

  @doc """
  The `derives` string of one field's rules: its type, its length bounds and its format. The
  bounds of a number, which may be negative, and choices and the inner fields of groups and lists
  are checked by `cast/2` itself.
  """
  @spec derives(Field.t()) :: String.t()
  def derives(%{type: type} = field) do
    ops = type_ops(type) ++ bound_ops(field) ++ format_ops(field)
    "validate(" <> Enum.join(ops, ", ") <> ")"
  end

  defp type_ops(type) when type in ~w(string text select), do: ["string"]
  defp type_ops("integer"), do: ["integer"]
  defp type_ops("float"), do: ["number"]
  defp type_ops("boolean"), do: ["boolean"]
  defp type_ops("date"), do: ["date"]
  defp type_ops("datetime"), do: ["datetime"]
  defp type_ops(type) when type in ~w(multi_select list), do: ["list"]
  defp type_ops("group"), do: ["map"]

  defp bound_ops(%{type: type}) when type in ~w(integer float), do: []
  defp bound_ops(%{min: min, max: max}), do: bound_op("min_len", min) ++ bound_op("max_len", max)

  defp bound_op(_op, nil), do: []
  defp bound_op(op, number), do: ["#{op}=#{number}"]

  defp format_ops(%{format: "email"}), do: ["email_r"]

  defp format_ops(%{format: format}) when format in ~w(slug hostname uuid hex_color),
    do: [format]

  defp format_ops(%{format: "file"}), do: ["uuid"]
  defp format_ops(_field), do: []

  defp cast_fields(fields, value, prefix) do
    fields
    |> Enum.reduce({%{}, []}, &cast_into(&1, &2, value, prefix))
    |> collected()
  end

  defp cast_into(field, {acc, errors}, value, prefix) do
    path = join(prefix, field.name)

    case cast_field(field, fetch(value, field.name), path) do
      {:ok, cast} -> {Map.put(acc, field.name, cast), errors}
      {:error, more} -> {acc, errors ++ more}
    end
  end

  defp collected({acc, []}), do: {:ok, acc}
  defp collected({_acc, errors}), do: {:error, errors}

  defp cast_field(field, raw, path), do: cast_field(field, raw, path, blank?(raw))

  defp cast_field(%{required: true, default: nil, label: label}, _raw, path, true),
    do:
      fail(
        path,
        :required_fields,
        plain("default", gettext_noop("{$label} is required."), label: label)
      )

  defp cast_field(field, _raw, _path, true), do: {:ok, empty(field)}

  defp cast_field(field, raw, path, false) do
    with {:ok, value} <- coerce(field, raw, path),
         {:ok, value} <- run_derives(field, value, path) do
      check_content(field, value, path)
    end
  end

  defp empty(%{default: nil, type: type}) when type in ~w(multi_select list), do: []
  defp empty(%{default: default}), do: default

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false

  defp coerce(%{type: type}, raw, _path) when type in ~w(string text select) and is_binary(raw) do
    trimmed = String.trim(raw)
    {:ok, trimmed}
  end

  defp coerce(%{type: "integer"}, raw, _path) when is_integer(raw), do: {:ok, raw}

  defp coerce(%{type: "integer"} = field, raw, path) when is_binary(raw),
    do: parsed(Integer.parse(String.trim(raw)), field, path)

  defp coerce(%{type: "float"}, raw, _path) when is_number(raw), do: {:ok, raw}

  defp coerce(%{type: "float"} = field, raw, path) when is_binary(raw) do
    text = String.trim(raw)

    case Integer.parse(text) do
      {whole, ""} -> {:ok, whole}
      _decimal -> parsed(Float.parse(text), field, path)
    end
  end

  defp coerce(%{type: "boolean"}, raw, _path) when is_boolean(raw), do: {:ok, raw}
  defp coerce(%{type: "boolean"}, raw, _path) when raw in ["true", "on", "1"], do: {:ok, true}
  defp coerce(%{type: "boolean"}, raw, _path) when raw in ["false", "off", "0"], do: {:ok, false}

  defp coerce(%{type: "date"} = field, raw, path) when is_binary(raw),
    do: date(String.trim(raw), field, path)

  defp coerce(%{type: "datetime"} = field, raw, path) when is_binary(raw),
    do: datetime(String.trim(raw), field, path)

  defp coerce(%{type: "multi_select"} = field, raw, path) when is_list(raw),
    do: texts(raw, Enum.all?(raw, &is_binary/1), field, path)

  defp coerce(%{type: "group"}, raw, _path) when is_map(raw), do: {:ok, raw}
  defp coerce(%{type: "list"}, raw, _path) when is_list(raw), do: {:ok, raw}

  defp coerce(%{type: type}, raw, _path) when type in ~w(list multi_select) and is_map(raw) do
    items =
      raw
      |> Enum.sort_by(fn {key, _item} -> index_of(key) end)
      |> Enum.map(fn {_key, item} -> item end)

    {:ok, items}
  end

  defp coerce(%{type: type} = field, raw, path)
       when type in ~w(list multi_select group) and is_binary(raw) do
    case JSON.decode(String.trim(raw)) do
      {:ok, decoded} when is_list(decoded) or is_map(decoded) -> coerce(field, decoded, path)
      _not_json -> not_type(field, path)
    end
  end

  defp coerce(field, _raw, path), do: not_type(field, path)

  defp parsed({number, ""}, _field, _path), do: {:ok, number}
  defp parsed(_result, field, path), do: not_type(field, path)

  defp date(text, field, path) do
    case Date.from_iso8601(text) do
      {:ok, _date} -> {:ok, text}
      {:error, _reason} -> not_type(field, path)
    end
  end

  defp datetime(text, field, path) do
    case DateTime.from_iso8601(text) do
      {:ok, datetime, _offset} -> {:ok, DateTime.to_iso8601(datetime)}
      {:error, _reason} -> not_type(field, path)
    end
  end

  defp texts(raw, true, _field, _path) do
    unique = Enum.uniq(raw)
    {:ok, unique}
  end

  defp texts(_raw, false, field, path), do: not_type(field, path)

  defp index_of(key) do
    case Integer.parse(to_string(key)) do
      {n, ""} -> n
      _other -> :infinity
    end
  end

  defp run_derives(%{type: type}, value, _path) when type in ~w(date datetime),
    do: {:ok, value}

  defp run_derives(field, value, path) do
    field
    |> derives()
    |> Validate.run(value)
    |> placed(field, path)
  end

  defp placed({:ok, value}, _field, _path), do: {:ok, value}

  defp placed({:error, errors}, field, path) do
    at_path = Enum.map(errors, &%{&1 | field: path, message: words(&1, field)})
    {:error, at_path}
  end

  # guarded_struct names the value it was given, which a person who fills in the field never saw.
  defp words(%{action: :max_len}, %{type: type} = field) when type in ~w(multi_select list),
    do:
      plain("default", gettext_noop("{$label} takes at most {$count}."),
        label: field.label,
        count: field.max
      )

  defp words(%{action: :min_len}, %{type: type} = field) when type in ~w(multi_select list),
    do:
      plain("default", gettext_noop("{$label} takes at least {$count}."),
        label: field.label,
        count: field.min
      )

  defp words(%{action: :max_len}, field),
    do:
      plain("default", gettext_noop("{$label} has at most {$count} characters."),
        label: field.label,
        count: field.max
      )

  defp words(%{action: :min_len}, field),
    do:
      plain("default", gettext_noop("{$label} has at least {$count} characters."),
        label: field.label,
        count: field.min
      )

  defp words(_error, field), do: plain("default", format_text(field), label: field.label)

  defp format_text(%{format: "email"}),
    do: gettext_noop("{$label} is an e-mail address, such as ana@example.com.")

  defp format_text(%{format: "slug"}),
    do: gettext_noop("{$label} has small letters, digits and dashes alone, such as my-page.")

  defp format_text(%{format: "hostname"}),
    do: gettext_noop("{$label} is a host name, such as www.example.com.")

  defp format_text(%{format: "uuid"}),
    do: gettext_noop("{$label} is an id, such as 0189f7ea-4c3b-7a10-9f6e-2f1c5a7d9b20.")

  defp format_text(%{format: "hex_color"}),
    do: gettext_noop("{$label} is a colour, such as #4f4bcc.")

  defp format_text(%{format: "file"}),
    do: gettext_noop("{$label} is a file of the media library.")

  defp format_text(_field), do: gettext_noop("{$label} has a value it can not take.")

  defp check_content(%{type: "select", options: options}, value, path),
    do:
      chosen(
        Enum.any?(options, &(&1.value == value)),
        value,
        path,
        gettext("Pick one of the offered options.")
      )

  defp check_content(%{type: "multi_select", options: options}, values, path) do
    allowed = MapSet.new(options, & &1.value)

    chosen(
      Enum.all?(values, &MapSet.member?(allowed, &1)),
      values,
      path,
      gettext("Pick only the offered options.")
    )
  end

  defp check_content(%{format: "url"}, value, path), do: web(URI.new(value), value, path)

  defp check_content(%{type: "group", fields: fields}, value, path),
    do: cast_fields(fields, value, path)

  defp check_content(%{type: "list"} = field, items, path) do
    items
    |> Stream.with_index()
    |> Enum.reduce({[], []}, &cast_item(&1, &2, field, path))
    |> collected_list()
  end

  defp check_content(%{type: type, min: min} = field, value, path)
       when type in ~w(integer float) and is_number(min) and value < min,
       do:
         fail(
           path,
           :min,
           plain("default", gettext_noop("{$label} is at least {$min}."),
             label: field.label,
             min: min
           )
         )

  defp check_content(%{type: type, max: max} = field, value, path)
       when type in ~w(integer float) and is_number(max) and value > max,
       do:
         fail(
           path,
           :max,
           plain("default", gettext_noop("{$label} is at most {$max}."),
             label: field.label,
             max: max
           )
         )

  defp check_content(_field, value, _path), do: {:ok, value}

  defp chosen(true, value, _path, _message), do: {:ok, value}
  defp chosen(false, _value, path, message), do: fail(path, :enum, message)

  defp web({:ok, %URI{scheme: scheme, host: host}}, value, _path)
       when scheme in ["http", "https"] and is_binary(host) and host != "",
       do: {:ok, value}

  defp web(_uri, _value, path),
    do: fail(path, :url, gettext("Enter a web address that starts with http:// or https://."))

  defp cast_item({item, index}, {acc, errors}, field, path) do
    item_path = join(path, Integer.to_string(index))

    case cast_list_item(item, field, item_path) do
      {:ok, cast} -> {[cast | acc], errors}
      {:error, more} -> {acc, errors ++ more}
    end
  end

  defp cast_list_item(item, %{fields: fields}, path) when is_map(item),
    do: cast_fields(fields, item, path)

  defp cast_list_item(_item, %{label: label}, path),
    do:
      fail(
        path,
        :type,
        plain("default", gettext_noop("Each entry of {$label} must be a group of fields."),
          label: label
        )
      )

  defp collected_list({acc, []}) do
    items = Enum.reverse(acc)
    {:ok, items}
  end

  defp collected_list({_acc, errors}), do: {:error, errors}

  defp fetch(value, name) when is_map_key(value, name), do: Map.fetch!(value, name)
  defp fetch(value, name), do: Map.get(value, existing_atom(name))

  defp existing_atom(name) do
    String.to_existing_atom(name)
  rescue
    ArgumentError -> nil
  end

  defp join(nil, name), do: name
  defp join(prefix, name), do: prefix <> "." <> name

  defp not_type(%{label: label} = field, path),
    do: fail(path, :type, expected(field.type, label))

  defp expected("integer", label),
    do: plain("default", gettext_noop("{$label} must be a whole number."), label: label)

  defp expected("float", label),
    do: plain("default", gettext_noop("{$label} must be a number."), label: label)

  defp expected("boolean", label),
    do: plain("default", gettext_noop("{$label} must be true or false."), label: label)

  defp expected("date", label),
    do:
      plain("default", gettext_noop("{$label} must be a date, such as 2026-12-01."), label: label)

  defp expected("datetime", label),
    do:
      plain(
        "default",
        gettext_noop("{$label} must be a date and time, such as 2026-12-01T09:00:00Z."),
        label: label
      )

  defp expected("multi_select", label),
    do: plain("default", gettext_noop("{$label} must be a list of choices."), label: label)

  defp expected("group", label),
    do: plain("default", gettext_noop("{$label} must be a group of fields."), label: label)

  defp expected("list", label),
    do: plain("default", gettext_noop("{$label} must be a list of entries."), label: label)

  defp expected(_text, label),
    do: plain("default", gettext_noop("{$label} must be text."), label: label)

  defp fail(path, action, message),
    do: {:error, [%{field: path, action: action, message: message}]}
end
