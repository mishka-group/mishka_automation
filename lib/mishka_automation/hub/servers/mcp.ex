# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.Mcp do
  @moduledoc """
  The `mcp` kind of outside server (`MishkaAutomation.Hub.ServerKind`): an MCP server over
  Streamable HTTP, reached with Ash AI's client (`AshAi.Mcp.Client`), which keeps no process and
  is built for each request from the row:

    * `url` is the address; only public addresses are connected to, checked as each connection is
      made (`AshAi.Mcp.NetworkPolicy`), except the hosts of the developer option
      (`MishkaAutomation.Hub.Servers.private_hosts/0`);
    * `give_up_after` bounds a whole request, a streamed answer included, and an answer may carry
      at most 4 MiB;
    * the protocol version the server last agreed is reused (`protocol_version`), so a modern
      server costs one request a call;
    * redirects are never followed, so a server cannot send the hub's sign-in elsewhere.
  """

  @behaviour MishkaAutomation.Hub.ServerKind

  alias AshAi.Mcp.Client
  alias MishkaAutomation.Hub.Servers

  @max_bytes 4 * 1024 * 1024
  @max_tools 200

  @impl true
  def limits, do: %{max_bytes: @max_bytes, max_tools: @max_tools}

  @impl true
  def tools(server, auth) do
    with {:ok, conn} <- connect(server, auth),
         {:ok, tools} <- Client.list_tools(conn) do
      {:ok, Enum.take(tools, @max_tools), %{protocol_version: conn.protocol_version}}
    end
  end

  @impl true
  def call(server, auth, name, arguments) do
    with {:ok, conn} <- connect(server, auth),
         {:ok, result} <-
           Client.call_tool(conn, name, arguments, definition: definition(server, name)) do
      {:ok, Map.take(result, [:content, :structured_content, :is_error])}
    end
  end

  @impl true
  def check(server, auth) do
    with {:ok, conn} <- connect(server, auth),
         {:ok, _pong} <- Client.request(conn, "ping", %{}) do
      :ok
    end
  end

  defp connect(server, auth) do
    server
    |> client(auth)
    |> Client.connect()
  end

  defp client(server, auth),
    do:
      Client.server(
        name: name(server.prefix),
        url: server.url,
        auth: auth,
        allowed_private_hosts: Servers.private_hosts(),
        request_timeout: server.give_up_after * 1000,
        req_options: [receive_timeout: server.give_up_after * 1000],
        max_response_size: @max_bytes,
        protocol_version: server.protocol_version,
        client_info: %{"name" => "mishka-automation-hub", "version" => "0.0.1"}
      )

  defp definition(%{tools: tools}, name), do: Enum.find(tools, &(&1["name"] == name))

  defp name(prefix) do
    words = prefix |> String.split("_", trim: true) |> Enum.join("-")
    ("hub-" <> words) |> String.slice(0, 32) |> String.trim_trailing("-")
  end
end
