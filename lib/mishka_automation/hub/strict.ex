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
  `sentence/3` says of the errors, so nothing is dropped without a word.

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
  One short sentence for guarded_struct's `errors` of a request built with `shape` (the
  guarded_struct module, nil for none), naming every key it refused, each under `where`
  (`"params"` reads `params.clientInfo.name`). Unknown keys come first, then missing ones, then
  a wrong value, said by the rule it broke and the field's type, read from the field's own
  `derives` in `shape` (`GuardedStruct.Info.field/2`): a number says its range ("limit must be
  a whole number from 0 to 10000."), a text its length ("input.name is at most 200 letters."),
  a list how many it holds ("sort holds at most 20 items."). A `validator:`'s own message is
  said as it is. A nested error list (`%{field:, errors:, shape:}`) is read with its own
  `shape`. At most #{10} names, each cut to #{64} letters, with no control letters, so the
  sentence is safe to answer and to log.

      Strict.sentence(nil, [%{field: "status", action: :authorized_fields}])
      #=> "status is not taken here."

      Strict.sentence(Tool.Options, [%{field: :limit, action: :max_len}])
      #=> "limit must be a whole number from 0 to 10000."
  """
  @spec sentence(module() | nil, [map()], String.t()) :: String.t()
  def sentence(shape, errors, where \\ "") when is_list(errors) do
    flat = flattened(errors, where, shape)

    [
      flat |> keys(:authorized_fields) |> keyed(gettext_noop("{$keys} is not taken here.")),
      flat |> keys(:required_fields) |> keyed(gettext_noop("{$keys} is missing."))
      | flat
        |> Enum.reject(&(elem(&1, 1) in [:authorized_fields, :required_fields]))
        |> Enum.uniq_by(&elem(&1, 0))
        |> Enum.take(@names)
        |> Enum.map(&wrong/1)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp keys(flat, action), do: for({key, ^action, _said, _rules} <- flat, do: key)

  @doc """
  guarded_struct's `errors` of `shape` as the error table holds them
  (`MishkaAutomation.Hub.Error.input/3`), in the order `sentence/3` says them: each
  `{code, keys, sentence}`, the keys it refused under `where` with one sentence. Unknown keys are
  `unknown_key`, missing ones `required`; a wrong value is `too_long` or `too_short` (a text or
  a list over its bound, or a map too big), `out_of_range` (a number) or `invalid_value`.

      Strict.errors(nil, [%{field: "status", action: :authorized_fields}])
      #=> [{"unknown_key", ["status"], "status is not taken here."}]
  """
  @spec errors(module() | nil, [map()], String.t()) :: [{String.t(), [String.t()], String.t()}]
  def errors(shape, errors, where \\ "") when is_list(errors) do
    flat = flattened(errors, where, shape)

    [
      {"unknown_key", keys(flat, :authorized_fields), gettext_noop("{$keys} is not taken here.")},
      {"required", keys(flat, :required_fields), gettext_noop("{$keys} is missing.")}
    ]
    |> Enum.flat_map(fn
      {_code, [], _message} -> []
      {code, keys, message} -> [{code, Enum.uniq(keys), keyed(keys, message)}]
    end)
    |> Kernel.++(
      flat
      |> Enum.reject(&(elem(&1, 1) in [:authorized_fields, :required_fields]))
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.take(@names)
      |> Enum.map(&{wrong_code(&1), [elem(&1, 0)], wrong(&1)})
    )
  end

  defp wrong_code({_key, action, _said, _rules}) when is_map_key(@bounds, action), do: "too_long"

  defp wrong_code({_key, action, _said, rules}) when action in [:integer, :min_len, :max_len] do
    case {rules(rules), action} do
      {{:number, _least, _most}, _action} -> "out_of_range"
      {_text_or_list, :max_len} -> "too_long"
      {_text_or_list, :min_len} -> "too_short"
      _other -> "invalid_value"
    end
  end

  defp wrong_code(_value), do: "invalid_value"

  @typedoc "What a refused input did wrong, see `kind/2`."
  @type kind :: :unknown | :value | :long

  @doc """
  What guarded_struct's `errors` of a request built with `shape` did wrong, in the order
  `sentence/3` says it: `:unknown` when it sent a key the shape does not take; else `:long` when
  the first wrong value is over a text's letters, a list's items or an open object's size or
  depth; else `:value` (missing, out of range or of the wrong type). A refused call keeps it
  beside its sentence (`MishkaAutomation.HubCall.said/2`), so the call log names it in a word.

      Strict.kind(nil, [%{field: "status", action: :authorized_fields}])
      #=> :unknown

      Strict.kind(Tool.Options, [%{field: :limit, action: :max_len}])
      #=> :value
  """
  @spec kind(module() | nil, [map()]) :: kind()
  def kind(shape, errors) when is_list(errors) do
    flat = flattened(errors, "", shape)
    actions = Enum.map(flat, &elem(&1, 1))

    cond do
      :authorized_fields in actions -> :unknown
      :required_fields in actions -> :value
      true -> flat |> List.first() |> wrong_kind()
    end
  end

  @doc """
  `{:invalid, kind, sentence}` of guarded_struct's `errors` of `shape`, `kind/2` and
  `sentence/3` in one: how a tool's refused options answer.
  """
  @spec invalid(module() | nil, [map()]) :: {:invalid, kind(), String.t()}
  def invalid(shape, errors), do: {:invalid, kind(shape, errors), sentence(shape, errors)}

  defp wrong_kind({_key, action, _said, _rules}) when is_map_key(@bounds, action), do: :long

  defp wrong_kind({_key, :max_len, _said, rules}) do
    case rules(rules) do
      {:number, _least, _most} -> :value
      _text_or_list -> :long
    end
  end

  defp wrong_kind(_value), do: :value

  defp keyed([], _message), do: nil
  defp keyed(keys, message), do: plain("default", message, keys: names(keys))

  defp flattened(errors, where, shape) do
    Enum.flat_map(errors, fn
      %{field: field, errors: [_ | _] = inner} = error ->
        flattened(inner, path(where, field), error[:shape])

      %{field: field, action: action} = error ->
        [{path(where, field), action, error[:message], {shape, field}}]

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

  @doc """
  `keys` as one sentence names them: each one `name/1`, at most #{10}, joined by commas.
  """
  @spec names([term()]) :: String.t()
  def names(keys),
    do: keys |> Enum.map(&name/1) |> Enum.uniq() |> Enum.take(@names) |> Enum.join(", ")

  defp wrong({key, action, _said, _rules}) when is_map_key(@bounds, action) do
    {bytes, levels} = Map.fetch!(@bounds, action)

    plain(
      "default",
      gettext_noop("{$key} is too big: at most {$kib} KiB and {$levels} levels deep."),
      key: key,
      kib: Integer.to_string(div(bytes, 1024)),
      levels: Integer.to_string(levels)
    )
  end

  defp wrong({_key, :validator, said, _rules}) when is_binary(said), do: said

  defp wrong({key, action, _said, rules}) when action in [:integer, :min_len, :max_len] do
    {message, bindings} = bounded(action, rules(rules))
    plain("default", message, [{:key, key} | bindings])
  end

  defp wrong({key, :either, _said, rules}) do
    case rules |> rules() |> elem(0) do
      {:either, types} when types != [] ->
        plain("default", gettext_noop("{$key} is {$types}."),
          key: key,
          types: Enum.map_join(types, plain("default", gettext_noop(" or "), []), &type/1)
        )

      _other ->
        plain("default", rule(:either), key: key)
    end
  end

  defp wrong({key, action, _said, _rules}), do: plain("default", rule(action), key: key)

  defp type(:map), do: plain("default", gettext_noop("a JSON object"), [])
  defp type(:list), do: plain("default", gettext_noop("a list"), [])
  defp type(:string), do: plain("default", gettext_noop("text"), [])
  defp type(:integer), do: plain("default", gettext_noop("a whole number"), [])
  defp type(:boolean), do: plain("default", gettext_noop("true or false"), [])
  defp type(other), do: name(other)

  # A number is said with its range whatever it broke; a text or a list by the bound it passed.
  defp bounded(_action, {:number, least, most}) when is_integer(least) and is_integer(most),
    do:
      {gettext_noop("{$key} must be a whole number from {$least} to {$most}."),
       least: Integer.to_string(least), most: Integer.to_string(most)}

  defp bounded(_action, {:number, nil, most}) when is_integer(most),
    do:
      {gettext_noop("{$key} must be a whole number up to {$most}."),
       most: Integer.to_string(most)}

  defp bounded(_action, {:number, least, nil}) when is_integer(least),
    do:
      {gettext_noop("{$key} must be a whole number of at least {$least}."),
       least: Integer.to_string(least)}

  defp bounded(:max_len, {:text, _least, most}) when is_integer(most),
    do: {gettext_noop("{$key} is at most {$most} letters."), most: Integer.to_string(most)}

  defp bounded(:min_len, {:text, least, _most}) when is_integer(least),
    do: {gettext_noop("{$key} is at least {$least} letters."), least: Integer.to_string(least)}

  defp bounded(:max_len, {:list, _least, most}) when is_integer(most),
    do: {gettext_noop("{$key} holds at most {$most} items."), most: Integer.to_string(most)}

  defp bounded(:min_len, {:list, least, _most}) when is_integer(least),
    do: {gettext_noop("{$key} holds at least {$least} items."), least: Integer.to_string(least)}

  defp bounded(:max_len, {_kind, _least, _most}), do: {gettext_noop("{$key} is too long."), []}
  defp bounded(:min_len, {_kind, _least, _most}), do: {gettext_noop("{$key} is too short."), []}
  defp bounded(:integer, {_kind, _least, _most}), do: {rule(:integer), []}

  # The type and the bounds a field declares in its `derives` (inside `optional=[...]` too);
  # a list checked item by item (`each=[...]`) has two bounds, so it is said without one.
  defp rules({shape, field}) when is_atom(shape) and not is_nil(shape) and is_atom(field) do
    case GuardedStruct.Info.field(shape, field) do
      %{__derive_ops__: %{validate: ops}} when is_list(ops) ->
        declared(Enum.flat_map(ops, &ops/1))

      _none ->
        {nil, nil, nil}
    end
  end

  defp rules(_unknown), do: {nil, nil, nil}

  defp ops(%{optional: inner}) when is_list(inner), do: Enum.flat_map(inner, &ops/1)
  defp ops(%{either: types}) when is_list(types), do: [{:either, Enum.filter(types, &is_atom/1)}]
  defp ops(%{} = other), do: Map.keys(other)
  defp ops(op), do: [op]

  defp declared(ops), do: {kind_of(ops), bound(ops, :min_len), bound(ops, :max_len)}

  defp kind_of(ops) do
    cond do
      either = Enum.find(ops, &match?({:either, _types}, &1)) -> either
      :each in ops -> nil
      :integer in ops -> :number
      :string in ops -> :text
      :list in ops -> :list
      true -> nil
    end
  end

  defp bound(ops, op),
    do:
      Enum.find_value(ops, fn
        {^op, n} when is_integer(n) -> n
        _op -> nil
      end)

  defp rule(:string), do: gettext_noop("{$key} is text.")
  defp rule(:integer), do: gettext_noop("{$key} is a whole number.")
  defp rule(:boolean), do: gettext_noop("{$key} is true or false.")
  defp rule(:map), do: gettext_noop("{$key} is a JSON object.")
  defp rule(:list), do: gettext_noop("{$key} is a list.")
  defp rule(:not_empty), do: gettext_noop("{$key} is empty.")
  defp rule(:uuid), do: gettext_noop("{$key} is an id the hub gave (a UUID).")

  defp rule(:either), do: gettext_noop("{$key} is not of a type taken here.")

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
