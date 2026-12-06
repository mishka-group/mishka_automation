# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.Fields do
  @moduledoc """
  The fields of a step type's settings form as the One step type page lists them (#63, "Its
  form"): one row per key the builder's Setup draws (`MishkaAutomation.Builder.Typed.setup_keys/1`,
  from the settings' guarded_struct or the type's own `setup_keys/0`), each with its kind in words,
  whether it is needed, and its rule or help: its own words, else its choices (a field the builder
  draws as a pick), else a range or longest text read from the field's derives, else its default.
  A step type with no settings has no rows.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  alias MishkaAutomation.Builder.Typed

  @typedoc "One field of the form."
  @type row :: %{
          name: atom(),
          label: String.t(),
          kind: String.t(),
          required: boolean(),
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
        rule: rule(Map.get(ops, name, %{}), key)
      }
    end)
  end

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
      {min, nil} -> gettext("At least %{min}", min: min)
      {nil, max} -> gettext("At most %{max}", max: max)
      {min, max} -> gettext("From %{min} to %{max}", min: min, max: max)
    end
  end

  defp range(ops, :items) do
    case find(ops, :max_len) do
      nil -> nil
      max -> gettext("At most %{max} items", max: max)
    end
  end

  defp range(ops, :text) do
    case find(ops, :max_len) do
      nil -> nil
      max -> gettext("At most %{max} characters", max: max)
    end
  end

  defp find(ops, name) do
    Enum.find_value(ops, fn
      {^name, value} -> value
      _op -> nil
    end)
  end

  defp choice([_ | _] = options),
    do: gettext("One of: %{list}", list: Enum.map_join(options, ", ", &option/1))

  defp choice(_options), do: nil

  defp option({label, _value}), do: to_string(label)
  defp option(value), do: to_string(value)

  defp default(value) when value in [nil, "", "%{}", "[]"], do: nil
  defp default(value), do: gettext("By default %{value}", value: value)
end
