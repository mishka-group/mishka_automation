# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Strict do
  @moduledoc """
  How the MCP hub refuses outside input: the derive ops every shape of a request uses, and the
  one sentence a refusal is said in. Every door that reads a request from outside (the JSON-RPC
  message, `MishkaAutomation.Hub.Message`; the fixed tools' arguments,
  `MishkaAutomation.Hub.DoorInput`; a tool's options, `MishkaAutomation.Hub.Tool`; the OAuth
  endpoints, `MishkaAutomation.Hub.OAuth.Request`; an outside server's tools,
  `MishkaAutomation.Hub.Servers.Definition`) builds a guarded_struct of it and answers what
  `sentence/1` says of the errors, so nothing is dropped without a word.

  ## The derive ops

  guarded_struct checks a value's type and length; these ops bound how big and how deep a value
  may be, for the objects a spec leaves open (a client's `capabilities`, `_meta`, a tool's
  arguments), so one huge or deeply nested body cannot make the server work hard:

  | Op | A map at most | Levels deep at most |
  |---|---|---|
  | `open_object` | #{16} KiB | #{8} |
  | `schema_object` | #{64} KiB | #{16} |
  | `tool_input` | #{1024} KiB | #{32} |

  The size is the value's external term size (`:erlang.external_size/1`, close to its JSON),
  read before the depth, so the walk that counts the depth never passes a big value.

      use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

      guardedstruct authorized_fields: true do
        dynamic_field :capabilities, derives: "validate(map, open_object)"
      end
  """

  use GuardedStruct.Derive.Extension
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  @bounds %{
    open_object: {16 * 1024, 8},
    schema_object: {64 * 1024, 16},
    tool_input: {1024 * 1024, 32}
  }

  @names 10
  @longest_name 64

  derives do
    validator :open_object, fn input ->
      __MODULE__.within?(input, :open_object)
    end

    validator :schema_object, fn input ->
      __MODULE__.within?(input, :schema_object)
    end

    validator :tool_input, fn input -> __MODULE__.within?(input, :tool_input) end
  end

  @doc "Whether `value` fits the bound `kind`, see the moduledoc. No query."
  @spec within?(term(), :open_object | :schema_object | :tool_input) :: boolean()
  def within?(value, kind) do
    {bytes, levels} = Map.fetch!(@bounds, kind)
    :erlang.external_size(value) <= bytes and shallow?(value, levels)
  end

  @doc "The biggest map the bound `kind` takes, in bytes, and how many levels deep."
  @spec bound(:open_object | :schema_object | :tool_input) :: {pos_integer(), pos_integer()}
  def bound(kind), do: Map.fetch!(@bounds, kind)

  defp shallow?(_value, levels) when levels < 0, do: false
  defp shallow?(%{} = map, levels), do: Enum.all?(map, fn {_k, v} -> shallow?(v, levels - 1) end)
  defp shallow?(list, levels) when is_list(list), do: Enum.all?(list, &shallow?(&1, levels - 1))
  defp shallow?(_value, _levels), do: true

  @doc """
  One short sentence for guarded_struct's `errors` of a request, naming every key it refused,
  each under `where` (`"params"` reads `params.clientInfo.name`). Unknown keys come first, then
  missing ones, then a wrong value, said by the rule it broke (`string`, `max_len`, `uuid`…); a
  `validator:`'s own message is said as it is. At most #{10} names, each cut to #{64} letters,
  with no control letters, so the sentence is safe to answer and to log.

      Strict.sentence([%{field: "status", action: :authorized_fields}], "")
      #=> "status is not taken here."
  """
  @spec sentence([map()], String.t()) :: String.t()
  def sentence(errors, where \\ "") when is_list(errors) do
    flat = flattened(errors, where)
    unknown = for {key, :authorized_fields, _said} <- flat, do: key
    missing = for {key, :required_fields, _said} <- flat, do: key

    wrong =
      for {_key, action, _said} = error <- flat,
          action not in [:authorized_fields, :required_fields],
          do: error

    [
      unknown != [] &&
        plain("default", gettext_noop("{$keys} is not taken here."), keys: names(unknown)),
      missing != [] && plain("default", gettext_noop("{$keys} is missing."), keys: names(missing))
      | wrong |> Enum.uniq_by(&elem(&1, 0)) |> Enum.take(@names) |> Enum.map(&wrong/1)
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  defp flattened(errors, where) do
    Enum.flat_map(errors, fn
      %{field: field, errors: [_ | _] = inner} ->
        flattened(inner, path(where, field))

      %{field: field, action: action} = error ->
        [{path(where, field), action, error[:message]}]

      _other ->
        []
    end)
  end

  defp path(where, :__root__), do: where
  defp path("", field), do: name(field)
  defp path(where, field), do: where <> "." <> name(field)

  @doc """
  A key or a path as it may be said and logged: text, at most #{64} letters, with any control
  letter written `?`.
  """
  @spec name(term()) :: String.t()
  def name(key) do
    key
    |> to_string()
    |> String.slice(0, @longest_name)
    |> String.replace(~r/[[:cntrl:]]/u, "?")
  end

  defp names(keys),
    do: keys |> Enum.uniq() |> Enum.take(@names) |> Enum.join(", ")

  defp wrong({key, action, _said}) when is_map_key(@bounds, action) do
    {bytes, levels} = Map.fetch!(@bounds, action)

    plain(
      "default",
      gettext_noop("{$key} is too big: at most {$kib} KiB and {$levels} levels deep."),
      key: key,
      kib: Integer.to_string(div(bytes, 1024)),
      levels: Integer.to_string(levels)
    )
  end

  defp wrong({_key, :validator, said}) when is_binary(said), do: said
  defp wrong({key, action, _said}), do: plain("default", rule(action), key: key)

  defp rule(:string), do: gettext_noop("{$key} is text.")
  defp rule(:integer), do: gettext_noop("{$key} is a whole number.")
  defp rule(:boolean), do: gettext_noop("{$key} is true or false.")
  defp rule(:map), do: gettext_noop("{$key} is a JSON object.")
  defp rule(:list), do: gettext_noop("{$key} is a list.")
  defp rule(:not_empty), do: gettext_noop("{$key} is empty.")
  defp rule(:uuid), do: gettext_noop("{$key} is an id the hub gave (a UUID).")
  defp rule(:max_len), do: gettext_noop("{$key} is too long or too large.")
  defp rule(:min_len), do: gettext_noop("{$key} is too short or too small.")

  defp rule(action) when action in [:equal, :enum],
    do: gettext_noop("{$key} is not one of the values taken.")

  defp rule(_action), do: gettext_noop("{$key} is not a value taken here.")

  @doc """
  Logs the refusal `sentence` of a request at `door` once, as a warning, with the site and the
  group when the request named them.
  """
  @spec warn(String.t(), String.t(), map()) :: :ok
  def warn(door, sentence, facts \\ %{}) do
    Logger.warning(
      "[MishkaAutomation.Hub] #{door} refused: #{sentence}",
      Map.to_list(Map.take(facts, [:site_id, :group]))
    )
  end
end
