# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.BodyParser do
  @moduledoc """
  The MCP hub's own `Plug.Parsers` parser for a JSON body sent to `/mcp/<group>`
  (`MishkaAutomationWeb.Hub.HubController`), listed before `:json`, so the hub, not the host's
  parser, decides what a body that cannot be read answers:

      plug Plug.Parsers,
        parsers: [:urlencoded, :multipart, MishkaAutomationWeb.Hub.BodyParser, :json],
        pass: ["*/*"],
        json_decoder: Phoenix.json_library()

  It reads at most `MishkaAutomation.Hub.Message.biggest/0` bytes (#{1024} KiB), before the
  host's own `:length` (8 MB), and decodes them with Elixir's `JSON`, which answers an error
  instead of raising, so the path holds no `rescue`. What it found is kept on the request
  (`read/1`), and the door answers it once it knows the key, as it answers every other refused
  message (ADR 0025):

  | The body | `body_params` | `read/1` | The door answers |
  |---|---|---|---|
  | a JSON object | the object | `:ok` | the protocol's |
  | any other JSON value | `%{"_json" => value}`, as `Plug.Parsers.JSON` does | `:ok` | `MishkaAutomation.Hub.Message.check/2`'s |
  | not JSON (an empty body too) | `%{}` | `:unreadable` | the JSON-RPC Parse error `-32700`, `"id": null`, `400` |
  | over #{1024} KiB | `%{}` | `:too_big` | `413` |

  Every other request, and a body that is not `application/json`, goes on to the next parser
  (`{:next, conn}`). A body reader the parsers are given (`:body_reader`) reads the body, as it
  does for `Plug.Parsers.JSON`; a read that times out or fails raises as Plug's own parsers
  raise.
  """

  @behaviour Plug.Parsers

  alias MishkaAutomation.Hub.Message

  @key :mishka_automation_hub_body

  @impl true
  def init(opts) do
    opts
    |> Keyword.take([:body_reader, :read_length, :read_timeout])
    |> Keyword.put(:length, Message.biggest())
  end

  @impl true
  def parse(%Plug.Conn{path_info: ["mcp", _group]} = conn, "application", "json", _params, opts),
    do: conn |> read_body(opts) |> decoded()

  def parse(conn, _type, _subtype, _params, _opts), do: {:next, conn}

  @doc """
  What this parser found in the body of `conn`: `:ok`, `:unreadable` (not JSON) or `:too_big`
  (over `MishkaAutomation.Hub.Message.biggest/0`); `:ok` for a request it did not read.
  """
  @spec read(Plug.Conn.t()) :: :ok | :unreadable | :too_big
  def read(%Plug.Conn{private: %{@key => found}}), do: found
  def read(%Plug.Conn{}), do: :ok

  defp read_body(conn, opts) do
    case Keyword.pop(opts, :body_reader) do
      {{module, fun, args}, opts} -> apply(module, fun, [conn, opts | args])
      {nil, opts} -> Plug.Conn.read_body(conn, opts)
    end
  end

  defp decoded({:ok, body, conn}) do
    case JSON.decode(body) do
      {:ok, %{} = message} -> {:ok, message, conn}
      {:ok, other} -> {:ok, %{"_json" => other}, conn}
      {:error, _reason} -> {:ok, %{}, Plug.Conn.put_private(conn, @key, :unreadable)}
    end
  end

  defp decoded({:more, _part, conn}), do: {:ok, %{}, Plug.Conn.put_private(conn, @key, :too_big)}
  defp decoded({:error, :timeout}), do: raise(Plug.TimeoutError)
  defp decoded({:error, _reason}), do: raise(Plug.BadRequestError)
end
