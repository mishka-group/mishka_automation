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
      (`set!/3` changes it while the test runs);
    * `oauth`: `true` to stand for a server whose people sign in with OAuth (the hub's `oauth`
      sign-in, `MishkaAutomation.Hub.Servers.OAuthSignIn`), see below.

  ## A stand-in authorization server

  With `oauth: true` the same port is also the server's authorization server, as the MCP
  authorization spec reads it (revision `2026-07-28`): its protected resource metadata (RFC 9728)
  names it, its own metadata (RFC 8414) lists `/authorize`, `/token` and `/register`, a client
  registers itself (RFC 7591), and `/authorize` approves at once, as a person who said yes would,
  sending the browser back with a one-use code. `/token` gives the code's tokens only for the
  verifier of its PKCE `S256` challenge and the same `redirect_uri`, and a refresh token gives new
  ones. Every MCP request then needs the access token it gave (`bearer` holds it from the start),
  and one without answers 401 with a challenge that names the metadata.

      outside = OutsideServer.start!(oauth: true, tools: [OutsideServer.tool("list_issues")])
      {:ok, url} = OAuthSignIn.start(server, person, "http://localhost/back")
      {:ok, _server} = url |> OutsideServer.approve!() |> OAuthSignIn.finish(person)

  Each OAuth request is told to the test too, with its address as the method (`"oauth/token"`)
  and its form or query as `params`.
  """

  @typedoc "A running stand-in."
  @type t :: %{url: String.t(), port: :inet.port_number(), state: pid()}

  @doc "Starts a stand-in for the calling test, see the moduledoc."
  @spec start!(keyword()) :: t()
  def start!(opts \\ []) do
    owner = self()

    oauth? = Keyword.get(opts, :oauth, false)

    initial = %{
      tools: Keyword.get(opts, :tools, []),
      answer: Keyword.get(opts, :answer, fn _name, _args, _headers -> {:ok, "done"} end),
      bearer: Keyword.get_lazy(opts, :bearer, fn -> first_bearer(oauth?) end),
      status: Keyword.get(opts, :status),
      oauth?: oauth?,
      clients: MapSet.new(),
      codes: %{},
      refresh: nil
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

  @doc """
  Opens `url`, an address of the stand-in's `/authorize` (`OAuthSignIn.start/3`'s), as a person's
  browser would, and answers the query it sends them back with (`code` and `state`, or `error`),
  to hand to `OAuthSignIn.finish/2`. The stand-in approves at once.
  """
  @spec approve!(String.t()) :: map()
  def approve!(url) do
    {:ok, response} = Req.get(url, redirect: false, retry: false)
    [back] = Req.Response.get_header(response, "location")
    back |> URI.parse() |> Map.get(:query) |> URI.decode_query()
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
    with {:ok, method, path, headers} <- head(socket),
         {:ok, body} <- body(socket, headers) do
      request = %{method: method, path: path, headers: headers, body: body, port: port}
      reply = answer(Agent.get(state, & &1), request, state, owner)
      write(socket, reply)
      requests(socket, state, owner, port)
    else
      _closed -> :gen_tcp.close(socket)
    end
  end

  defp head(socket) do
    :ok = :inet.setopts(socket, packet: :http_bin)

    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_request, method, {:abs_path, path}, _version}} ->
        with {:ok, headers} <- headers(socket, %{}), do: {:ok, to_string(method), path, headers}

      _other ->
        :closed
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

  defp answer(%{status: status}, _request, _state, _owner) when is_integer(status),
    do: {status, [], ~s({"error":"stand-in failure"})}

  defp answer(
         %{oauth?: true} = settings,
         %{path: "/.well-known/" <> _rest} = request,
         _state,
         owner
       ),
       do: settings |> metadata(request) |> told(request, %{}, owner)

  defp answer(%{oauth?: true}, %{path: "/register"} = request, state, owner) do
    client_id = secret("client")
    asked = JSON.decode!(request.body)
    Agent.update(state, &%{&1 | clients: MapSet.put(&1.clients, client_id)})

    registered =
      JSON.encode!(%{
        "client_id" => client_id,
        "redirect_uris" => asked["redirect_uris"],
        "token_endpoint_auth_method" => "none",
        "grant_types" => ["authorization_code", "refresh_token"],
        "response_types" => ["code"]
      })

    told({201, [{"content-type", "application/json"}], registered}, request, asked, owner)
  end

  defp answer(%{oauth?: true} = settings, %{path: "/authorize?" <> query} = request, state, owner) do
    params = URI.decode_query(query)
    code = secret("code")

    reply =
      case MapSet.member?(settings.clients, params["client_id"]) and
             params["code_challenge_method"] == "S256" and params["response_type"] == "code" do
        true ->
          Agent.update(state, &%{&1 | codes: Map.put(&1.codes, code, params)})
          back(params, %{"code" => code, "state" => params["state"]})

        false ->
          back(params, %{"error" => "invalid_request", "state" => params["state"]})
      end

    told(reply, request, params, owner)
  end

  defp answer(%{oauth?: true} = settings, %{path: "/token"} = request, state, owner) do
    params = URI.decode_query(request.body)

    settings
    |> tokens(params, state)
    |> told(request, params, owner)
  end

  defp answer(settings, request, _state, owner) do
    message = JSON.decode!(request.body)
    send(owner, {:outside_server, request.port, seen(message, request.headers)})

    case signed_in?(settings.bearer, request.headers) do
      true -> rpc(message, settings, request.headers)
      false -> {401, [{"www-authenticate", challenge(settings, request)}], ""}
    end
  end

  defp told(reply, request, params, owner) do
    method = "oauth" <> (request.path |> String.split("?") |> hd())

    send(
      owner,
      {:outside_server, request.port, %{method: method, headers: request.headers, params: params}}
    )

    reply
  end

  defp origin(%{port: port}), do: "http://localhost:#{port}"

  defp metadata(_settings, %{path: "/.well-known/oauth-protected-resource" <> _rest} = request),
    do:
      json(%{
        "resource" => origin(request) <> "/mcp",
        "authorization_servers" => [origin(request)]
      })

  defp metadata(_settings, %{path: "/.well-known/oauth-authorization-server"} = request),
    do:
      json(%{
        "issuer" => origin(request),
        "authorization_endpoint" => origin(request) <> "/authorize",
        "token_endpoint" => origin(request) <> "/token",
        "registration_endpoint" => origin(request) <> "/register",
        "code_challenge_methods_supported" => ["S256"],
        "grant_types_supported" => ["authorization_code", "refresh_token"],
        "response_types_supported" => ["code"],
        "token_endpoint_auth_methods_supported" => ["none"]
      })

  defp metadata(_settings, _request), do: {404, [], ""}

  defp back(params, query) do
    location = params["redirect_uri"] <> "?" <> URI.encode_query(query)
    {302, [{"location", location}], ""}
  end

  defp tokens(settings, %{"grant_type" => "authorization_code", "code" => code} = params, state) do
    asked = Map.get(settings.codes, code)
    Agent.update(state, &%{&1 | codes: Map.delete(&1.codes, code)})

    case asked && pkce?(asked, params) && asked["redirect_uri"] == params["redirect_uri"] do
      true -> issued(settings, state)
      _wrong -> token_error("invalid_grant")
    end
  end

  defp tokens(%{refresh: refresh} = settings, %{"grant_type" => "refresh_token"} = params, state)
       when is_binary(refresh) do
    case params["refresh_token"] == refresh do
      true -> issued(%{settings | bearer: secret("access")}, state)
      false -> token_error("invalid_grant")
    end
  end

  defp tokens(_settings, _params, _state), do: token_error("unsupported_grant_type")

  defp pkce?(asked, %{"code_verifier" => verifier}) when is_binary(verifier),
    do:
      Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false) ==
        asked["code_challenge"]

  defp pkce?(_asked, _params), do: false

  defp issued(settings, state) do
    refresh = secret("refresh")
    Agent.update(state, &%{&1 | bearer: settings.bearer, refresh: refresh})

    json(%{
      "access_token" => settings.bearer,
      "token_type" => "Bearer",
      "expires_in" => 3600,
      "refresh_token" => refresh
    })
  end

  defp token_error(code),
    do: {400, [{"content-type", "application/json"}], JSON.encode!(%{"error" => code})}

  defp challenge(%{oauth?: true}, request),
    do: ~s(Bearer resource_metadata="#{origin(request)}/.well-known/oauth-protected-resource/mcp")

  defp challenge(_settings, _request), do: ~s(Bearer realm="stand-in")

  defp first_bearer(true), do: secret("access")
  defp first_bearer(false), do: nil

  defp secret(kind),
    do: kind <> "-" <> Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)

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

  defp json(message), do: {200, [{"content-type", "application/json"}], JSON.encode!(message)}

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
  defp reason(201), do: "Created"
  defp reason(202), do: "Accepted"
  defp reason(302), do: "Found"
  defp reason(400), do: "Bad Request"
  defp reason(401), do: "Unauthorized"
  defp reason(_status), do: "Error"
end
