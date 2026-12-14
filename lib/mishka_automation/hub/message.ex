# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Message do
  @moduledoc """
  One JSON-RPC message an agent sends the MCP hub, checked before any protocol reads it
  (`check/1`): the signed-in door (`MishkaAutomationWeb.Hub.HubController`, then
  `MishkaAutomation.Hub.Protocol`) and an open MCP (`MishkaAutomation.Hub.Protocol.Open`) both
  pass it, so a message the hub does not take is refused with one sentence that names what was
  wrong, and nothing is dropped in silence.

  ## What is closed and what is open

  The shapes follow the MCP schema of every revision the hub serves (2025-03-26, 2025-06-18,
  2025-11-25 and 2026-07-28, `schema.ts` in `modelcontextprotocol/modelcontextprotocol`):

  | Part | Takes | Refused |
  |---|---|---|
  | the message | `jsonrpc` (`"2.0"`), `id` (text up to #{256} letters, or a number), `method` (up to #{128} letters), `params`; a client's answer: `result` or `error` | any other key, a message with neither `method` nor `result` or `error` ("method is missing.", `-32600`), and a request whose `id` is null (`-32600`, a 400 as every other refusal here; a notification sends no `id`) |
  | `initialize` | `protocolVersion`, `capabilities`, `clientInfo` (all three required), `_meta` | any other key |
  | `ping` | `_meta` | any other key |
  | `tools/list` | `cursor` (up to #{1024} letters), `_meta` | any other key |
  | `tools/call` | `name` (required, up to #{256} letters), `arguments`, `_meta`, `task` (2025-11-25), `inputResponses` and `requestState` (2026-07-28) | any other key |

  The objects the spec leaves open pass as they came, bounded by `MishkaAutomation.Hub.Strict`
  so a huge or deep one is refused: `capabilities`, `clientInfo` (its `name` and `version` must
  be text, its other fields such as `title`, `description`, `websiteUrl` and `icons` pass) and
  `_meta` (`open_object`), and `arguments`, `inputResponses`, `task`, the `params` of every
  other method and a client's `result` or `error` (`tool_input`). Another method, a
  notification among them, is not closed here: the protocol answers it or says it is not served.

  A batch holds at most #{20} messages, each checked the same way, and only on a protocol
  before 2025-06-18, which removed batches: the `MCP-Protocol-Version` a request names (none
  reads 2025-03-26), as Ash AI's server reads it (`check/2`), so the hub refuses a newer batch
  itself, with its sentence and its warning, before a protocol reads it.

  ## The body

  `biggest/0` is the largest body a signed-in request may send, by its `content-length`
  (#{1024} KiB); an open MCP takes less (`MishkaAutomation.Hub.Protocol.Open`). The hub's own
  parser (`MishkaAutomationWeb.Hub.BodyParser`) reads no more than that, and a body that is not
  JSON is the Parse error `-32700` (`unreadable/0`).
  """

  use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.Strict

  @biggest 1024 * 1024
  @batch 20
  @unnamed "2025-03-26"
  @unbatched "2025-06-18"
  @parse_error -32_700
  @invalid_request -32_600
  @invalid_params -32_602

  defmodule Implementation do
    @moduledoc """
    The `clientInfo` of `initialize` (and `io.modelcontextprotocol/clientInfo` of a 2026-07-28
    request): its `name` and `version` are text. The spec's other fields, and any a client adds,
    pass as they came (`MishkaAutomation.Hub.Message`).
    """
    use GuardedStruct

    guardedstruct do
      field :name, String.t(),
        enforce: true,
        derives: "validate(string, max_len=256)"

      field :version, String.t(),
        enforce: true,
        derives: "validate(string, max_len=256)"

      field :title, String.t(), derives: "validate(optional=[string, max_len=256])"
      field :description, String.t(), derives: "validate(optional=[string, max_len=2000])"
      field :websiteUrl, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :icons, list(), derives: "validate(optional=[list, max_len=20])"
    end
  end

  defmodule Initialize do
    @moduledoc "The `params` of `initialize`, see `MishkaAutomation.Hub.Message`."
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

    guardedstruct authorized_fields: true do
      field :protocolVersion, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=32)"

      dynamic_field :capabilities, enforce: true, derives: "validate(map, open_object)"

      dynamic_field :clientInfo,
        enforce: true,
        derives: "validate(map, open_object)",
        validator: {MishkaAutomation.Hub.Message, :implementation}

      dynamic_field :_meta, derives: "validate(map, open_object)"
    end
  end

  defmodule Bare do
    @moduledoc "The `params` of `ping`: only `_meta`, see `MishkaAutomation.Hub.Message`."
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

    guardedstruct authorized_fields: true do
      dynamic_field :_meta, derives: "validate(map, open_object)"
    end
  end

  defmodule Listing do
    @moduledoc "The `params` of `tools/list`, see `MishkaAutomation.Hub.Message`."
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

    guardedstruct authorized_fields: true do
      field :cursor, String.t(), derives: "validate(optional=[string, max_len=1024])"

      dynamic_field :_meta, derives: "validate(map, open_object)"
    end
  end

  defmodule ToolCall do
    @moduledoc "The `params` of `tools/call`, see `MishkaAutomation.Hub.Message`."
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

    guardedstruct authorized_fields: true do
      field :name, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=256)"
      dynamic_field :arguments, derives: "validate(map, tool_input)"
      dynamic_field :_meta, derives: "validate(map, open_object)"
      dynamic_field :task, derives: "validate(map, open_object)"
      dynamic_field :inputResponses, derives: "validate(map, tool_input)"
      field :requestState, String.t(), derives: "validate(optional=[string, max_len=65536])"
    end
  end

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check_params} do
    field :jsonrpc, String.t(),
      enforce: true,
      derives: "validate(equal=String::2.0)"

    field :id, term(), validator: {__MODULE__, :id}

    field :method, String.t(), derives: "validate(optional=[string, not_empty, max_len=128])"

    dynamic_field :params,
      derives: "validate(map, tool_input)"

    dynamic_field :result, derives: "validate(map, tool_input)"
    dynamic_field :error, derives: "validate(map, tool_input)"
  end

  @doc "The largest body a signed-in request may send, in bytes."
  @spec biggest() :: pos_integer()
  def biggest, do: @biggest

  @doc """
  `body` as Plug parsed it, on the protocol `version` its request names (the
  `MCP-Protocol-Version` header, nil for none), checked (see the moduledoc): `:ok`, or `{:refused, id, code,
  sentence}` with the message's `id` when it had a readable one, so the answer can name the
  request, and the JSON-RPC error `code`: `-32602` (invalid params) when only `params` was
  wrong, else `-32600` (invalid request).

      Message.check(%{"jsonrpc" => "2.0", "id" => 1, "method" => "tools/list", "status" => "x"})
      #=> {:refused, 1, -32600, "status is not taken here."}
  """
  @spec check(term(), String.t() | nil) ::
          :ok | {:refused, String.t() | number() | nil, integer(), String.t()}
  def check(body, version \\ nil)

  def check(%{"_json" => batch}, version) when is_list(batch),
    do: batch(batch, version || @unnamed)

  def check(%{"_json" => _other}, _version),
    do: {:refused, nil, @invalid_request, not_an_object()}

  def check(%{} = message, _version), do: message |> refused() |> Kernel.||(:ok)
  def check(_other, _version), do: {:refused, nil, @invalid_request, not_an_object()}

  # Ash AI's rule (`AshAi.Mcp.Server`'s `header_rules`): no header reads 2025-03-26, and a
  # version from 2025-06-18 on takes no batch.
  defp batch(_batch, version) when version >= @unbatched,
    do: {:refused, nil, @invalid_request, no_batch(version)}

  defp batch(batch, _version) when length(batch) in 1..@batch,
    do: Enum.find_value(batch, :ok, &refused/1)

  defp batch(_batch, _version),
    do:
      {:refused, nil, @invalid_request,
       plain("default", gettext_noop("A batch holds 1 to {$most} messages."),
         most: Integer.to_string(@batch)
       )}

  defp no_batch(version),
    do:
      plain(
        "default",
        gettext_noop("A batch is not taken on protocol {$version}. Send one message a request."),
        version: Strict.name(version)
      )

  # A request names its id; null is no id (MCP: "MUST NOT be null"), while a notification sends
  # none at all.
  defp refused(%{"id" => nil, "method" => method} = message) when is_binary(method),
    do: {:refused, nil, @invalid_request, null_id(message)}

  defp refused(%{} = message) do
    case builder(message) do
      {:ok, _built} ->
        nil

      {:error, errors} ->
        {:refused, id_of(message), code(errors), Strict.sentence(__MODULE__, errors)}
    end
  end

  defp refused(_other), do: {:refused, nil, @invalid_request, not_an_object()}

  defp code(errors) do
    case Enum.all?(errors, &match?(%{field: :params}, &1)) do
      true -> @invalid_params
      false -> @invalid_request
    end
  end

  @doc """
  Whether the body of `conn` is at most `most` bytes: its `content-length`, or the parsed body
  encoded again when it sent none. No query.
  """
  @spec fits?(Plug.Conn.t(), pos_integer()) :: boolean()
  def fits?(%Plug.Conn{} = conn, most) do
    size =
      case Plug.Conn.get_req_header(conn, "content-length") do
        [length] -> length |> Integer.parse() |> sized()
        _none -> conn.body_params |> JSON.encode!() |> byte_size()
      end

    is_integer(size) and size <= most
  end

  defp sized({size, ""}) when size >= 0, do: size
  defp sized(_bad), do: nil

  @doc """
  The `id` of `message` when the spec takes it (text or a number), else nil: a refusal answers
  with it, so the client knows which request was refused.
  """
  @spec id_of(term()) :: String.t() | number() | nil
  def id_of(%{"id" => id}) when is_number(id), do: id
  def id_of(%{"id" => id}) when is_binary(id) and byte_size(id) <= 256, do: id
  def id_of(_message), do: nil

  defp not_an_object, do: gettext("Send one JSON-RPC message as a JSON object.")

  defp null_id(_message),
    do:
      plain(
        "default",
        gettext_noop(
          "{$key} is null. A request sends text up to 256 letters or a number; a notification sends no {$key}."
        ),
        key: "id"
      )

  @doc """
  The refusal of a body that is not JSON (`MishkaAutomationWeb.Hub.BodyParser`): the JSON-RPC
  Parse error `-32700`, with no `id`, since none could be read.
  """
  @spec unreadable() :: {:refused, nil, integer(), String.t()}
  def unreadable,
    do:
      {:refused, nil, @parse_error,
       plain("default", gettext_noop("The body is not JSON. Send one JSON-RPC message."), [])}

  @doc false
  def id(:id, nil), do: {:ok, :id, nil}
  def id(:id, id) when is_number(id), do: {:ok, :id, id}
  def id(:id, id) when is_binary(id) and byte_size(id) <= 256, do: {:ok, :id, id}

  def id(:id, _id),
    do:
      {:error, :id,
       plain("default", gettext_noop("{$key} is text up to 256 letters or a number."), key: "id")}

  @doc false
  def implementation(name, info) do
    case Implementation.builder(info) do
      {:ok, _built} ->
        {:ok, name, info}

      {:error, errors} ->
        {:error, name, Strict.sentence(Implementation, errors, "params.clientInfo")}
    end
  end

  @doc false
  def check_params(attrs) do
    case Enum.find([:method, :result, :error], &Map.get(attrs, &1)) do
      nil -> {:error, [%{field: :method, action: :required_fields}]}
      _named -> params_checked(attrs)
    end
  end

  defp params_checked(attrs) do
    with {:ok, shape} <- shape(Map.get(attrs, :method)),
         {:ok, params} <- params(Map.get(attrs, :params)),
         {:error, errors} <- shape.builder(params) do
      {:error, [%{field: :params, errors: errors, shape: shape}]}
    else
      _built_or_open -> {:ok, attrs}
    end
  end

  defp params(nil), do: {:ok, %{}}
  defp params(%{} = params), do: {:ok, params}
  defp params(_not_an_object), do: :open

  defp shape("initialize"), do: {:ok, Initialize}
  defp shape("ping"), do: {:ok, Bare}
  defp shape("tools/list"), do: {:ok, Listing}
  defp shape("tools/call"), do: {:ok, ToolCall}
  defp shape(_other), do: :open
end
