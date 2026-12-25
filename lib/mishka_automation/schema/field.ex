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

  guardedstruct runs the main validator before the fields' `derives`, on the values as given and
  only the keys given, so the type and format are read there the way their `derives` will clean
  them, and a missing key as its default. How deep groups nest is measured on that raw input,
  before anything is built, so a deep input costs one cheap walk.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Schema.Option
  alias MishkaAutomation.Shapes

  @types ~w(string text integer float boolean date datetime select multi_select group list)
  @formats ~w(email url slug hostname uuid hex_color file)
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
        "sanitize(trim, downcase) validate(optional=[enum=String[email::url::slug::hostname::uuid::hex_color::file]])",
      doc:
        "A fixed format for `string`: email, url, slug, hostname, uuid, hex_color or file, the id of a file of the site's media library, which a form lets a person pick."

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

  @doc "The words of a field's type, as the form that makes one offers them; nil for no such type."
  @spec type_words(String.t() | nil) :: String.t() | nil
  def type_words("string"), do: dgettext("mishka_gervaz", "Short text")
  def type_words("text"), do: dgettext("mishka_gervaz", "Long text")
  def type_words("integer"), do: dgettext("mishka_gervaz", "Whole number")
  def type_words("float"), do: dgettext("mishka_gervaz", "Number")
  def type_words("boolean"), do: dgettext("mishka_gervaz", "Yes or no")
  def type_words("date"), do: dgettext("mishka_gervaz", "Date")
  def type_words("datetime"), do: dgettext("mishka_gervaz", "Date and time")
  def type_words("select"), do: dgettext("mishka_gervaz", "One of some choices")
  def type_words("multi_select"), do: dgettext("mishka_gervaz", "Some of some choices")
  def type_words("group"), do: dgettext("mishka_gervaz", "A group of fields")
  def type_words("list"), do: dgettext("mishka_gervaz", "A list")
  def type_words(_none), do: nil

  @doc "The fixed formats a `string` field can require."
  @spec formats() :: [String.t()]
  def formats, do: @formats

  @doc "How deep groups and lists may nest."
  @spec max_depth() :: pos_integer()
  def max_depth, do: @max_depth

  @doc false
  def check(attrs) do
    given = given(attrs)

    with {:ok, options} <- build_options(given.options),
         given = %{given | options: options},
         :ok <- check_options(given),
         :ok <- check_bounds(given),
         :ok <- check_format(given),
         {:ok, fields} <- check_fields(given.type, given.fields) do
      checked = %{given | fields: fields}
      {:ok, checked}
    end
  end

  defp given(attrs) do
    read = %{
      type: clean(Map.get(attrs, :type)),
      format: clean(Map.get(attrs, :format)),
      min: Map.get(attrs, :min),
      max: Map.get(attrs, :max),
      options: Map.get(attrs, :options) || [],
      fields: Map.get(attrs, :fields) || []
    }

    Map.merge(attrs, read)
  end

  defp clean(value) when is_binary(value), do: value |> String.trim() |> String.downcase()
  defp clean(value), do: value

  defp build_options(options) when is_list(options) do
    options
    |> Shapes.build_each(&build_option/1)
    |> numbered()
  end

  defp build_options(_options), do: error(:options, gettext("The options must be a list."))

  defp build_option(%Option{} = option), do: {:ok, option}
  defp build_option(option) when is_map(option), do: Option.builder(option)
  defp build_option(_option), do: error(:options, gettext("Each option must be a map."))

  defp check_options(%{type: type, options: []}) when type in ~w(select multi_select),
    do: error(:options, gettext("A choice field needs at least one option."))

  defp check_options(%{type: type, options: options}) when type in ~w(select multi_select) do
    values = Enum.map(options, & &1.value)
    unique_values(values -- Enum.uniq(values))
  end

  defp check_options(%{options: [_ | _]}),
    do: error(:options, gettext("Only a choice field has options."))

  defp check_options(_attrs), do: :ok

  defp unique_values([]), do: :ok

  defp unique_values([_repeated | _]),
    do: error(:options, gettext("Two options have the same value."))

  defp check_bounds(%{min: min, max: max}) when is_number(min) and is_number(max) and min > max,
    do: error(:min, gettext("The smallest value is larger than the largest."))

  defp check_bounds(%{type: type, min: min, max: max})
       when type in ~w(string text multi_select list),
       do: lengths([min, max])

  defp check_bounds(%{type: type, min: nil, max: nil})
       when type in ~w(boolean date datetime select group),
       do: :ok

  defp check_bounds(%{type: type}) when type in ~w(boolean date datetime select group),
    do: error(:min, gettext("This type has no smallest or largest value."))

  defp check_bounds(_attrs), do: :ok

  defp lengths([]), do: :ok
  defp lengths([nil | rest]), do: lengths(rest)
  defp lengths([bound | rest]) when is_integer(bound) and bound >= 0, do: lengths(rest)

  defp lengths(_bounds),
    do: error(:min, gettext("A length or a count is a whole number from 0."))

  defp check_format(%{type: "string"}), do: :ok
  defp check_format(%{format: nil}), do: :ok
  defp check_format(_attrs), do: error(:format, gettext("Only a text field has a format."))

  defp check_fields(type, []) when type in ~w(group list),
    do: error(:fields, gettext("A group or a list needs at least one field."))

  defp check_fields(type, fields) when type in ~w(group list) and is_list(fields),
    do: nested(depth(fields, 1) < @max_depth, fields)

  defp check_fields(_type, []), do: {:ok, []}

  defp check_fields(_type, _fields),
    do: error(:fields, gettext("Only a group or a list has fields."))

  defp nested(true, fields), do: build_list(fields)

  defp nested(false, _fields),
    do:
      error(
        :fields,
        plain("default", gettext_noop("Groups and lists nest at most {$depth} deep."),
          depth: @max_depth
        )
      )

  @doc """
  Builds a list of fields, as given by a form or an import, with this module's `builder/1`, and
  refuses two with one name. An error names the field's place in the list.
  """
  @spec build_list(term()) :: {:ok, [t()]} | {:error, [map()]}
  def build_list(fields) when not is_list(fields),
    do: wrong_kind(:list, gettext("The fields must be a list."))

  def build_list(fields) do
    with {:ok, built} <- fields |> Shapes.build_each(&build_child/1) |> numbered() do
      unique_names(built)
    end
  end

  defp build_child(%__MODULE__{} = field), do: {:ok, field}
  defp build_child(item) when is_map(item), do: builder(item)

  defp build_child(_item),
    do: wrong_kind(:type, gettext("Each field of a group or a list must be a map."))

  defp wrong_kind(action, message),
    do: {:error, [%{field: :fields, action: action, message: message}]}

  defp depth(_fields, level) when level > @max_depth, do: level

  defp depth(fields, level) when is_list(fields) do
    fields
    |> Enum.map(&item_depth(&1, level))
    |> Enum.max(fn -> level end)
  end

  defp depth(_fields, level), do: level - 1

  defp item_depth(%{} = item, level), do: item |> child_fields() |> depth(level + 1)
  defp item_depth(_item, level), do: level

  defp child_fields(%{fields: fields}), do: fields
  defp child_fields(%{"fields" => fields}), do: fields
  defp child_fields(_item), do: nil

  @doc "Refuses two fields with the same name in one list of fields."
  @spec unique_names([t()]) :: {:ok, [t()]} | {:error, [map()]}
  def unique_names(fields) do
    names = Enum.map(fields, & &1.name)
    unique_names(fields, names -- Enum.uniq(names))
  end

  defp unique_names(fields, []), do: {:ok, fields}

  defp unique_names(_fields, [name | _]),
    do:
      error(:fields, plain("default", gettext_noop("Two fields are named {$name}."), name: name))

  defp numbered({:ok, built}), do: {:ok, built}

  defp numbered({:error, n, errors}) do
    nested = Enum.map(errors, &number_message(&1, n))
    {:error, nested}
  end

  defp number_message(error, n),
    do:
      Map.update(
        error,
        :message,
        "",
        &plain("default", gettext_noop("Field {$n}: {$message}"), n: n, message: &1)
      )

  defp error(field, message),
    do: {:error, [%{field: field, action: :main_validator, message: message}]}
end
