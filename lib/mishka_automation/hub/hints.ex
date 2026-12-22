# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Hints do
  @moduledoc """
  What `describe_tool` and `lua_docs` say of a tool beside its input schema
  (`MishkaAutomation.Hub.Tool.schema/1`, whose inputs carry their bounds, patterns, defaults and
  what a save does to them, `MishkaAutomation.Hub.Limits`), so an agent sends a call that passes
  the first time. Read from the compiled resource and the schema: no query.

    * `"rules"`: the sentences of the action's own validations and of the resource's for its
      kind, the ones a schema word cannot say (a rule over two fields, a time that must be ahead):
      each validation's `message`, translated. A length, a choice or a pattern is in the schema,
      so its validation is left out; a message with a placeholder too. At most #{5}.
    * `"example"`: one call the schema takes: each required argument (and when the input
      requires none, one of its fields, so its shape shows) with its default, its first choice or
      a value of its type and bounds. An id is `"<id from a read>"`: read one first. A tool that
      names its own `example` (`MishkaAutomation.Hub.Tool`) shows that one.

  Either is left out when it is empty, so a tool with neither answers as before.

      Hints.put(%{"name" => "core:redirect:create"}, tool, Tool.schema(tool))
      #=> %{"name" => ..., "example" => %{"input" => %{"from_path" => "/old-page"}}}
  """

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Validation
  alias MishkaAutomation.Hub.{Limits, Tool}

  @most_rules 5
  @said_by_schema [Validation.StringLength, Validation.OneOf, Validation.Match]
  @id "<id from a read>"
  @unmatched "<text matching pattern>"

  @doc ~S|`answer` with the `"rules"` and `"example"` of `tool`, whose input schema is `schema`.|
  @spec put(map(), Tool.t(), map()) :: map()
  def put(answer, %Tool{} = tool, schema) when is_map(answer) and is_map(schema) do
    answer
    |> said("rules", rules(tool.resource, tool.action || tool.master_action))
    |> said("example", own(tool.example) || example(schema))
  end

  # A tool's own example with string keys, as a call sends it (its struct keeps atom keys).
  defp own(nil), do: nil
  defp own(example), do: example |> JSON.encode!() |> JSON.decode!()

  defp said(answer, _key, empty) when empty in [[], %{}], do: answer
  defp said(answer, key, value), do: Map.put(answer, key, value)

  @doc """
  The rules of `action` of `resource` a schema cannot say (see the moduledoc), translated;
  `[]` for a tool with no resource.
  """
  @spec rules(module() | nil, atom() | nil) :: [String.t()]
  def rules(resource, action)
      when is_atom(resource) and not is_nil(resource) and is_atom(action) do
    case Ash.Resource.Info.resource?(resource) and Ash.Resource.Info.action(resource, action) do
      %{type: type} = found ->
        inputs = inputs(resource, found)

        found
        |> Map.get(:changes, [])
        |> Enum.filter(&match?(%Validation{}, &1))
        |> Enum.concat(Ash.Resource.Info.validations(resource, type))
        |> Enum.reject(&(&1.module in @said_by_schema))
        |> Enum.flat_map(&validation(&1, inputs))
        |> then(&(checks(resource, inputs) ++ &1))
        |> Enum.uniq_by(fn {field, sentence} -> field || sentence end)
        |> Enum.take(@most_rules)
        |> Enum.map(&elem(&1, 1))

      _none ->
        []
    end
  end

  def rules(_resource, _action), do: []

  defp inputs(resource, action) do
    accepted =
      for name <- Map.get(action, :accept, []) || [],
          Ash.Resource.Info.attribute(resource, name),
          do: name

    MapSet.new(accepted ++ Enum.map(action.arguments, & &1.name))
  end

  # A validation's own sentence, named by its field when it checks one the call sends, so one
  # rule a field is said.
  defp validation(%Validation{message: message, opts: opts}, inputs) do
    case {said(message), Keyword.get(opts || [], :attribute)} do
      {nil, _field} -> []
      {sentence, field} -> [fielded(sentence, field, inputs)]
    end
  end

  # A database check over more than one column or the clock (a `NULL` or `now()` test), on a
  # field the call sends: a length, a range or a choice is in the schema already.
  defp checks(resource, inputs) do
    case Ash.DataLayer.data_layer(resource) do
      AshPostgres.DataLayer ->
        for %{attribute: attribute, check: check, message: message} <-
              AshPostgres.DataLayer.Info.check_constraints(resource),
            fields = List.wrap(attribute),
            Enum.any?(fields, &MapSet.member?(inputs, &1)),
            is_binary(check) and Regex.match?(~r/\bNULL\b|\bnow\(|clock_timestamp/i, check),
            sentence = said(message),
            not is_nil(sentence),
            do: fielded(sentence, hd(fields), inputs)

      _other ->
        []
    end
  end

  defp said(message) when is_binary(message) and message != "" do
    case String.contains?(message, ["%{", "{$"]) do
      true -> nil
      false -> plain("errors", message, [])
    end
  end

  defp said(_message), do: nil

  # `{field, sentence}`: one rule a field, the database's first (it holds on every write).
  defp fielded(sentence, field, inputs) when is_atom(field) and not is_nil(field) do
    case MapSet.member?(inputs, field) do
      true -> {field, "#{field}: #{sentence}"}
      false -> {nil, sentence}
    end
  end

  defp fielded(sentence, _field, _inputs), do: {nil, sentence}

  @doc """
  One call `schema` (an input schema `MishkaAutomation.Hub.Tool.schema/1` built) takes, see the
  moduledoc; `%{}` when it requires nothing and has no input.
  """
  @spec example(map()) :: map()
  def example(%{"properties" => %{} = properties} = schema) do
    required = Map.get(schema, "required", [])

    properties
    |> Map.take(Enum.uniq(required ++ shown_input(properties)))
    |> Map.new(fn {name, property} -> {name, sample(name, property)} end)
  end

  def example(_schema), do: %{}

  defp shown_input(%{"input" => %{"properties" => %{} = inputs}}) when map_size(inputs) > 0,
    do: ["input"]

  defp shown_input(_properties), do: []

  defp object(%{"properties" => %{} = properties} = object) do
    names =
      case Map.get(object, "required", []) do
        [] -> properties |> first_field() |> List.wrap()
        required -> required
      end

    properties
    |> Map.take(names)
    |> Map.new(fn {name, property} -> {name, sample(name, property)} end)
  end

  defp object(_object), do: %{}

  # A field an agent most often starts with, else the first by name, else none.
  defp first_field(properties) when map_size(properties) == 0, do: nil

  defp first_field(properties),
    do:
      Enum.find(["title", "name"], &Map.has_key?(properties, &1)) ||
        properties |> Map.keys() |> Enum.min()

  defp sample(_name, %{"default" => value}), do: value
  defp sample(_name, %{"enum" => [first | _more]}), do: first
  defp sample(_name, %{"anyOf" => [first | _more]}), do: sample(nil, first)
  defp sample(_name, %{"oneOf" => [first | _more]}), do: sample(nil, first)
  defp sample(_name, %{"properties" => %{}} = property), do: object(property)
  defp sample(_name, %{"type" => "object"}), do: %{}
  defp sample(_name, %{"type" => "boolean"}), do: false

  defp sample(_name, %{"type" => type} = property) when type in ["integer", "number"],
    do: number(property)

  defp sample(_name, %{"type" => "array"} = property) do
    case {Map.get(property, "minItems", 0), Map.get(property, "items")} do
      {0, _items} -> []
      {_least, %{} = items} -> [sample(nil, items)]
      _other -> []
    end
  end

  defp sample(name, %{"type" => "string"} = property), do: text(name, property)

  defp sample(name, %{"type" => [type | _more]} = property),
    do: sample(name, %{property | "type" => type})

  defp sample(_name, _property), do: nil

  defp number(property) do
    least = Map.get(property, "minimum", 1)

    property
    |> Map.get("maximum", least)
    |> min(max(least, 1))
  end

  defp text(_name, %{"format" => "uuid"}), do: @id
  defp text(_name, %{"format" => "date"}), do: "2026-01-31"
  defp text(_name, %{"format" => "uri"}), do: "https://example.com"
  defp text(_name, %{"format" => "email"}), do: "name@example.com"

  defp text(_name, %{"format" => "date-time"} = property) do
    case future?(property) do
      true -> "2030-01-31T09:00:00Z"
      false -> "2026-01-31T09:00:00Z"
    end
  end

  defp text(name, %{"pattern" => pattern} = property), do: matching(name, pattern, property)
  defp text(name, property), do: name |> plain_text(property) |> fitted(property)

  defp future?(property),
    do: String.contains?(Map.get(property, "description", ""), Limits.note(:future_datetime))

  defp plain_text(name, property) do
    said = Map.get(property, "description", "")

    cond do
      String.contains?(said, "URL-safe") -> "my-first-post"
      String.contains?(said, "only allowed HTML") -> "<p>Hello.</p>"
      true -> named(name)
    end
  end

  defp named("slug"), do: "my-first-post"
  defp named("path"), do: "/example-page"
  defp named(name) when not is_binary(name), do: "text"

  defp named(name) do
    cond do
      String.ends_with?(name, "_path") -> "/example-page"
      String.ends_with?(name, "url") -> "https://example.com"
      String.ends_with?(name, "email") -> "name@example.com"
      true -> "A " <> String.replace(name, "_", " ")
    end
  end

  defp fitted(text, property) do
    least = Map.get(property, "minLength", 0)
    most = Map.get(property, "maxLength")

    text
    |> String.pad_trailing(least, ".")
    |> then(&if(is_integer(most), do: String.slice(&1, 0, most), else: &1))
  end

  # A value the pattern takes: the first of an alternation (`^(manual|schedule)$`), else a few
  # common shapes, else a sentence an agent reads as "fill this in".
  # The pattern is from the schema of a tool of this hub, written in code, never from a caller.
  # sobelow_skip ["DOS.Regex"]
  defp matching(name, pattern, property) do
    case Regex.compile(pattern) do
      {:ok, regex} ->
        [alternative(pattern), name, "example", "a", "/example", "example_name", "1.0.0"]
        |> Enum.filter(&is_binary/1)
        |> Enum.map(&fitted(&1, property))
        |> Enum.find(@unmatched, &Regex.match?(regex, &1))

      {:error, _reason} ->
        @unmatched
    end
  end

  defp alternative(pattern) do
    case Regex.run(~r/^\^\(\??:?([^|()\\\[\]]+)\|/, pattern) do
      [_whole, first] -> first
      nil -> nil
    end
  end
end
