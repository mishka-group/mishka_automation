# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.Fields do
  @moduledoc """
  The fields of a step type's settings form as the One step type page lists them (#63, "Its
  form"): one row per key the builder's Setup draws (`MishkaAutomation.Builder.Typed.setup_keys/1`,
  from the settings' guarded_struct or the type's own `setup_keys/0`), each with its kind in words,
  whether it is needed, the value it starts with, and its rule or help: its own words, else its choices (a field the builder
  draws as a pick), else a range or longest text read from the field's derives, else its default.
  A step type with no settings has no rows.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaGervaz.Messages

  @kinds [:integer, :float, :number, :boolean, :string, :list]

  @typedoc "One field of the form."
  @type row :: %{
          name: atom(),
          label: String.t(),
          kind: String.t(),
          required: boolean(),
          default: String.t() | nil,
          rule: String.t()
        }

  @doc """
  The rows of `module`'s settings form, in the order the builder draws them. `context` is what the
  builder hands the type's `setup_keys/1` (`site_id`, `actor`), so a field whose choices are the
  site's (the HTTP step's Connection) lists them as the builder and "Try its form" do.
  """
  @spec rows(module() | nil, map()) :: [row()]
  def rows(module, context \\ %{})
  def rows(nil, _context), do: []

  def rows(module, context) do
    settings = Plugins.values(module).settings
    ops = ops(settings)

    context
    |> Map.take([:site_id, :actor])
    |> Map.merge(%{step_type: module, settings_module: settings})
    |> Typed.setup_keys()
    |> Enum.map(fn key ->
      name = Keyword.fetch!(key, :name)

      %{
        name: name,
        label: to_string(Keyword.get(key, :label) || name),
        kind: kind(Keyword.get(key, :type), Keyword.get(key, :options, [])),
        required: Keyword.get(key, :required, false) == true,
        default: shown_default(Keyword.get(key, :placeholder)),
        rule: rule(Map.get(ops, name, %{}), key)
      }
    end)
  end

  @doc """
  The range of each number of `settings` that its guarded_struct bounds, by the field's name, as a
  refusal says it: `%{day_limit: "From 1 to 500"}`. A form says it beside the field, before a
  person types one it would refuse.
  """
  @spec ranges(module() | nil) :: %{optional(atom()) => String.t()}
  def ranges(settings) do
    for {name, %{ops: ops}} <- ops(settings),
        measure(ops) == :number,
        range = range(ops, :number),
        into: %{},
        do: {name, range}
  end

  @doc """
  What `settings`'s guarded_struct refused (`errors`, as its `builder/1` hands them back), one
  `%{field:, message:}` per field, so a form draws each under its own input. A message is a phrase
  ("must be from 10 to 60,000") for the form to join to the field's label, or the step type's own
  sentence when it wrote one ("Give the address, or the path of the data that holds it."); a bound
  is read from the field's derives, as its row's rule is. `field` is nil for an error on no field.
  """
  @spec refused(module() | nil, term()) :: [%{field: atom() | nil, message: String.t()}]
  def refused(settings, errors) do
    ops = ops(settings)
    Enum.flat_map(List.wrap(errors), &refusal(&1, ops))
  end

  @doc """
  The `errors` a `settings` module refused a step of type `module` with, each error's `message` in
  words a person can act on: a limit with its numbers and the field's label ("Longest answer must
  be from 1 to 64000."), and a list's rows with what each needs (`c:MishkaAutomation.StepType.row_words/0`).
  A field left empty keeps its error, with the field's words as its `label`; every other error is
  left as it is.
  """
  @spec plain([map()], module(), module()) :: [map()]
  def plain(errors, settings, module) do
    ops = ops(settings)
    labels = asked(module, :labels)
    rows = asked(module, :row_words)
    errors |> once() |> Enum.map(&worded(&1, ops, labels, rows))
  end

  # A value of the wrong kind fails the checks before its kind's too, each with a sentence of its
  # own; the kind's is the one that says what to write.
  defp once(errors) do
    kinds = for %{field: field, action: action} <- errors, action in @kinds, do: field

    Enum.reject(errors, &(&1[:field] in kinds and &1[:action] in [:type, :each, :not_empty]))
  end

  defp asked(module, fun) do
    case function_exported?(module, fun, 0) do
      true -> apply(module, fun, [])
      false -> %{}
    end
  end

  defp worded(%{field: field, errors: [_one | _more]}, _ops, _labels, rows)
       when is_map_key(rows, field),
       do: %{field: field, action: :row, message: rows[field]}

  defp worded(%{action: :enum, field: field} = error, _ops, labels, _rows) do
    message = gettext("must be one of its choices")
    %{error | message: sentence(labels[field] || Draft.label(field), message)}
  end

  # A part a definition built with a module of its own, in that module's words already.
  defp worded(%{action: :sub_field, errors: [_one | _more]} = error, _ops, _labels, _rows),
    do: error

  defp worded(%{errors: [_one | _more] = inner} = error, _ops, _labels, _rows),
    do: %{error | errors: inner |> once() |> Enum.map(&worded(&1, %{}, %{}, %{}))}

  defp worded(%{action: action, field: field} = error, ops, labels, _rows)
       when action in [:min_len, :max_len, :regex | @kinds] and not is_map_key(error, :__index__) do
    [%{message: message}] = refusal(error, ops)
    %{error | message: sentence(labels[field] || Draft.label(field), message)}
  end

  defp worded(%{action: action, field: field} = error, _ops, labels, _rows)
       when action in [:required_fields, :not_empty] and is_map_key(labels, field),
       do: Map.put(error, :label, labels[field])

  defp worded(error, _ops, _labels, _rows), do: error

  @doc "A refusal from `refused/2` as one sentence, its phrase joined to `label`."
  @spec sentence(String.t(), String.t()) :: String.t()
  def sentence(label, message) do
    case String.ends_with?(message, [".", "?", "!"]) do
      true -> message
      false -> gettext("{$label} {$rule}.", label: label, rule: message)
    end
  end

  defp refusal(%{action: :required_fields, fields: [_ | _] = fields}, _ops),
    do: Enum.map(fields, &%{field: &1, message: gettext("is needed")})

  defp refusal(%{action: :required_fields, field: field} = error, _ops) do
    case error[:message] do
      message when is_binary(message) and message != "" ->
        [%{field: field, message: own(message, gettext("is needed"))}]

      _none ->
        [%{field: field, message: gettext("is needed")}]
    end
  end

  defp refusal(%{action: action, field: field, __index__: _at}, _ops)
       when action in [:min_len, :max_len],
       do: [%{field: field, message: gettext("holds a value out of range")}]

  defp refusal(%{action: action, field: field}, ops) when action in [:min_len, :max_len] do
    found = Map.get(ops, field, %{})

    case range(found[:ops] || [], measure(found[:ops] || [])) do
      nil -> [%{field: field, message: gettext("is out of range")}]
      rule -> [%{field: field, message: gettext("must be {$rule}", rule: lower(rule))}]
    end
  end

  defp refusal(%{action: :integer, field: field}, _ops),
    do: [%{field: field, message: gettext("must be a whole number")}]

  defp refusal(%{action: action, field: field}, _ops) when action in [:float, :number],
    do: [%{field: field, message: gettext("must be a number")}]

  defp refusal(%{action: :enum, field: field}, _ops),
    do: [%{field: field, message: gettext("must be one of its choices")}]

  defp refusal(%{action: action, field: field}, _ops)
       when action in [:not_empty, :not_empty_string],
       do: [%{field: field, message: gettext("is needed")}]

  defp refusal(%{action: :regex, field: field}, _ops),
    do: [%{field: field, message: gettext("is not written the way it should be")}]

  defp refusal(%{action: :list, field: field}, _ops),
    do: [%{field: field, message: gettext("must be a list")}]

  defp refusal(%{action: :boolean, field: field}, _ops),
    do: [%{field: field, message: gettext("must be true or false")}]

  defp refusal(%{action: :string, field: field}, _ops),
    do: [%{field: field, message: gettext("must be text")}]

  defp refusal(%{action: :authorized_fields, field: field}, _ops),
    do: [
      %{field: nil, message: gettext("\"{$field}\" is not one of its settings.", field: field)}
    ]

  defp refusal(%{field: field, message: message}, _ops) when is_binary(message),
    do: [%{field: field, message: message}]

  defp refusal(%{message: message}, _ops) when is_binary(message),
    do: [%{field: nil, message: message}]

  defp refusal(_other, _ops),
    do: [%{field: nil, message: gettext("These settings are not complete.")}]

  defp own(message, phrase) do
    case message == GuardedStruct.Messages.required_fields() do
      true -> phrase
      false -> message
    end
  end

  defp lower(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest

  defp ops(nil), do: %{}

  defp ops(settings) do
    for %{name: name, kind: kind} = meta <- GuardedStruct.Info.describe(settings).fields,
        kind in [:field, :dynamic_field],
        into: %{} do
      {name, %{ops: validate_ops(meta), doc: Map.get(meta, :doc)}}
    end
  end

  defp validate_ops(%{__derive_ops__: %{validate: validate}}) when is_list(validate),
    do: Enum.flat_map(validate, &unwrap/1)

  defp validate_ops(_meta), do: []

  defp unwrap(%{optional: inner}) when is_list(inner), do: inner
  defp unwrap(op), do: [op]

  defp kind(:textarea, _options), do: gettext("Long text")
  defp kind(:number, _options), do: gettext("Number")
  defp kind(:select, _options), do: gettext("Pick one")
  defp kind(:multi_select, _options), do: gettext("Pick several")
  defp kind(:toggle, _options), do: gettext("On or off")
  defp kind(:json, _options), do: gettext("Code")
  defp kind(_type, _options), do: gettext("Text")

  defp rule(%{ops: ops} = found, key) do
    found[:doc] || choice(Keyword.get(key, :options, [])) || range(ops, measure(ops)) ||
      default(Keyword.get(key, :placeholder)) || gettext("No rule")
  end

  defp rule(_found, key),
    do:
      choice(Keyword.get(key, :options, [])) || default(Keyword.get(key, :placeholder)) ||
        gettext("No rule")

  defp measure(ops) do
    cond do
      Enum.any?(ops, &(&1 in [:integer, :float, :number])) -> :number
      :list in ops -> :items
      true -> :text
    end
  end

  defp range(ops, :number) do
    case {find(ops, :min_len), find(ops, :max_len)} do
      {nil, nil} -> nil
      {min, nil} -> gettext("At least {$min}", min: min)
      {nil, max} -> gettext("At most {$max}", max: max)
      {min, max} -> gettext("From {$min} to {$max}", min: min, max: max)
    end
  end

  defp range(ops, :items) do
    case find(ops, :max_len) do
      nil -> nil
      max -> gettext("At most {$max} items", max: max)
    end
  end

  defp range(ops, :text) do
    case find(ops, :max_len) do
      nil -> nil
      max -> gettext("At most {$max} characters", max: max)
    end
  end

  defp find(ops, name) do
    Enum.find_value(ops, fn
      {^name, value} -> value
      _op -> nil
    end)
  end

  defp choice([_ | _] = options),
    do: gettext("One of: {$list}", list: Enum.map_join(options, ", ", &option/1))

  defp choice(_options), do: nil

  defp option({label, _value}), do: to_string(label)
  defp option(value), do: to_string(value)

  # A key's placeholder as its form draws it; an empty map or list is no default.
  defp shown_default(placeholder) do
    case Messages.translate_text(placeholder) do
      empty when empty in [nil, "", "{}", "%{}", "[]"] -> nil
      value -> to_string(value)
    end
  end

  defp default(placeholder) do
    if value = shown_default(placeholder),
      do: gettext("By default {$value}", value: value)
  end
end
