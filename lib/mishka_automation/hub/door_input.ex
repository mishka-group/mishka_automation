# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.DoorInput do
  @moduledoc """
  The arguments of the hub's fixed tools (`MishkaAutomation.HubDoor`), checked before the tool
  runs, so a key it does not take, a wrong type or an over-long text is refused with one
  sentence and nothing runs:

  | Tool | Takes |
  |---|---|
  | `find_tools` | `text`: up to #{200} letters |
  | `describe_tool` | `name` (required): up to #{200} letters |
  | `call_tool` | `name` (required): up to #{200} letters; `arguments`: an object, at most #{1024} KiB and #{32} levels deep; `key`: up to #{200} letters |
  | `decision_status` | `call` (required): the call's id |
  | `decision_add_line` | `call` (required): the call's id; `line` (required): up to #{500} letters |
  | `decision_take_back` | `call` (required): the call's id; `why` (required): up to #{500} letters |
  | `lua_docs` | `name` or `search`, not both: each up to #{200} letters |
  | `lua_eval` | `script` (required): up to #{20_000} letters, as a Lua step's |

  A signed-in agent sends them under `"input"`, as Ash AI's schema shows (`arranged/3`, Ash AI's
  `tool_argument_transformer`): a key beside `"input"` is refused, never dropped. An open MCP
  shows its own flat schemas (`MishkaAutomation.Hub.Protocol.Open`) and checks them with
  `check/2`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Call, Caller, Error, Strict}
  alias MishkaAutomation.Hub.Strict.Refused

  defmodule Find do
    @moduledoc "The arguments of `find_tools`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :text, String.t(), derives: "validate(optional=[string, max_len=200])"
    end
  end

  defmodule Describe do
    @moduledoc "The arguments of `describe_tool`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :name, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"
    end
  end

  defmodule CallTool do
    @moduledoc "The arguments of `call_tool`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

    guardedstruct authorized_fields: true do
      field :name, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"
      dynamic_field :arguments, derives: "validate(map, tool_input)"
      field :key, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    end
  end

  defmodule Status do
    @moduledoc "The arguments of `decision_status`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :call, String.t(), enforce: true, derives: "validate(string, uuid)"
    end
  end

  defmodule AddLine do
    @moduledoc "The arguments of `decision_add_line`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :call, String.t(), enforce: true, derives: "validate(string, uuid)"

      field :line, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)"
    end
  end

  defmodule TakeBack do
    @moduledoc "The arguments of `decision_take_back`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :call, String.t(), enforce: true, derives: "validate(string, uuid)"

      field :why, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)"
    end
  end

  defmodule LuaDocs do
    @moduledoc "The arguments of `lua_docs`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext
    import MishkaCmsCore.Localized, only: [plain: 3]

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :one_mode} do
      field :name, String.t(), derives: "validate(optional=[string, max_len=200])"
      field :search, String.t(), derives: "validate(optional=[string, max_len=200])"
    end

    @doc false
    def one_mode(%{name: name, search: search})
        when is_binary(name) and name != "" and is_binary(search) and search != "",
        do:
          {:error,
           [
             %{
               field: :search,
               action: :validator,
               message:
                 plain(
                   "default",
                   gettext_noop(
                     "Send name or search, not both: search finds names, name reads one."
                   ),
                   []
                 )
             }
           ]}

    def one_mode(attrs), do: {:ok, attrs}
  end

  defmodule LuaEval do
    @moduledoc "The arguments of `lua_eval`, see `MishkaAutomation.Hub.DoorInput`."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :script, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=20000)"
    end
  end

  @shapes %{
    find_tools: Find,
    describe_tool: Describe,
    call_tool: CallTool,
    decision_status: Status,
    decision_add_line: AddLine,
    decision_take_back: TakeBack,
    lua_docs: LuaDocs,
    lua_eval: LuaEval
  }

  @doc """
  Ash AI's `tool_argument_transformer` for the fixed tools: `arguments` as they came when the
  tool takes them (every key under `"input"`, each one the tool's own), else `{:error, text}`,
  which Ash AI answers as a tool error (`isError: true`), its text the error table's JSON
  (`MishkaAutomation.Hub.Error`: class `invalid`, a code and the keys of each error),
  logged once as a warning, counted against the caller's calls a minute and written as a
  `refused` row that keeps the sentence and its kind (`MishkaAutomation.Hub.Call.refused_input/4`). A tool
  that is not a fixed one is not checked here.

      DoorInput.arranged(find_tools, %{"input" => %{"text" => "posts"}}, context)
      #=> {:ok, %{"input" => %{"text" => "posts"}}}

      DoorInput.arranged(find_tools, %{"text" => "posts"}, context)
      #=> {:error, ~s({"class":"invalid","errors":[{"code":"unknown_key","fields":["text"],...}]})}
  """
  @spec arranged(struct(), map(), map()) :: {:ok, map()} | {:error, String.t()}
  def arranged(%{action: %{name: name}}, arguments, context) when is_map_key(@shapes, name) do
    with :ok <- wrapped(arguments),
         :ok <- check(name, Map.get(arguments, "input") || %{}, "input") do
      {:ok, arguments}
    else
      {:error, kind, refused} -> refused(Atom.to_string(name), kind, refused, context)
    end
  end

  def arranged(_tool, arguments, _context), do: {:ok, arguments}

  defp refused(tool, kind, %Refused{sentence: sentence} = refused, context) do
    Strict.warn(tool, sentence, facts(context))
    logged(context, tool, kind, sentence)
    {:error, refused |> Refused.table_of() |> Error.text()}
  end

  @doc """
  Checks `input`, the arguments of the fixed tool `name` (`:find_tools`…), under `where` (the
  path the sentence names a key by, `""` for none): `:ok` or `{:error, kind, refused}`, the
  kind what it did wrong (`MishkaAutomation.Hub.Strict.kind/2`) and the refusal with its error
  table and sentence (`MishkaAutomation.Hub.Strict.Refused`). No query.
  """
  @spec check(atom(), term(), String.t()) :: :ok | {:error, Strict.kind(), Refused.t()}
  def check(name, input, where \\ "")

  def check(name, %{} = input, where) when is_map_key(@shapes, name),
    do: @shapes |> Map.fetch!(name) |> built(input, where)

  def check(name, _not_an_object, where) when is_map_key(@shapes, name),
    do: {:error, :value, not_object(where)}

  defp built(shape, input, where) do
    case shape.builder(input) do
      {:ok, _built} ->
        :ok

      {:error, errors} ->
        {:error, Strict.kind(shape, errors), Refused.input(shape, errors, where)}
    end
  end

  defp wrapped(arguments) when is_map(arguments) do
    case arguments |> Map.keys() |> Enum.reject(&(&1 == "input")) do
      [] -> :ok
      beside -> {:error, :unknown, refusal("unknown_key", beside(beside), beside)}
    end
  end

  defp wrapped(_arguments), do: {:error, :value, not_object("arguments")}

  defp not_object(key),
    do:
      refusal(
        "invalid_value",
        plain("default", gettext_noop("{$key} is a JSON object."), key: key),
        [key]
      )

  defp refusal(code, sentence, fields),
    do:
      Refused.table(%{
        "class" => "invalid",
        "errors" => [%{"code" => code, "fields" => fields, "message" => sentence}]
      })

  @doc """
  The sentence for `keys` a call sent beside `"input"`, where the tool takes none:
  "status was sent beside input. Put every argument inside input."
  """
  @spec beside([String.t()]) :: String.t()
  def beside(keys),
    do:
      plain(
        "default",
        gettext_noop("{$keys} was sent beside input. Put every argument inside input."),
        keys: Strict.names(keys)
      )

  defp logged(%{context: %{hub_caller: %Caller{} = caller}}, name, kind, sentence),
    do: Call.refused_input(caller, name, kind, sentence)

  defp logged(_context, _name, _kind, _sentence), do: :ok

  defp facts(context) do
    case context[:context] do
      %{hub_caller: %{site_id: site_id, group: group}} -> %{site_id: site_id, group: group}
      _none -> %{}
    end
  end
end
