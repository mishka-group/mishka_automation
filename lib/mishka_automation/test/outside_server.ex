# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.OutsideServer do
  @moduledoc """
  A real MCP server for a test, in one line: it listens on a free port of `127.0.0.1`, speaks
  Streamable HTTP (MCP `2026-07-28`, plain JSON answers) and serves the tools it is given, so a
  test of an outside server behind the hub (`MishkaAutomation.HubServer`, #183) goes over TCP
  through the real client (`AshAi.Mcp.Client`) and its address check, with no mock of the
  protocol.

      setup do
        server =
          OutsideServer.start!(
            tools: [OutsideServer.tool("list_issues", read: true), OutsideServer.tool("close_issue")],
            answer: fn "list_issues", _args, _headers -> {:ok, "2 open issues"} end
          )

        %{outside: server}
      end

      test "its tools join the hub", %{outside: outside} do
        # outside.url is "http://localhost:<port>/mcp"
      end

  The address names `localhost`, which the suite's config lets through the hub's address check
  (`config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: ["localhost"]`), while
  `127.0.0.1` and every other private address stay refused.

  It stops when the test ends (`ExUnit.Callbacks.start_supervised!/1`). Every request it reads is
  sent to the test that started it, `{:outside_server, port, %{method:, headers:, params:}}`, so a
  test waits on what the server got (`assert_receive`) and checks the headers it was sent.

  ## Options of `start!/1`

    * `tools`: the tool definitions `tools/list` answers (`tool/2` builds one);
    * `answer`: `fn name, arguments, headers -> {:ok, text} | {:error, text} | :hang end`, what
      `tools/call` answers: a text result, a tool error (`isError`), or no answer at all (the
      request hangs until the caller gives up). Default: `{:ok, "done"}`;
    * `bearer`: the token every request must carry as `Authorization: Bearer <token>`; without it
      the server answers 401 with a `WWW-Authenticate` challenge;
    * `status`: an HTTP status every request answers with, to stand for a server that fails
      (`set!/3` changes it while the test runs).
  """

  @typedoc "A running stand-in."
  @type t :: %{url: String.t(), port: :inet.port_number(), state: pid()}

  @doc "Starts a stand-in for the calling test, see the moduledoc."
  @spec start!(keyword()) :: t()
  def start!(opts \\ []) do
    owner = self()

    initial = %{
      tools: Keyword.get(opts, :tools, []),
      answer: Keyword.get(opts, :answer, fn _name, _args, _headers -> {:ok, "done"} end),
      bearer: Keyword.get(opts, :bearer),
      status: Keyword.get(opts, :status)
    }

    state =
      ExUnit.Callbacks.start_supervised!(%{
        id: {__MODULE__, :state, make_ref()},
        start: {Agent, :start_link, [fn -> initial end]}
      })

    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)

    acceptor =
      ExUnit.Callbacks.start_supervised!(%{
        id: {__MODULE__, :acceptor, port},
        start: {Task, :start_link, [fn -> accept(listen, state, owner, port) end]}
      })

    :ok = :gen_tcp.controlling_process(listen, acceptor)
    send(acceptor, :listening)

    %{url: "http://localhost:#{port}/mcp", port: port, state: state}
  end

  @doc """
  A tool definition as an MCP server lists it. `read: true` marks it read only
  (`annotations.readOnlyHint`); `schema:` is its input schema (an object with no properties
  unless given); `description:` what it does.
  """
  @spec tool(String.t(), keyword()) :: map()
  def tool(name, opts \\ []) do
    %{
      "name" => name,
      "description" => Keyword.get(opts, :description, "The tool #{name}"),
      "inputSchema" => Keyword.get(opts, :schema, %{"type" => "object", "properties" => %{}}),
      "annotations" => %{"readOnlyHint" => Keyword.get(opts, :read, false)}
    }
  end

  @doc "Changes one option of a running stand-in (`:tools`, `:answer`, `:bearer` or `:status`)."
  @spec set!(t(), atom(), term()) :: :ok
  def set!(%{state: state}, key, value) when key in [:tools, :answer, :bearer, :status],
    do: Agent.update(state, &Map.put(&1, key, value))

  defp accept(listen, state, owner, port) do
    receive do
      :listening -> loop(listen, state, owner, port)
    end
  end

  defp loop(listen, state, owner, port) do
    {:ok, socket} = :gen_tcp.accept(listen)
    handler = spawn_link(fn -> serve(socket, state, owner, port) end)
    :ok = :gen_tcp.controlling_process(socket, handler)
    send(handler, :yours)
    loop(listen, state, owner, port)
  end

  defp serve(socket, state, owner, port) do
    receive do
      :yours -> requests(socket, state, owner, port)
    end
  end

  defp requests(socket, state, owner, port) do
    with {:ok, headers} <- head(socket),
         {:ok, body} <- body(socket, headers) do
      settings = Agent.get(state, & &1)
      reply = answer(settings, headers, body, owner, port)
      write(socket, reply)
      requests(socket, state, owner, port)
    else
      _closed -> :gen_tcp.close(socket)
    end
  end

  defp head(socket) do
    :ok = :inet.setopts(socket, packet: :http_bin)

    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_request, _method, _path, _version}} -> headers(socket, %{})
      _other -> :closed
    end
  end

  defp headers(socket, acc) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_header, _, name, _, value}} ->
        headers(socket, Map.put(acc, name |> to_string() |> String.downcase(), value))

      {:ok, :http_eoh} ->
        {:ok, acc}

      _other ->
        :closed
    end
  end

  defp body(socket, headers) do
    :ok = :inet.setopts(socket, packet: :raw)

    case Integer.parse(Map.get(headers, "content-length", "0")) do
      {0, _rest} -> {:ok, ""}
      {length, _rest} -> :gen_tcp.recv(socket, length)
      :error -> {:ok, ""}
    end
  end

  defp answer(%{status: status}, _headers, _body, _owner, _port) when is_integer(status),
    do: {status, [], ~s({"error":"stand-in failure"})}

  defp answer(settings, headers, body, owner, port) do
    message = Jason.decode!(body)
    send(owner, {:outside_server, port, seen(message, headers)})

    case signed_in?(settings.bearer, headers) do
      true -> rpc(message, settings, headers)
      false -> {401, [{"www-authenticate", ~s(Bearer realm="stand-in")}], ""}
    end
  end

  defp seen(message, headers),
    do: %{method: message["method"], headers: headers, params: message["params"] || %{}}

  defp signed_in?(nil, _headers), do: true
  defp signed_in?(bearer, headers), do: Map.get(headers, "authorization") == "Bearer " <> bearer

  defp rpc(%{"id" => id, "method" => method} = message, settings, headers) do
    case result(method, message["params"] || %{}, settings, headers) do
      :hang ->
        :hang

      {:error, code, text} ->
        json(%{"jsonrpc" => "2.0", "id" => id, "error" => error(code, text)})

      result ->
        json(%{"jsonrpc" => "2.0", "id" => id, "result" => result})
    end
  end

  defp rpc(_notification, _settings, _headers), do: {202, [], ""}

  defp error(code, text), do: %{"code" => code, "message" => text}

  defp result("server/discover", _params, _settings, _headers),
    do: %{
      "supportedVersions" => ["2026-07-28"],
      "capabilities" => %{"tools" => %{}},
      "_meta" => %{
        "io.modelcontextprotocol/serverInfo" => %{"name" => "stand-in", "version" => "1.0.0"}
      }
    }

  defp result("ping", _params, _settings, _headers), do: %{}
  defp result("tools/list", _params, settings, _headers), do: %{"tools" => settings.tools}

  defp result("tools/call", params, settings, headers) do
    case settings.answer.(params["name"], params["arguments"] || %{}, headers) do
      {:ok, text} -> %{"content" => [%{"type" => "text", "text" => text}], "isError" => false}
      {:error, text} -> %{"content" => [%{"type" => "text", "text" => text}], "isError" => true}
      :hang -> :hang
    end
  end

  defp result(method, _params, _settings, _headers),
    do: {:error, -32_601, "Method not found: #{method}"}

  defp json(message), do: {200, [{"content-type", "application/json"}], Jason.encode!(message)}

  defp write(_socket, :hang) do
    receive do
      :never -> :ok
    end
  end

  defp write(socket, {status, headers, body}) do
    lines =
      Enum.map_join(
        [{"content-length", Integer.to_string(byte_size(body))} | headers],
        fn {name, value} -> "#{name}: #{value}\r\n" end
      )

    :gen_tcp.send(socket, "HTTP/1.1 #{status} #{reason(status)}\r\n#{lines}\r\n#{body}")
  end

  defp reason(200), do: "OK"
  defp reason(202), do: "Accepted"
  defp reason(401), do: "Unauthorized"
  defp reason(_status), do: "Error"
end
