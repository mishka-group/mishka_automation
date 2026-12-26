# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.Arguments do
  @moduledoc """
  Whether the arguments of a call are ones the outside server's tool takes, by the JSON Schema the
  server gave (`JSV`), asked before a person is: a call the server would certainly refuse never
  becomes a card (ADR 0083).

  `refusal/3` names each argument that is missing, not taken or of the wrong kind, and what the tool
  takes, so an agent sends it right at once. The server's own words, such as a pattern, are not in it.

    * An optional argument sent as null is one left out, as an API's call sends it.
    * A schema that is not a well-formed JSON Schema still names what the tool needs and takes, so the
      call is held to those names alone; the server judges the rest.
    * No name in a schema is fetched, called or made an atom, and a pattern that takes too long to
      match says nothing.

  No query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Error, Strict, Tool}
  alias MishkaAutomation.Hub.Page.ToolInputs
  alias MishkaAutomation.Shapes

  @most 10
  # Read as the newest draft, unless it names the one other draft that means something else.
  @draft_7 ["http://json-schema.org/draft-07/schema#", "http://json-schema.org/draft-07/schema"]

  @doc """
  What `tool` refuses of `args`, as the door's refusal, or nil. With `loose: true` a plain value
  written as a text, such as `"5"` for a number, is left to the server: a step of a workflow hands on
  what a form or an address gave it.

      Arguments.refusal(tool, %{"body" => %{"sku" => "a-1"}})
      #=> {:invalid, :unknown, %{"class" => "invalid", "errors" => [
      #     %{"code" => "required", "fields" => ["sku"], "message" => "sku is required. This tool takes: sku."}, …]}}
  """
  @spec refusal(Tool.t(), map(), keyword()) :: {:invalid, Strict.kind(), Error.t()} | nil
  def refusal(tool, args, opts \\ [])

  def refusal(%Tool{server_id: id, input_schema: %{} = schema}, args, opts) when is_binary(id) do
    schema = Shapes.to_data(schema)
    args = args |> Shapes.to_data() |> given(schema["required"])

    with {:error, %{errors: errors}} <- checked(schema, args),
         [_one | _more] = wrong <- wrong(errors, opts[:loose] == true) do
      kind = if Enum.any?(wrong, &(elem(&1, 0) == "unknown_key")), do: :unknown, else: :value
      {:invalid, kind, wrong |> takes(schema) |> Error.invalid()}
    else
      _taken_or_not_known -> nil
    end
  end

  def refusal(_own_tool, _args, _opts), do: nil

  defp given(args, required),
    do:
      Map.reject(args, fn {name, value} -> is_nil(value) and name not in List.wrap(required) end)

  defp checked(schema, args) do
    with :no_schema <- validated(schema, args), do: schema |> names_alone() |> validated(args)
  end

  # The library raises on some schemas that are none (`"enum": 3`), as it reads them or as it
  # validates, and an outside server may send any.
  defp validated(schema, args) do
    case JSV.build(drafted(schema), atoms: false, warnings: :silence) do
      {:ok, root} -> JSV.validate(args, root, cast: false)
      {:error, _no_schema} -> :no_schema
    end
  rescue
    _no_schema -> :no_schema
  end

  defp drafted(%{"$schema" => draft} = schema) when draft in @draft_7, do: schema
  defp drafted(schema), do: Map.delete(schema, "$schema")

  defp names_alone(schema) do
    names = if is_map(schema["properties"]), do: Map.keys(schema["properties"]), else: []

    %{
      "type" => "object",
      "properties" => Map.new(names, &{&1, true}),
      "required" => for(name <- List.wrap(schema["required"]), is_binary(name), do: name),
      "additionalProperties" => schema["additionalProperties"] != false
    }
  end

  # One entry for each argument that is wrong, in the order a person reads them: what is missing, what
  # is not taken, then the values. An error that only points at one inside it carries a level.
  defp wrong(errors, loose?) do
    errors
    |> Enum.reject(&(Keyword.has_key?(&1.args, :level) or (loose? and plain?(&1))))
    |> Enum.flat_map(&said(kind(&1), &1.args, path(&1.data_path)))
    |> Enum.uniq()
    |> Enum.sort_by(fn {code, _sentence, _fields} ->
      code != "required" and code != "unknown_key"
    end)
    |> Enum.take(@most)
  end

  # A null where a value is needed is one that is missing.
  defp kind(%{kind: :type, data: nil}), do: :missing
  defp kind(%{kind: kind}), do: kind

  defp said(:missing, _args, path) when path != "",
    do: [{"required", ToolInputs.missing(path), [path]}]

  defp said(:required, args, path),
    do:
      for(
        name <- args[:required],
        said = named(path, name),
        do: {"required", ToolInputs.missing(said), [said]}
      )

  defp said(:boolean_schema, _args, path) when path != "",
    do: [
      {"unknown_key", plain("default", gettext_noop("{$keys} is not taken here."), keys: path),
       [path]}
    ]

  defp said(:type, args, path) when path != "",
    do: [
      {"invalid_value",
       args[:type] |> List.wrap() |> Enum.map(&to_string/1) |> ToolInputs.expected(path), [path]}
    ]

  defp said(side, args, path) when side in [:minimum, :maximum],
    do: [{"out_of_range", ToolInputs.beyond(side, path, args[:n]), [path]}]

  defp said(:indeterminate_pattern, _args, _path), do: []
  defp said(_other, _args, ""), do: []
  defp said(_other, _args, path), do: [{"invalid_value", ToolInputs.expected([], path), [path]}]

  # Where the value stands, from the top: `address.city`, `lines.0`. The names are the caller's.
  defp path(steps),
    do: steps |> Enum.reverse() |> Enum.map_join(".", &(&1 |> to_string() |> Strict.name()))

  defp named("", name), do: Strict.name(name)
  defp named(path, name), do: path <> "." <> Strict.name(name)

  # A text that reads as the plain value the schema wants, or a plain value where it wants a text.
  defp plain?(%{kind: :type, data: data, args: args}),
    do: args[:type] |> List.wrap() |> Enum.any?(&reads_as?(&1, data))

  defp plain?(_other), do: false

  defp reads_as?(:string, data), do: is_number(data) or is_boolean(data)
  defp reads_as?(:boolean, data), do: data in ["true", "false"]

  defp reads_as?(:integer, data),
    do: is_binary(data) and match?({_whole, ""}, Integer.parse(data))

  defp reads_as?(:number, data), do: is_binary(data) and match?({_number, ""}, Float.parse(data))
  defp reads_as?(_kind, _data), do: false

  # What a call of the tool sends, said once, beside the first name that is missing or not taken.
  defp takes([{code, said, fields} | more], %{"properties" => %{} = properties} = schema)
       when code in ["required", "unknown_key"] and properties != %{} do
    needed = for name <- List.wrap(schema["required"]), is_map_key(properties, name), do: name
    names = needed ++ Enum.sort(Map.keys(properties) -- needed)

    takes =
      plain("default", gettext_noop("This tool takes: {$names}."), names: Strict.names(names))

    [{code, said <> " " <> takes, fields} | more]
  end

  defp takes(wrong, _schema), do: wrong
end
