# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.ToolInputs do
  @moduledoc """
  What a hub tool takes, as the fields of its Try it (`MishkaAutomation.Hub.Page.ToolArgs`, #321):
  read from the tool's own input schema, an outside server's as it was listed and a CMS tool's as
  `MishkaAutomation.Hub.Tool.schema/1` builds it (its own arguments, and what a call needs beside
  them, such as a record's `id`).

  The schema picks a field's control: a value of a fixed list and yes or no are a select, a number
  a number box, text a text box, and a list, an object or a value of more than one kind a box that
  takes JSON or text. A name stays text: nothing an outside server sends becomes an atom. Its hint
  is the schema's own description as a person reads it (`said/1`).

  `read/2` checks what was typed before anything is called: what is needed is there, a value is of
  the schema's kind, one of its list and between its smallest and largest. The rest of a schema is
  the tool's own to refuse. No query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Helpers.AsIs
  alias MishkaAutomation.Hub.Tool
  alias MishkaAutomation.Shapes

  @typedoc "One thing a tool takes."
  @type input :: %{name: String.t(), schema: map(), needed?: boolean()}

  @searched 20

  # What names code: a module (`MyApp.Thing`) or a function (`list/2`).
  @code ~S"(?:\b[A-Z]\w+(?:\.[A-Z]\w+)+|\b[a-z_][\w.]*[?!]?/\d\b)"
  @code_bracket Regex.compile!(" ?\\([^()]*#{@code}[^()]*\\)", "u")
  @names_code Regex.compile!(@code, "u")

  @doc "What `tool` takes, the needed ones first, then by name."
  @spec of(Tool.t()) :: [input()]
  def of(%Tool{} = tool) do
    needed = Tool.needed(tool)

    inputs =
      for {name, schema} <- Map.merge(beside(tool, needed), own(tool)), postable?(name) do
        %{name: name, schema: (is_map(schema) && schema) || %{}, needed?: name in needed}
      end

    Enum.sort_by(inputs, &{not &1.needed?, &1.name})
  end

  @doc "The names of what the outside server's `tool` takes and whether a call needs each, in the order of `of/1`."
  @spec names(Tool.t()) :: [%{name: String.t(), needed?: boolean()}]
  def names(%Tool{input_schema: %{} = schema} = tool) do
    needed = Tool.needed(tool)

    names =
      for {name, _schema} <- schema |> Shapes.to_data() |> properties(),
          postable?(name),
          do: %{name: name, needed?: name in needed}

    Enum.sort_by(names, &{not &1.needed?, &1.name})
  end

  defp own(%Tool{input_schema: %{}} = tool),
    do: tool |> Tool.schema() |> Shapes.to_data() |> properties()

  defp own(tool), do: tool |> Tool.schema() |> get_in(["properties", "input"]) |> properties()

  # What a call of a CMS tool names at the top level, not under its `"input"`.
  defp beside(%Tool{input_schema: %{}}, _needed), do: %{}

  defp beside(tool, needed),
    do: tool |> Tool.schema() |> properties() |> Map.take(["id" | needed]) |> Map.delete("input")

  defp properties(%{"properties" => %{} = properties}), do: properties
  defp properties(_none), do: %{}

  # A bracket in a field's name would be read as a nested field.
  defp postable?(name), do: not String.contains?(name, ["[", "]"])

  @doc "The `:key_map` keys of `tool`'s fields."
  @spec keys(Tool.t()) :: [keyword()]
  def keys(%Tool{} = tool), do: for(input <- of(tool), do: key(input))

  defp key(%{name: name, schema: schema, needed?: needed?}),
    do: [name: name, label: name, required: needed?] ++ control(schema, kinds(schema))

  defp control(%{"enum" => [_first | _more] = values}, _kinds) do
    options = for value <- values, not is_nil(value), do: {written(value), written(value)}
    [type: :select, options: options] ++ searched(options)
  end

  defp control(_schema, ["boolean"]),
    do: [type: :select, options: [{gettext("Yes"), "true"}, {gettext("No"), "false"}]]

  defp control(schema, [kind]) when kind in ["integer", "number"],
    do: [type: :number, placeholder: AsIs.message(said(schema))]

  defp control(schema, ["string"]),
    do: [type: :text, span: 2, placeholder: AsIs.message(said(schema))]

  defp control(schema, _kinds),
    do: [type: :json, span: 2, placeholder: AsIs.message(said(schema))]

  defp searched(options) do
    case Enum.drop(options, @searched) do
      [] -> []
      _more -> [mode: :search]
    end
  end

  @doc """
  The hint of a field whose schema is `schema`, at most 160 letters, or nil: its description as a
  person reads it. The code marks go, and so does each bracket or clause that names a module or a
  function; a word of the code (`:page`) stays as the word. So "The settings, by path
  (`MyApp.Settings`)" reads "The settings, by path".
  """
  @spec said(map()) :: String.t() | nil
  def said(%{"description" => text}) when is_binary(text) do
    text
    |> String.replace(~r/\s+/u, " ")
    |> String.replace(@code_bracket, "")
    |> String.replace(~r/(?<![\w)"']):(?=[a-z])|`/u, "")
    |> String.split(~r/(?<=[,;.])\s+/u)
    |> Enum.reject(&(&1 =~ @names_code))
    |> Enum.join(" ")
    |> String.trim()
    |> String.trim_trailing(",")
    |> String.trim_trailing(";")
    |> String.slice(0, 160)
    |> case do
      "" -> nil
      hint -> hint
    end
  end

  def said(_schema), do: nil

  # The JSON kinds a value may have, in the schema's order; none when it names none.
  defp kinds(%{"type" => type}) when is_binary(type), do: [type]
  defp kinds(%{"type" => types}) when is_list(types), do: List.delete(types, "null")

  defp kinds(%{} = schema) do
    (List.wrap(schema["anyOf"]) ++ List.wrap(schema["oneOf"]))
    |> Enum.flat_map(&kinds/1)
    |> Enum.uniq()
    |> List.delete("null")
  end

  defp kinds(_not_a_schema), do: []

  @doc """
  The arguments `tool` is called with, read from `typed` (a name left out was left empty), or one
  sentence for each field that is refused.
  """
  @spec read(Tool.t(), map()) ::
          {:ok, map()} | {:error, [%{field: String.t(), message: String.t()}]}
  def read(%Tool{} = tool, typed) when is_map(typed) do
    {kept, refused} =
      tool
      |> of()
      |> Enum.map(&value(&1, typed))
      |> Enum.reject(&(&1 == :empty))
      |> Enum.split_with(&match?({:ok, _name, _value}, &1))

    case refused do
      [] -> {:ok, arranged(tool, Map.new(kept, fn {:ok, name, value} -> {name, value} end))}
      refused -> {:error, for({:error, name, said} <- refused, do: %{field: name, message: said})}
    end
  end

  # A CMS tool's own arguments go under `"input"`, so one named as an option is not read as it.
  defp arranged(%Tool{input_schema: %{}}, args), do: args

  defp arranged(tool, args) do
    case Map.split(args, tool |> own() |> Map.keys()) do
      {own, beside} when own == %{} -> beside
      {own, beside} -> Map.put(beside, "input", own)
    end
  end

  defp value(%{name: name, schema: schema, needed?: needed?}, typed) do
    case {typed, needed?} do
      {%{^name => value}, _needed?} -> settled(name, value, schema)
      {_empty, true} -> {:error, name, missing(name)}
      {_empty, false} -> :empty
    end
  end

  @doc """
  Whether `value` is one the input `name` with `schema` takes: `{:ok, name, value}`, or
  `{:error, name, sentence}`.

      ToolInputs.settled("filter", ["a"], %{"type" => "array"})
      #=> {:ok, "filter", ["a"]}
  """
  @spec settled(String.t(), term(), map()) ::
          {:ok, String.t(), term()} | {:error, String.t(), String.t()}
  def settled(name, value, schema)

  def settled(name, value, %{"enum" => [_first | _more] = values}) do
    case Enum.find(values, :none, &(written(&1) == value)) do
      :none -> {:error, name, gettext("Pick one of the offered options.")}
      value -> {:ok, name, value}
    end
  end

  def settled(name, value, schema) do
    kinds = kinds(schema)
    value = as_kind(value, kinds)

    case kinds == [] or Enum.any?(kinds, &kind?(&1, value)) do
      true -> bounded(name, value, schema)
      false -> {:error, name, expected(kinds, name)}
    end
  end

  defp as_kind("true", ["boolean"]), do: true
  defp as_kind("false", ["boolean"]), do: false

  # The JSON box reads `5` as a number, though the tool may take it as text.
  defp as_kind(value, kinds) when is_number(value) or is_boolean(value) do
    case not Enum.any?(kinds, &kind?(&1, value)) and "string" in kinds do
      true -> to_string(value)
      false -> value
    end
  end

  defp as_kind(value, _kinds), do: value

  defp kind?("string", value), do: is_binary(value)
  defp kind?("integer", value), do: is_integer(value)
  defp kind?("number", value), do: is_number(value)
  defp kind?("boolean", value), do: is_boolean(value)
  defp kind?("array", value), do: is_list(value)
  defp kind?("object", value), do: is_map(value)
  defp kind?(_unknown, _value), do: true

  @doc "What a number `name` out of its bounds is told; `side` is `:minimum` or `:maximum`."
  @spec beyond(:minimum | :maximum, String.t(), number()) :: String.t()
  def beyond(:minimum, name, least),
    do: sentence(gettext_noop("{$label} is at least {$min}."), name, min: least)

  def beyond(:maximum, name, most),
    do: sentence(gettext_noop("{$label} is at most {$max}."), name, max: most)

  @doc "What a needed argument `name` that is not there is told."
  @spec missing(String.t()) :: String.t()
  def missing(name), do: sentence(gettext_noop("{$label} is required."), name)

  defp bounded(name, value, %{"minimum" => least})
       when is_number(value) and is_number(least) and value < least,
       do: {:error, name, beyond(:minimum, name, least)}

  defp bounded(name, value, %{"maximum" => most})
       when is_number(value) and is_number(most) and value > most,
       do: {:error, name, beyond(:maximum, name, most)}

  defp bounded(name, value, _schema), do: {:ok, name, value}

  @doc "What an argument `name` that is none of the JSON `kinds` is told: that it must be text, a number, a list."
  @spec expected([String.t()], String.t()) :: String.t()
  def expected(kinds, name)

  def expected(["string"], name), do: sentence(gettext_noop("{$label} must be text."), name)

  def expected(["integer"], name),
    do: sentence(gettext_noop("{$label} must be a whole number."), name)

  def expected(["number"], name), do: sentence(gettext_noop("{$label} must be a number."), name)

  def expected(["array"], name),
    do:
      sentence(gettext_noop("{$label} must be a list, such as {$example}."), name,
        example: ~s(["a", "b"])
      )

  def expected(["object"], name),
    do:
      sentence(gettext_noop("{$label} must be an object, such as {$example}."), name,
        example: ~s({"name": "value"})
      )

  def expected(_kinds, name),
    do: sentence(gettext_noop("{$label} is not a value this tool takes."), name)

  defp sentence(text, name, more \\ []), do: plain("default", text, [label: name] ++ more)

  defp written(value) when is_binary(value), do: value
  defp written(value), do: JSON.encode!(value)
end
