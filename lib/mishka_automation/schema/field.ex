# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Schema.Field do
  @moduledoc """
  One field of a shape an admin makes (`MishkaAutomation.Schema`): its name, type, label and the
  rules the form offers for that type. An admin never writes a `derives` string; the rules are
  numbers and choices, and `MishkaAutomation.Schema.derives/1` turns them into one.

  A `group` holds named fields (a map), a `list` holds items that each have the same fields. Their
  `fields` are checked here too, by this module's own `builder/1`, down to `max_depth/0` levels.
  The name stays a string all the way: nothing an admin types becomes an atom.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Schema.Option

  @types ~w(string text integer float boolean date datetime select multi_select group list)
  @formats ~w(email url slug hostname uuid hex_color)
  @max_depth 3

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :name, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=64, regex=^[a-z][a-z0-9_]*$)",
      doc: "The key the value is stored under: lowercase letters, digits and `_`."

    field :type, String.t(),
      enforce: true,
      derives:
        "sanitize(trim, downcase) validate(enum=String[string::text::integer::float::boolean::date::datetime::select::multi_select::group::list])"

    field :label, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    field :help, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=500])"
    field :required, boolean(), default: false, derives: "validate(boolean)"

    field :default, any(),
      doc: "Used when no value is given; checked by the field's own rules when it is saved."

    field :format, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[enum=String[email::url::slug::hostname::uuid::hex_color]])",
      doc: "A fixed format for `string`: email, url, slug, hostname, uuid or hex_color."

    field :min, number(),
      derives: "validate(optional=[number])",
      doc: "Smallest number (`integer`, `float`), shortest text, or fewest items (`list`)."

    field :max, number(),
      derives: "validate(optional=[number])",
      doc: "Largest number, longest text, or most items."

    field :options, list(),
      default: [],
      derives: "validate(list, max_len=200)",
      doc:
        "The choices of a `select` or `multi_select`, each built with `MishkaAutomation.Schema.Option`."

    field :fields, list(),
      default: [],
      derives: "validate(list, max_len=100)",
      doc: "The fields of a `group`, or of each item of a `list`, built with this module."
  end

  @doc "The types an admin can pick, in the order the form offers them."
  @spec types() :: [String.t()]
  def types, do: @types

  @doc "The fixed formats a `string` field can require."
  @spec formats() :: [String.t()]
  def formats, do: @formats

  @doc "How deep groups and lists may nest."
  @spec max_depth() :: pos_integer()
  def max_depth, do: @max_depth

  # guarded_struct runs a main validator before the `derives` of the fields, on the values as
  # given, so the type and format are read here the way their `derives` will clean them.
  @doc false
  def check(attrs) do
    # Only the keys given are here; a missing one is read as its default.
    attrs =
      Map.merge(attrs, %{
        type: clean(Map.get(attrs, :type)),
        format: clean(Map.get(attrs, :format)),
        min: Map.get(attrs, :min),
        max: Map.get(attrs, :max),
        options: Map.get(attrs, :options) || [],
        fields: Map.get(attrs, :fields) || []
      })

    with {:ok, options} <- build_options(attrs),
         attrs = %{attrs | options: options},
         :ok <- check_options(attrs),
         :ok <- check_bounds(attrs),
         :ok <- check_format(attrs),
         {:ok, fields} <- check_fields(attrs.type, attrs.fields) do
      {:ok, %{attrs | fields: fields}}
    end
  end

  defp clean(value) when is_binary(value), do: value |> String.trim() |> String.downcase()
  defp clean(value), do: value

  defp build_options(%{options: options}) when is_list(options) do
    options
    |> Stream.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {option, n}, {:ok, built} ->
      case build_option(option) do
        {:ok, option} -> {:cont, {:ok, [option | built]}}
        {:error, errors} -> {:halt, {:error, nest(errors, n)}}
      end
    end)
    |> then(fn
      {:ok, built} -> {:ok, Enum.reverse(built)}
      error -> error
    end)
  end

  defp build_options(_attrs), do: error(:options, gettext("The options must be a list."))

  defp build_option(%Option{} = option), do: {:ok, option}
  defp build_option(option) when is_map(option), do: Option.builder(option)
  defp build_option(_option), do: error(:options, gettext("Each option must be a map."))

  defp check_options(%{type: type, options: options}) when type in ~w(select multi_select) do
    values = Enum.map(options, & &1.value)

    cond do
      values == [] ->
        error(:options, gettext("A choice field needs at least one option."))

      length(Enum.uniq(values)) != length(values) ->
        error(:options, gettext("Two options have the same value."))

      true ->
        :ok
    end
  end

  defp check_options(%{options: [_ | _]}),
    do: error(:options, gettext("Only a choice field has options."))

  defp check_options(_attrs), do: :ok

  defp check_bounds(%{min: min, max: max}) when is_number(min) and is_number(max) and min > max,
    do: error(:min, gettext("The smallest value is larger than the largest."))

  # A length or a count is a whole number from 0; only a number field takes any number.
  defp check_bounds(%{type: type, min: min, max: max})
       when type in ~w(string text multi_select list) do
    if Enum.all?([min, max], &(is_nil(&1) or (is_integer(&1) and &1 >= 0))),
      do: :ok,
      else: error(:min, gettext("A length or a count is a whole number from 0."))
  end

  defp check_bounds(%{type: type} = attrs)
       when type in ~w(boolean date datetime select group) do
    if is_nil(Map.get(attrs, :min)) and is_nil(Map.get(attrs, :max)),
      do: :ok,
      else: error(:min, gettext("This type has no smallest or largest value."))
  end

  defp check_bounds(_attrs), do: :ok

  defp check_format(%{type: "string"}), do: :ok
  defp check_format(%{format: nil}), do: :ok
  defp check_format(_attrs), do: error(:format, gettext("Only a text field has a format."))

  defp check_fields(type, []) when type in ~w(group list),
    do: error(:fields, gettext("A group or a list needs at least one field."))

  defp check_fields(type, fields) when type in ~w(group list) and is_list(fields) do
    # Measured on the raw input before anything is built, so a deep input costs one cheap walk.
    if depth(fields, 1) >= @max_depth do
      error(:fields, gettext("Groups and lists nest at most %{depth} deep.", depth: @max_depth))
    else
      build_list(fields)
    end
  end

  defp check_fields(_type, []), do: {:ok, []}

  defp check_fields(_type, _fields),
    do: error(:fields, gettext("Only a group or a list has fields."))

  @doc """
  Builds a list of fields, as given by a form or an import, with this module's `builder/1`, and
  refuses two with one name. An error names the field's place in the list.
  """
  @spec build_list(term()) :: {:ok, [t()]} | {:error, [map()]}
  def build_list(fields) when not is_list(fields),
    do: error(:fields, gettext("The fields must be a list."))

  def build_list(fields) do
    fields
    |> Stream.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {item, n}, {:ok, built} ->
      case build_child(item) do
        {:ok, field} -> {:cont, {:ok, [field | built]}}
        {:error, errors} -> {:halt, {:error, nest(errors, n)}}
      end
    end)
    |> case do
      {:ok, built} -> unique_names(Enum.reverse(built))
      error -> error
    end
  end

  defp build_child(%__MODULE__{} = field), do: {:ok, field}
  defp build_child(item) when is_map(item), do: builder(item)

  defp build_child(_item),
    do: error(:fields, gettext("Each field of a group or a list must be a map."))

  # The deepest nesting of `fields` below this one, counting this level, stopping past the limit.
  defp depth(_fields, level) when level > @max_depth, do: level

  defp depth(fields, level) when is_list(fields) do
    fields
    |> Enum.map(fn
      %{} = item -> item |> child_fields() |> depth(level + 1)
      _ -> level
    end)
    |> Enum.max(fn -> level end)
  end

  defp depth(_fields, level), do: level - 1

  defp child_fields(%{fields: fields}), do: fields
  defp child_fields(%{"fields" => fields}), do: fields
  defp child_fields(_item), do: nil

  @doc "Refuses two fields with the same name in one list of fields."
  @spec unique_names([t()]) :: {:ok, [t()]} | {:error, [map()]}
  def unique_names(fields) do
    names = Enum.map(fields, & &1.name)

    case names -- Enum.uniq(names) do
      [] ->
        {:ok, fields}

      [name | _] ->
        error(:fields, gettext("Two fields are named %{name}.", name: name))
    end
  end

  defp nest(errors, n) do
    Enum.map(errors, fn error ->
      Map.update(error, :message, "", &gettext("Field %{n}: %{message}", n: n, message: &1))
    end)
  end

  defp error(field, message),
    do: {:error, [%{field: field, action: :main_validator, message: message}]}
end
