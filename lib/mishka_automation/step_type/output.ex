# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Output do
  @moduledoc """
  What a step type hands to the next step (`output/0` of `MishkaAutomation.StepType`), read from
  its guarded_struct: one entry per field with the kind of its value and its doc, and the same as
  a few lines of code for the One step type page (#63, "What it hands to the next step").

      Output.code(MishkaAutomation.StepTypes.Http)
      #=> ~s({\\n  "status": number,  // The status code, like 200.\\n  ...\\n})
  """

  @typedoc "One value of the output."
  @type entry :: %{name: String.t(), kind: String.t(), doc: String.t() | nil}

  @doc "The output module of a step type, or nil when it does not say."
  @spec of(module() | nil) :: module() | nil
  def of(nil), do: nil

  def of(step_type) do
    case Code.ensure_loaded?(step_type) and function_exported?(step_type, :output, 0) do
      true -> step_type.output()
      false -> nil
    end
  end

  @doc "The values of a step type's output, or `[]` when it does not say."
  @spec entries(module() | nil) :: [entry()]
  def entries(step_type) do
    case of(step_type) do
      nil ->
        []

      output ->
        docs = docs(output)

        for %{name: name, kind: kind} = meta <- GuardedStruct.Info.describe(output).fields,
            kind in [:field, :dynamic_field, :sub_field] do
          %{name: to_string(name), kind: value_kind(meta), doc: docs[name]}
        end
    end
  end

  @doc "The output as code, the way a later step sees it, or nil when the type does not say."
  @spec code(module() | nil) :: String.t() | nil
  def code(step_type) do
    case entries(step_type) do
      [] ->
        nil

      entries ->
        width =
          entries |> Enum.map(&(String.length(&1.name) + String.length(&1.kind))) |> Enum.max()

        last = length(entries) - 1

        lines =
          entries
          |> Enum.with_index()
          |> Enum.map(fn {entry, index} -> line(entry, index == last, width) end)

        Enum.join(["{" | lines] ++ ["}"], "\n")
    end
  end

  defp line(entry, last?, width) do
    value = ~s(  "#{entry.name}": #{entry.kind}#{if last?, do: "", else: ","})
    pad = String.duplicate(" ", width - String.length(entry.name) - String.length(entry.kind) + 1)

    case entry.doc do
      nil -> value
      doc -> value <> pad <> " // " <> doc
    end
  end

  defp value_kind(%{kind: :sub_field}), do: "{…}"
  defp value_kind(%{kind: :dynamic_field}), do: "any"

  defp value_kind(meta) do
    ops = validate_ops(meta)

    cond do
      ops == [] -> "any"
      Enum.any?(ops, &(&1 in [:integer, :float, :number])) -> "number"
      :boolean in ops -> "true | false"
      :map in ops -> "{…}"
      :list in ops -> "[…]"
      true -> "text"
    end
  end

  defp validate_ops(%{__derive_ops__: %{validate: validate}}) when is_list(validate),
    do:
      Enum.flat_map(validate, fn
        %{optional: inner} when is_list(inner) -> inner
        op -> [op]
      end)

  defp validate_ops(_meta), do: []

  # A field's `doc:` lives in the DSL, not in the fields the struct keeps at run time.
  defp docs(output) do
    for %{name: name, doc: doc} <- Spark.Dsl.Extension.get_entities(output, [:guardedstruct]),
        is_binary(doc) and doc != "",
        into: %{},
        do: {name, doc}
  end
end
